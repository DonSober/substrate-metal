#!/bin/bash
# Turns on the repository's local guardrails for this clone:
# the pre-push hook, and the PATH line for the guardrail git wrapper.
#
#     tools/setup.sh
#
# Run once per clone. The hook then runs tools/check.sh before every push.
# Exits 0 only when git says the hook is on.

set -u
cd "$(dirname "$0")/.." || exit 1

stop() {
  echo "tools/setup.sh: $1" >&2
  exit 1
}

[ -x .githooks/pre-push ] || stop ".githooks/pre-push is not executable"
[ -x tools/bin/git ] || stop "tools/bin/git is not executable"

git config --replace-all core.hooksPath .githooks || stop "git couldn't set core.hooksPath, so the pre-push hook is NOT on"
# What git will use, which isn't what was just set when something else overrides it.
now="$(git config --get core.hooksPath)"
[ "$now" = .githooks ] || stop "core.hooksPath is '$now', not .githooks, so the pre-push hook is NOT on"
echo "Pre-push hook enabled (core.hooksPath=.githooks)."

if [ "$(command -v git)" != "$(pwd)/tools/bin/git" ]; then
  echo
  echo "The git wrapper that refuses --no-verify and core.hooksPath changes is not in use yet."
  echo "Put this in your shell profile (or source it before working here):"
  echo "  source \"$(pwd)/tools/env.sh\""
fi
