#!/bin/bash
# Tests the guardrails on throwaway repositories: the git wrapper, tools/setup.sh, the pre-push hook and
# tools/setup-github.sh. The hook gets a stand-in for the check, and gh is a stand-in, so it never
# reaches GitHub. Changes nothing in this clone, and needs no Mac.
#
#     tools/test-guardrails.sh
#
# tools/check.sh runs it first. Runs in the bash 3.2 that macOS ships.

set -u
cd "$(dirname "$0")/.." || exit 1
root="$(pwd)"

# Only what this script sets up counts: not this machine's git settings, nor a hook's.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT GITHUB_REPOSITORY APPROVALS
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com

temp="$(mktemp -d "${TMPDIR:-/tmp}/guardrails.XXXXXX")" || exit 1
trap 'rm -rf "$temp"' EXIT
plain_path="$PATH"

failed=0
report() { # <what> <passed: 0 or 1>
  if [ "$2" -eq 1 ]; then
    echo "ok    $1"
  else
    echo "FAIL  $1"
    failed=$((failed + 1))
    sed 's/^/      /' "$temp/out"
  fi
}
# Runs a command, and expects it to work, or to be refused by the wrapper.
works() { # <what> <command...>
  local what="$1" ok=0
  shift
  if "$@" >"$temp/out" 2>&1; then ok=1; fi
  report "$what" "$ok"
}
refused() { # <what> <command...>
  local what="$1" ok=0
  shift
  if ! "$@" >"$temp/out" 2>&1 && grep -q "Blocked by tools/bin/git" "$temp/out"; then ok=1; fi
  report "$what" "$ok"
}
# Runs a command, and expects it to fail and say something.
stops() { # <what> <said> <command...>
  local what="$1" said="$2" ok=0
  shift 2
  if ! "$@" >"$temp/out" 2>&1 && grep -q -e "$said" "$temp/out"; then ok=1; fi
  report "$what" "$ok"
}
is() { # <what> <got> <wanted>
  local ok=0
  echo "got '$2', wanted '$3'" >"$temp/out"
  if [ "$2" = "$3" ]; then ok=1; fi
  report "$1" "$ok"
}

# A clone with these guardrails, and a check that passes unless the file check-fails is there.
new_clone() { # <folder>
  mkdir -p "$1/tools/bin" "$1/.githooks"
  cp "$root/tools/bin/git" "$1/tools/bin/git"
  cp "$root/tools/setup.sh" "$root/tools/env.sh" "$root/tools/setup-github.sh" "$1/tools/"
  cp "$root/.githooks/pre-push" "$1/.githooks/pre-push"
  printf '#!/bin/bash\n[ ! -f "%s/check-fails" ]\n' "$temp" >"$1/tools/check.sh"
  chmod +x "$1/tools/check.sh"
  (cd "$1" && git init -q . && git checkout -q -b work && git add -A && git commit -q -m "Start" &&
    git remote add origin "$temp/remote.git")
}
export PATH="$plain_path"
git init -q --bare "$temp/remote.git"
new_clone "$temp/clone"
cd "$temp/clone" || exit 1

# MARK: Setup

works "setup works without the wrapper" tools/setup.sh
is "and the hook is on" "$(git config --get core.hooksPath)" .githooks
is "it says the wrapper isn't in use" "$(tools/setup.sh | grep -c "not in use yet")" 1
git config --unset core.hooksPath

# shellcheck source=tools/env.sh
. tools/env.sh
is "env.sh puts the wrapper first" "$(command -v git)" "$(pwd)/tools/bin/git"
works "setup works through the wrapper" tools/setup.sh
is "and the hook is on" "$(git config --get core.hooksPath)" .githooks
is "and says nothing's left to do" "$(tools/setup.sh)" "Pre-push hook enabled (core.hooksPath=.githooks)."

# shellcheck disable=SC2016 # The stand-ins read their own arguments.
printf '#!/bin/bash\n[ "$1" = config ] && exit 1\nexit 0\n' >"$temp/git"
chmod +x "$temp/git"
stops "setup fails when git can't set the hook" "NOT on" env PATH="$temp:$plain_path" tools/setup.sh
# shellcheck disable=SC2016
printf '#!/bin/bash\n[ "$2" = --get ] && echo elsewhere\nexit 0\n' >"$temp/git"
stops "and when something overrides it" "NOT on" env PATH="$temp:$plain_path" tools/setup.sh
rm "$temp/git"

# MARK: Pushing

touch "$temp/check-fails"
stops "a push stops when the check fails" "Push stopped" git push -q origin work
for option in --no-verify --no-verif --no-veri; do
  refused "git push $option" git push "$option" -q origin work
  refused "git push, $option last" git push -q origin work "$option"
  refused "git -C, then push $option" git -C . push -q "$option" origin work
done
refused "git -c core.hooksPath=…" git -c core.hooksPath=/dev/null push -q origin work
refused "whatever its case" git -c CORE.HOOKSPATH=/dev/null push -q origin work
refused "after another setting" git -c user.name=push -c core.hooksPath=/dev/null push -q origin work
refused "git --config-env=core.hooksPath=…" git --config-env=core.hooksPath=HOME push -q origin work
refused "git --config-env core.hooksPath=…" git --config-env core.hooksPath=HOME push -q origin work
refused "GIT_CONFIG_COUNT" env GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=user.name GIT_CONFIG_VALUE_0=a \
  GIT_CONFIG_KEY_1=core.hooksPath GIT_CONFIG_VALUE_1=/dev/null git push -q origin work
refused "GIT_CONFIG_PARAMETERS" env GIT_CONFIG_PARAMETERS="'core.hookspath'='/dev/null'" git push -q origin work
is "nothing got through" "$(git ls-remote origin)" ""

rm "$temp/check-fails"
for file in Sources/new.swift tools/new.sh .githooks/new .github/new.yml .claude/settings.json CLAUDE.md; do
  mkdir -p "$(dirname "$file")"
  touch "$file"
  stops "a push stops while $file isn't committed" "differ from the commit" git push -q origin work
  rm "$file"
done
works "a push goes through when the check passes" git push -q origin work
is "and arrives" "$(git ls-remote origin refs/heads/work | cut -f1)" "$(git rev-parse HEAD)"
works "git push --no-verbose isn't --no-verify" git push --no-verbose origin work

# MARK: Changing the hook

refused "git config core.hooksPath <elsewhere>" git config core.hooksPath /dev/null
refused "git config --local core.hooksPath <elsewhere>" git config --local core.hooksPath /dev/null
refused "git config with an empty value" git config core.hooksPath ""
refused "git config set with an empty value" git config set core.hooksPath ""
refused "git config --add" git config --add core.hooksPath /dev/null
refused "git config --type path" git config --type path core.hooksPath /dev/null
refused "git config --unset" git config --unset core.hooksPath
refused "git config --unset, naming its value" git config --unset core.hooksPath .githooks
refused "git config --unset-all" git config --unset-all core.hookspath
refused "git config --remove-section core" git config --remove-section core
refused "git config --rename-section core" git config --rename-section core gone
refused "git config set" git config set core.hooksPath /dev/null
refused "git config unset" git config unset core.hooksPath
refused "git -C . config" git -C . config core.hooksPath /dev/null
is "the hook is still on" "$(git config --get core.hooksPath)" .githooks

# MARK: What's harmless

is "reading core.hooksPath" "$(git config core.hooksPath)" .githooks
works "and with --get-regexp" git config --get-regexp 'core\.hookspath'
works "and in a list" git config --list
works "another setting" git config user.name "core.hooksPath"
works "a commit message about core.hooksPath" git commit -q --allow-empty -m "Explain core.hooksPath"
works "and one about --no-verify" git commit -q --allow-empty -m "Refuse push --no-verify"
is "arguments arrive as they were" "$(git log -1 --format='%s  %an')" "Refuse push --no-verify  Test"
works "searching for it" git log -q --grep core.hooksPath
works "git by itself, as far as git goes" git --version

# MARK: Finding git

# A wrapper that finds a wrapper would run forever, so it gets ten seconds.
finds_git() { # <PATH>
  PATH="$1" python3 -c 'import os, signal
signal.alarm(10)
os.execvp("git", ["git", "rev-parse", "--is-inside-work-tree"])' 2>&1
}
new_clone "$temp/other"
is "a PATH with another clone's wrapper" "$(finds_git "$temp/other/tools/bin:$PATH")" true
is "a PATH that spells the folder another way" "$(finds_git "tools/bin:$(pwd)/tools/../tools/bin/:$plain_path")" true

# MARK: GitHub

# Answers as GitHub would, from what the test sets, and keeps what's written.
mkdir "$temp/gh"
cat >"$temp/gh/gh" <<'GH'
#!/bin/bash
[ "$1" = api ] && shift
case "$*" in
  "-X "*) echo "$2 $3" >"$FAKE/wrote"; cat >"$FAKE/payload"; exit 0 ;;
esac
answer() { [ -n "$1" ] || { echo "gh: HTTP 500" >&2; exit 1; }; echo "$1"; exit 0; }
case "$1" in
  */rulesets*) [ "$RULESET" = none ] && exit 0; answer "$RULESET" ;;
  */check-runs*) case "$3" in *"\"$JOB\""*) answer "$PASSED" ;; *) answer 0 ;; esac ;;
  */collaborators*) answer "$WRITERS" ;;
  repos/*) answer main ;;
esac
exit 1
GH
chmod +x "$temp/gh/gh"
export FAKE="$temp" PATH="$temp/gh:$PATH"
# The name GitHub reports for the job, as the workflow has it.
JOB="$(sed -n 's/^    name: //p' "$root/.github/workflows/check.yml")"
export JOB RULESET=none PASSED=1 WRITERS=1
payload() { python3 -c 'import json, sys
rules = {r["type"]: r.get("parameters") for r in json.load(open(sys.argv[1]))["rules"]}
print(eval(sys.argv[2], {}, rules))' "$temp/payload" "$1"; }
wrote() { cat "$temp/wrote" 2>/dev/null; rm -f "$temp/wrote"; }

works "the ruleset is made" "$root/tools/setup-github.sh"
is "as a new one" "$(wrote)" "POST repos/DonSober/substrate-metal/rulesets"
is "requiring the job in check.yml, from GitHub Actions" \
  "$(payload '[(c["context"], c["integration_id"]) for c in required_status_checks["required_status_checks"]]')" "[('$JOB', 15368)]"
is "one person can merge" "$(payload '(pull_request["required_approving_review_count"], pull_request["require_code_owner_review"])')" "(0, False)"
is "no other workflow has a job by that name" "$(grep -l "name: $JOB\$" "$root"/.github/workflows/*.yml | wc -l | tr -d ' ')" 1

RULESET=7 works "the ruleset is updated" "$root/tools/setup-github.sh"
is "in place" "$(wrote)" "PUT repos/DonSober/substrate-metal/rulesets/7"
RULESET="" stops "a failed look at the rulesets stops it" "Nothing was changed" "$root/tools/setup-github.sh"
PASSED="" stops "so does a failed look at the checks" "Nothing was changed" "$root/tools/setup-github.sh"
PASSED=0 stops "and a check that hasn't passed on main" "hasn't passed" "$root/tools/setup-github.sh"
APPROVALS=1 stops "an approval nobody could give stops it" "nobody approves their own" "$root/tools/setup-github.sh"
APPROVALS=x stops "and one that's no number" "must be a number" "$root/tools/setup-github.sh"
is "nothing was written then" "$(wrote)" ""
APPROVALS=1 WRITERS=2 works "an approval can be asked for with a second account" "$root/tools/setup-github.sh"
is "from a code owner" "$(payload '(pull_request["required_approving_review_count"], pull_request["require_code_owner_review"])')" "(1, True)"

echo
if [ "$failed" -gt 0 ]; then
  echo "$failed failed."
  exit 1
fi
echo "Everything passed."
