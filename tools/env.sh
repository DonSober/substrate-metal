# Source this file in a shell before using git in this repository:
#     source tools/env.sh
# It puts the guardrail git wrapper first on PATH.
_repo_root="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
export PATH="$_repo_root/tools/bin:$PATH"
unset _repo_root
