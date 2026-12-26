#!/bin/bash
# Checks the repository: tests the guardrails, builds, builds the app again without its tooling and again for release,
# runs the tests, plays input through the gallery, inspects the app, checks the playground's views, and holds a press
# while the window loses focus.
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
# Every step but the one that sets it is for the app with its tooling.
unset SUBSTRATE_NO_TOOLING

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

# 3. The app without its tooling, in a build folder of its own. It fails when code outside Sources/SubstrateCore/Tooling
# has come to need the playground, the stories or the inspector.
if SUBSTRATE_NO_TOOLING=1 swift build --product Substrate --scratch-path .build/no-tooling >"$logs/no-tooling.log" 2>&1; then
  pass "no-tooling"
else
  fail "no-tooling" no-tooling
  grep -E 'error:' "$logs/no-tooling.log" | sort -u | head -20 | indent
  hint "reach the tooling through PageTooling (Sources/SubstrateCore/PageTooling.swift), or move the code into Sources/SubstrateCore/Tooling. Everything: $logs/no-tooling.log"
fi

# 4. The app as it ships. Every other step is a debug build, so without this one nothing compiles what only a release
# build has.
if swift build -c release --product Substrate >"$logs/release.log" 2>&1; then
  pass "release"
else
  fail "release" release
  # This build colours its errors and repeats each under the line it's on.
  sed -E $'s/\x1b\\[[0-9;]*m//g' "$logs/release.log" | grep -E '^[^ ].*error:' | grep -v 'Command line:' | sort -u | head -20 | indent
  hint "code a debug build leaves out, like the other side of an #if DEBUG. Run: swift build -c release --product Substrate. Everything: $logs/release.log"
fi

# 5. Tests. A skipped test checks nothing, so one fails the step. The tests skip for want of Metal or the app's
# fonts, which the steps after this need too: on a Mac that passes those, a skip is something broken.
swift test >"$logs/test.log" 2>&1
tested=$?
skipped="$(grep -E '^Test Case .* skipped' "$logs/test.log" | sed -E "s/^Test Case '([^']*)'.*/\1/" | sort -u)"
if [ "$tested" -eq 0 ] && [ -z "$skipped" ]; then
  pass "tests"
else
  fail "tests" tests
  if [ "$tested" -ne 0 ]; then
    grep -E 'error:' "$logs/test.log" | sort -u | head -20 | indent
    hint "the code, not the expected value, unless the behavior was meant to change. Everything: $logs/test.log"
  fi
  if [ -n "$skipped" ]; then
    echo "      skipped, so not checked:"
    echo "$skipped" | sed 's/^/        /'
    hint "what the test skips for, which its XCTSkip names. Everything: $logs/test.log"
  fi
fi

# 6. The gallery: real pointer, key and VoiceOver input through a canvas.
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

# 7. The app, rendered off screen.
if "$bin/Substrate" --agent-inspect --assert-invariants >"$logs/app.json" 2>"$logs/app.err"; then
  pass "app"
else
  fail "app" app
  if found="$(failing_checks "$logs/app.json")" && [ -n "$found" ]; then
    echo "$found" | indent
    case "$found" in
      *precompiled_shaders_loaded*) hint "run tools/compile-metallib.sh, then commit ZeroKitCompiledShaders.swift" ;;
      *within_budget*) hint "what the screen draws. If it was meant to grow, the limit is in Sources/Substrate/App/AgentInspect.swift. Everything: $logs/app.json" ;;
      *) hint "see the checks at the end of Sources/Substrate/App/AgentInspect.swift. Everything: $logs/app.json" ;;
    esac
  else
    tail -5 "$logs/app.err" | indent
    hint "it stopped before it finished. Run: .build/debug/Substrate --agent-inspect --assert-invariants"
  fi
fi

# 8. The playground: a thing of each kind opens by itself, and the inspector has its controls.
if python3 tools/check-playground.py "$bin/Substrate" >"$logs/playground.log" 2>&1; then
  pass "playground"
else
  fail "playground" playground
  head -10 "$logs/playground.log" | indent
  hint "what each kind of thing has is in Sources/SubstrateCore/Tooling/Inspector/Inspector+Item.swift. Everything: $logs/playground.log"
fi

# 9. Losing focus: a press that is down when the window stops being key is let go, on the canvas and in the app.
if python3 tools/check-held.py "$bin/Substrate" >"$logs/held.log" 2>&1; then
  pass "held"
else
  fail "held" held
  head -10 "$logs/held.log" | indent
  hint "windowResignedKey in Sources/ZeroKitMac/ZeroKitCanvasView+Input.swift, or cancelActiveGestures in Sources/Substrate/Platform/PageController.swift. Everything: $logs/held.log"
fi

echo
if [ -n "$failed" ]; then
  echo "Failed:$failed"
  exit 1
fi
echo "Everything passed."
