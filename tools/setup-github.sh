#!/bin/bash
# Applies the GitHub ruleset that makes the Check workflow a required gate on main.
# Run once after pushing the workflow, with gh authenticated as a repo admin:
#
#     tools/setup-github.sh
#
# It creates or updates a ruleset named "Protect main" with:
#   - no deletions or force-pushes
#   - a pull request before merging, with a code-owner review
#   - the "check" status check passing, on an up-to-date branch
#   - no bypass actors
#
# Set APPROVALS=0 to let agents merge their own PRs after the check passes.

set -eu
repo="${GITHUB_REPOSITORY:-DonSober/substrate-metal}"
approvals="${APPROVALS:-1}"
name="Protect main"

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
        "require_code_owner_review": true,
        "require_last_push_approval": false,
        "required_approving_review_count": $approvals,
        "required_review_thread_resolution": false
      }
    },
    {
      "type": "required_status_checks",
      "parameters": {
        "strict_required_status_checks_policy": true,
        "required_status_checks": [{"context": "check"}]
      }
    }
  ]
}
JSON
)"

id="$(gh api "repos/$repo/rulesets" --jq ".[] | select(.name == \"$name\") | .id" 2>/dev/null | head -1)"
if [ -n "$id" ]; then
  printf '%s\n' "$payload" | gh api -X PUT "repos/$repo/rulesets/$id" --input - >/dev/null
  echo "Updated ruleset '$name' ($id) on $repo."
else
  printf '%s\n' "$payload" | gh api -X POST "repos/$repo/rulesets" --input - >/dev/null
  echo "Created ruleset '$name' on $repo."
fi
