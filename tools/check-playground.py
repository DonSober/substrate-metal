#!/usr/bin/env python3
"""Guards the rule a system view's panel is built on: it shows what's focused, never what's toggled
on, so flipping any toggle leaves it as it was.

    tools/check-playground.py <app>

Prints what broke, one a line, and exits 1. Works on a copy of the saved files.
"""
import json, os, shutil, subprocess, sys, tempfile
from pathlib import Path

# Each view: what to type in the finder, and the prefix of its panel's row ids.
VIEWS = {"material": "gl.", "color": "color.", "type": "ty.", "motion": "mo.", "shape": "sh."}

root = Path(__file__).resolve().parent.parent


def hits(app, actions, presets):
    result = subprocess.run([app, "--agent-inspect", "--actions", json.dumps(actions)], capture_output=True,
                            text=True, env=dict(os.environ, SUBSTRATE_PRESETS=presets))
    report = json.loads(result.stdout)
    failed = [a for a in report["actionLog"] if not a.get("ok", True)]
    if failed:
        sys.exit(f"couldn't {failed[0].get('op')} {failed[0].get('target')}: {failed[0].get('reason')}")
    return [h["id"] for h in report["hitRegions"]]


def main(app):
    step = {"op": "step", "frames": 30}
    broken = []
    with tempfile.TemporaryDirectory() as presets:
        for f in root.glob("Sources/*/Resources/*.json"):
            shutil.copy(f, presets)
        for view, prefix in VIEWS.items():
            opened = [{"op": "click", "id": "rail/item:2"}, step, {"op": "key", "key": "k", "cmd": True}, step,
                      {"op": "type", "text": view}, step, {"op": "key", "key": "return"}, step]
            before = hits(app, opened, presets)
            rows = [h for h in before if h.startswith(prefix)]
            toggles = [h for h in before if h.startswith(f"{view}.toggles/item:")]
            if not rows or not toggles:
                broken.append(f"{view}: found {len(rows)} panel rows and {len(toggles)} toggles")
            for toggle in toggles:
                after = hits(app, opened + [{"op": "click", "id": toggle}, step], presets)
                if [h for h in after if h.startswith(prefix)] != rows:
                    broken.append(f"{view}: flipping {toggle.split(':')[-1]} changed the panel")
    print("\n".join(broken))
    return 1 if broken else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
