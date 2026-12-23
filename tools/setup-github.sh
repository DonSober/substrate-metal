#!/bin/bash
# Makes GitHub require the Mac checks before anything reaches main.
# Run it once, with gh signed in as the repository's owner, after the "Mac checks" job has passed on main:
#
#     tools/setup-github.sh
#
# It creates or updates a ruleset named "Protect main", which nobody bypasses:
#   - no deleting main and no force-pushing it
#   - changes come through a pull request
#   - "Mac checks" has passed, run by GitHub Actions on an up-to-date branch
#
# It asks for no approval, because GitHub never lets you approve your own pull request. With one account
# an approval rule would block every merge.
#
# What that leaves open: an agent that uses your GitHub login can do what you can. It can merge its own
# pull request once the checks pass, change the checks in that same pull request, or edit this ruleset.
# To close that, give agents an account of their own with write access and no admin rights, then run
#
#     APPROVALS=1 tools/setup-github.sh
#
# which also asks for an approval, from an owner in .github/CODEOWNERS where a guardrail file changes.
# Changes to those files then have to come from the agents' account, since you can't approve your own.

set -eu
repo="${GITHUB_REPOSITORY:-DonSober/substrate-metal}"
approvals="${APPROVALS:-0}"
name="Protect main"
# The job's name in .github/workflows/check.yml. No other job may have it.
check="Mac checks"
# GitHub Actions, so nothing else can report the check as passed.
actions_app=15368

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

# Requiring a check that never reports would block every pull request.
passed="$(gh api "repos/$repo/commits/$branch/check-runs?per_page=100" \
  --jq "[.check_runs[] | select(.name == \"$check\" and .app.id == $actions_app and .conclusion == \"success\")] | length")" ||
  stop "couldn't read the checks of $branch"
[ "$passed" -gt 0 ] || stop "\"$check\" hasn't passed on the newest commit of $branch. Get it to pass there first, then run this again."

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
    },
    {
      "type": "required_status_checks",
      "parameters": {
        "strict_required_status_checks_policy": true,
        "required_status_checks": [{"context": "$check", "integration_id": $actions_app}]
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
echo "$branch now takes changes only through a pull request on which \"$check\" passed, with $approvals approval(s)."
if [ "$approvals" -eq 0 ]; then
  echo "An agent that uses your GitHub login can still merge its own pull request, or change this. See the top of this script."
fi
