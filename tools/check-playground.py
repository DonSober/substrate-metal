#!/usr/bin/env python3
"""Opens every category of the playground, and one thing of each, and looks for its controls in the inspector.

    tools/check-playground.py <app>

Prints what broke, one a line, and exits 1. Works on a copy of the saved files.
"""
import json, os, shutil, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

# What to open in each category, and every section its bar should have.
ITEMS = {
    "colors/color.ink": ["color"],
    "type/text.primary": ["text"],
    "spacing/docRow.avatarGap": ["layout"],
    "sizes/commands.width": ["layout"],
    "radius/tableHeader.tabRadius": ["shape"],
    "glass/house": ["lens", "frost", "color", "edge", "shadow", "behind", "used"],
    "motion/motion.enter": ["motion"],
    "icons/Search": ["content"],
    "primitives/button": ["text", "states"],
    "components/docRow": ["content", "layout", "shape", "color", "text", "states", "motion"],
}
STEP = {"op": "step", "frames": 30}
root = Path(__file__).resolve().parent.parent


def click(id):
    return [{"op": "click", "id": id}, STEP]


def look(app, actions, presets):
    """The ids that can be pressed after `actions`, or why it didn't get that far."""
    result = subprocess.run([app, "--agent-inspect", "--inspector", "--actions", json.dumps(actions)], capture_output=True,
                            text=True, env=dict(os.environ, SUBSTRATE_PRESETS=presets))
    if not result.stdout.strip():
        return [], f"the app stopped: {result.stderr.strip()[-200:]}"
    report = json.loads(result.stdout)
    failed = [a for a in report["actionLog"] if not a.get("ok", True)]
    if failed:
        return [], f"couldn't {failed[0].get('op')} {failed[0].get('target')}: {failed[0].get('reason')}"
    return [h["id"] for h in report["hitRegions"]], None


def main(app):
    with tempfile.TemporaryDirectory() as presets:
        for f in root.glob("Sources/*/Resources/*.json"):
            shutil.copy(f, presets)

        def check(entry):
            item, sections = entry
            group = item.split("/")[0]
            opened = click("rail/item:2") + click(f"pg/group/{group}/root") + click(f"pg/tile/{item}/root")
            ids, problem = look(app, opened, presets)
            if problem:
                return [f"{item}: {problem}"]
            found = [i.split(":")[1] for i in ids if i.startswith("in.tip/trigger:")]
            broken = [f"{item}: no {s} section" for s in sections if s not in found]
            for section in [s for s in sections if s in found]:
                # The first is open already, and a press would close it.
                ids, problem = look(app, opened + (click(f"in.tip/trigger:{section}") if section != sections[0] else []), presets)
                rows = [i for i in ids if i.startswith("in.") and not i.startswith(("in.tip/", "in.bar", "in.sheet"))]
                if problem or not rows:
                    broken.append(f"{item}: {problem or f'nothing to change in {section}'}")
            return broken

        with ThreadPoolExecutor(4) as pool:
            broken = [line for lines in pool.map(check, ITEMS.items()) for line in lines]
    print("\n".join(broken))
    return 1 if broken else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
