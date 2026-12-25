#!/bin/bash
# Checks the repository: tests the guardrails, builds, runs the tests, plays input through the gallery,
# inspects the app and checks the playground's views.
# Prints one line a step, and for a step that fails, what failed and what to do about it.
#
#     tools/check.sh
#
# Free and local: needs a Mac with Xcode, and uses no service. Full output is in .build/check.
# Exits 0 only when every step passes. Runs in the bash 3.2 that macOS ships.

set -u
cd "$(dirname "$0")/.." || exit 1

# Git sets these for a hook, and they would point SwiftPM's own git calls at this repository.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX

if [ "$(uname -s)" != Darwin ]; then
  echo "tools/check.sh needs a Mac: the app draws with Metal." >&2
  exit 1
fi
for tool in swift python3; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "tools/check.sh needs $tool. Installing Xcode's command line tools gives you it: xcode-select --install" >&2
    exit 1
  fi
done

logs=.build/check
mkdir -p "$logs"
failed=""

pass() { echo "ok    $1"; }
fail() {
  echo "FAIL  $1"
  failed="$failed $2"
}
indent() { sed 's/^/      /'; }
hint() { echo "      Fix: $1"; }

# The failing checks in what the gallery or the app printed, one a line. Exits 1 if it isn't their JSON.
failing_checks() {
  python3 - "$1" <<'PY'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as file:
        out = json.load(file)
    checks = out["checks"] if "checks" in out else out["invariants"]["checks"]
except (OSError, ValueError, KeyError, TypeError):
    sys.exit(1)
for check in checks:
    if check.get("passed") is not True:
        about = check.get("about")
        rest = {k: v for k, v in check.items() if k not in ("about", "name", "passed", "detail")}
        detail = check.get("detail") or ", ".join(f"{k} {v}" for k, v in sorted(rest.items()))
        print((f"{about}: " if about else "") + check["name"] + (f" ({detail})" if detail else ""))
PY
}

# 1. The hook, the git wrapper and the setup scripts, on throwaway repositories.
if tools/test-guardrails.sh >"$logs/guardrails.log" 2>&1; then
  pass "guardrails"
else
  fail "guardrails" guardrails
  grep -E '^FAIL' "$logs/guardrails.log" | head -20 | indent
  hint "the script it names, not the test. Everything: $logs/guardrails.log"
fi

# 2. Build. Nothing after it can run without it.
if swift build >"$logs/build.log" 2>&1; then
  pass "build"
else
  fail "build" build
  grep -E 'error:' "$logs/build.log" | sort -u | head -20 | indent
  hint "the first error, then run tools/check.sh again. Everything: $logs/build.log"
  echo
  echo "Stopped: the other steps need a build."
  exit 1
fi
bin="$(swift build --show-bin-path 2>/dev/null)"

# 3. Tests.
if swift test >"$logs/test.log" 2>&1; then
  pass "tests"
else
  fail "tests" tests
  grep -E 'error:' "$logs/test.log" | sort -u | head -20 | indent
  hint "the code, not the expected value, unless the behavior was meant to change. Everything: $logs/test.log"
fi
# A skipped test checks nothing, so it's said even when the rest pass.
skipped="$(grep -E '^Test Case .* skipped' "$logs/test.log" | sed -E "s/^Test Case '([^']*)'.*/\1/" | sort -u)"
if [ -n "$skipped" ]; then
  echo "note  skipped, so not checked:"
  echo "$skipped" | indent
fi

# 4. The gallery: real pointer, key and VoiceOver input through a canvas.
if "$bin/ZeroKitUIGallery" --check >"$logs/gallery.json" 2>"$logs/gallery.err"; then
  pass "gallery"
else
  fail "gallery" gallery
  if found="$(failing_checks "$logs/gallery.json")" && [ -n "$found" ]; then
    echo "$found" | head -20 | indent
    hint "the primitive, or its page in Sources/ZeroKitUIGallery. Everything: $logs/gallery.json"
  else
    tail -5 "$logs/gallery.err" | indent
    hint "it stopped before it finished. Run: swift run ZeroKitUIGallery --check"
  fi
fi

# 5. The app, rendered off screen.
inspect() { "$bin/Substrate" --agent-inspect --assert-invariants >"$logs/app.json" 2>"$logs/app.err"; }
if inspect; then
  pass "app"
else
  found="$(failing_checks "$logs/app.json")" || found=""
  # One slow frame on a busy Mac isn't a slow app. Two in a row may be.
  case "$found" in
    cpu_encode_under_120hz_budget*)
      if [ "$(echo "$found" | wc -l)" -eq 1 ]; then
        echo "note  the app's frame was over budget once, so it's inspected again"
        if inspect; then found=passed; else found="$(failing_checks "$logs/app.json")" || found=""; fi
      fi ;;
  esac
  if [ "$found" = passed ]; then
    pass "app"
  else
    fail "app" app
    if [ -n "$found" ]; then
      echo "$found" | indent
      case "$found" in
        *precompiled_shaders_loaded*) hint "run tools/compile-metallib.sh, then commit ZeroKitCompiledShaders.swift" ;;
        *) hint "see the checks at the end of Sources/Substrate/App/AgentInspect.swift. Everything: $logs/app.json" ;;
      esac
    else
      tail -5 "$logs/app.err" | indent
      hint "it stopped before it finished. Run: .build/debug/Substrate --agent-inspect --assert-invariants"
    fi
  fi
fi

# 6. The playground: a thing of each kind opens by itself, and the inspector has its controls.
if python3 tools/check-playground.py "$bin/Substrate" >"$logs/playground.log" 2>&1; then
  pass "playground"
else
  fail "playground" playground
  head -10 "$logs/playground.log" | indent
  hint "what each kind of thing has is in Sources/SubstrateCore/Inspector/Inspector+Item.swift. Everything: $logs/playground.log"
fi

echo
if [ -n "$failed" ]; then
  echo "Failed:$failed"
  exit 1
fi
echo "Everything passed."
