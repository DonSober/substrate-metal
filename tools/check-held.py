#!/usr/bin/env python3
"""Holds a press, takes the window's focus away, and looks for anything still held.

    tools/check-held.py <app>

A button that is down when the window stops being key is never reported up, so the canvas lets go of what is held
(`windowResignedKey`) and tells the app (`cancelActiveGestures`). Without that a drag stays gripped and a button stays
pressed until the next whole click. Prints what stayed held, one a line, and exits 1.
"""
import json, subprocess, sys

BUTTON = "new-invoice/root"
TIMELINE = "heatmap-timeline"


def run(app, actions):
    """What the app reports after `actions`, or why it didn't get that far."""
    result = subprocess.run([app, "--agent-inspect", "--actions", json.dumps(actions)], capture_output=True, text=True)
    if not result.stdout.strip():
        return None, f"the app stopped: {result.stderr.strip()[-200:]}"
    report = json.loads(result.stdout)
    failed = [a for a in report["actionLog"] if not a.get("ok", True)]
    if failed:
        return None, f"couldn't {failed[0].get('op')} {failed[0].get('target', '')}: {failed[0].get('reason')}"
    return report, None


def held_after(report, op):
    return next(a["held"] for a in report["actionLog"] if a["op"] == op)


def main(app):
    broken = []

    # A control: pressed while the button is down, and not after the focus has gone.
    report, problem = run(app, [{"op": "press", "id": BUTTON}, {"op": "blur"}])
    if problem:
        return [f"button: {problem}"]
    down, after = held_after(report, "press"), held_after(report, "blur")
    if not down["press"] or not down["part"]:
        broken.append(f"button: a press on {BUTTON} held nothing, so this can't see a release ({down})")
    elif after["press"] or after["part"]:
        broken.append(f"button: still pressed after the window lost focus ({after})")

    # The page's own drag: the heat map's timeline, which shows a closed hand while it is gripped.
    zone = next((z["rect"] for z in report["scrollZones"] if z["id"] == TIMELINE), None)
    if zone is None:
        return broken + [f"timeline: no {TIMELINE} zone on the page to press"]
    x, y = zone["x"] + zone["w"] / 2, zone["y"] + zone["h"] / 2
    report, problem = run(app, [{"op": "press", "x": x, "y": y}, {"op": "dragto", "x": x - 40, "y": y}, {"op": "blur"}])
    if problem:
        return broken + [f"timeline: {problem}"]
    down, after = held_after(report, "dragto"), held_after(report, "blur")
    if not down["press"] or down["cursor"] != "closedHand":
        broken.append(f"timeline: a press on it gripped nothing, so this can't see a release ({down})")
    elif after["press"] or after["cursor"] == "closedHand":
        broken.append(f"timeline: still gripped after the window lost focus ({after})")
    return broken


if __name__ == "__main__":
    broken = main(sys.argv[1])
    print("\n".join(broken))
    sys.exit(1 if broken else 0)
