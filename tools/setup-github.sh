#!/bin/bash
# Protects main on GitHub. Run it once, with gh signed in as the repository's owner:
#
#     tools/setup-github.sh
#
# It creates a ruleset named "Protect main", or replaces the rules of the one there. Nobody bypasses it:
#   - no deleting main and no force-pushing it
#   - changes come through a pull request
#
# It requires no check. The gate is the pre-push hook, which runs tools/check.sh on your Mac. GitHub runs
# the same check on every pull request and on main, as a backup, but a merge doesn't wait for it: a free
# GitHub Mac can take many minutes to come. The catch is that GitHub no longer stops a push that skipped
# the hook. It only shows the failure, which can be after the merge.
#
# It asks for no approval, because GitHub never lets you approve your own pull request. With one account
# an approval rule would block every merge.
#
# What that leaves open: an agent that uses your GitHub login can do what you can. It can skip the hook,
# merge its own pull request, or edit this ruleset. To have the last word, give agents an account of their
# own with write access and no admin rights, then run
#
#     APPROVALS=1 tools/setup-github.sh
#
# which also asks for an approval, from an owner in .github/CODEOWNERS where a guardrail file changes.
# Changes to those files then have to come from the agents' account, since you can't approve your own.

set -eu
repo="${GITHUB_REPOSITORY:-DonSober/substrate-metal}"
approvals="${APPROVALS:-0}"
name="Protect main"

stop() {
  echo "tools/setup-github.sh: $1" >&2
  echo "Nothing was changed on GitHub." >&2
  exit 1
}

case "$approvals" in
  [0-9]) ;;
  *) stop "APPROVALS must be a number from 0 to 9, not '$approvals'" ;;
esac

# Everything is read before anything is written, and a failed read stops here.
branch="$(gh api "repos/$repo" --jq .default_branch)" || stop "couldn't read $repo"
id="$(gh api "repos/$repo/rulesets?per_page=100" --jq "[.[] | select(.name == \"$name\") | .id] | first // empty")" ||
  stop "couldn't read the rulesets of $repo"

code_owners=false
if [ "$approvals" -gt 0 ]; then
  code_owners=true
  writers="$(gh api "repos/$repo/collaborators?per_page=100" --jq "[.[] | select(.permissions.push)] | length")" ||
    stop "couldn't read who can write to $repo"
  [ "$writers" -gt "$approvals" ] ||
    stop "$approvals approval(s) need more accounts than the $writers with write access, since nobody approves their own pull request. Run it without APPROVALS."
fi

payload="$(cat <<JSON
{
  "name": "$name",
  "target": "branch",
  "enforcement": "active",
  "bypass_actors": [],
  "conditions": {
    "ref_name": {
      "include": ["~DEFAULT_BRANCH"],
      "exclude": []
    }
  },
  "rules": [
    {"type": "deletion"},
    {"type": "non_fast_forward"},
    {
      "type": "pull_request",
      "parameters": {
        "dismiss_stale_reviews_on_push": true,
        "require_code_owner_review": $code_owners,
        "require_last_push_approval": false,
        "required_approving_review_count": $approvals,
        "required_review_thread_resolution": false
      }
    }
  ]
}
JSON
)"

if [ -n "$id" ]; then
  printf '%s\n' "$payload" | gh api -X PUT "repos/$repo/rulesets/$id" --input - >/dev/null
  echo "Updated the ruleset \"$name\" on $repo."
else
  printf '%s\n' "$payload" | gh api -X POST "repos/$repo/rulesets" --input - >/dev/null
  echo "Created the ruleset \"$name\" on $repo."
fi
echo "$branch now takes changes only through a pull request, with $approvals approval(s). No check holds a merge."
echo "The gate is the pre-push hook: run tools/setup.sh in every clone that pushes."
if [ "$approvals" -eq 0 ]; then
  echo "An agent that uses your GitHub login can still skip the hook, merge its own pull request, or change this. See the top of this script."
fi
