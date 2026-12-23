#!/bin/bash
# Turns on the repository's local guardrails for this clone:
# the pre-push hook, and the PATH line for the guardrail git wrapper.
#
#     tools/setup.sh
#
# Run once per clone. The hook then runs tools/check.sh before every push.

set -u
cd "$(dirname "$0")/.." || exit 1

if [ ! -x .githooks/pre-push ]; then
  echo "tools/setup.sh: .githooks/pre-push is not executable" >&2
  exit 1
fi
if [ ! -x tools/bin/git ]; then
  echo "tools/setup.sh: tools/bin/git is not executable" >&2
  exit 1
fi

git config core.hooksPath .githooks
echo "Pre-push hook enabled (core.hooksPath=.githooks)."

case ":$PATH:" in
  *":$(pwd)/tools/bin:"*) ;;
  *)
    echo
    echo "To block --no-verify and core.hooksPath changes in every shell and agent,"
    echo "put this in your shell profile (or source it before working here):"
    echo "  source \"$(pwd)/tools/env.sh\""
    ;;
esac
