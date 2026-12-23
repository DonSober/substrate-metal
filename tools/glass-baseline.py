#!/usr/bin/env python3
"""The render set every step of the glass material migration is diffed against
(docs/zerokit/glass-material.md).

    tools/glass-baseline.py capture <dir> [--runs 5]
    tools/glass-baseline.py compare <before-dir> <after-dir>

capture renders each scene below through `--agent-inspect` at 2x with invariants asserted, `--runs`
times. It keeps the first run's PNG, checks every run drew the same pixels (the renders are on a
fixed clock, so they must), and writes <name>.json beside it: the median GPU time of the captured
frame (`gpuExecMs`, the command buffer's GPU start to end), every run's time, and the frame's
other metrics. Build first (`swift build`); it runs `.build/debug/Substrate`.

compare reports, per render, how many pixels differ (`tools/pixdiff.mjs`) and the change in
median GPU time. It exits 1 if any render differs, so a zero-diff step can gate on it.
"""
import json
import statistics
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / ".build" / "debug" / "Substrate"
PIXDIFF = ROOT / "tools" / "pixdiff.mjs"


def table_check_id():
    """The first row checkbox's hit id; doc ids come from the seed, so look one up."""
    out = json.loads(subprocess.run([str(APP), "--agent-inspect"], capture_output=True, text=True,
                                    check=True).stdout)
    for region in out.get("hitRegions", []):
        if ".check." in region.get("id", ""):
            return region["id"]
    raise SystemExit("glass-baseline: no row checkbox in the page")


def scenes():
    """Every glass surface the app draws, at rest and in motion, and the playground's panels. Points are in page points at the
    reference viewport (1440 × 900)."""
    check = table_check_id()

    def story(name):
        """The component browser (rail.2) with one story open."""
        return [{"op": "click", "id": "rail/item:2"}, {"op": "step", "frames": 30},
                {"op": "click", "id": f"cb.story.{name}/root"}, {"op": "step", "frames": 30}]

    return {
        # The page at rest: the period trigger's pill, the pager, the layout indicator (liquid fields).
        "rest": [],
        # The period select opening (mid-animation) and open: field pill crossfading to the frosted
        # house.
        "select-opening": [{"op": "click", "id": "period/trigger"}, {"op": "step", "frames": 15}],
        "select-open": [{"op": "click", "id": "period/trigger"}, {"op": "step", "frames": 80}],
        "select-hover": [{"op": "click", "id": "period/trigger"}, {"op": "step", "frames": 80},
                         {"op": "hover", "id": "period/item:quarter"}, {"op": "step", "frames": 40}],
        # The pager's two buttons in one field, one hovered.
        "pager-hover": [{"op": "hover", "id": "period.next/root"}, {"op": "step", "frames": 40}],
        # The search field's glass (a house, through `textEditor`), focused.
        "search-focused": [{"op": "click", "id": "search/control"}, {"op": "step", "frames": 40}],
        # The selection bar (a house) docked over the rows.
        "selection-bar": [{"op": "click", "id": check}, {"op": "step", "frames": 60}],
        # The heat map's tooltip (a house) over the tiles.
        "heatmap-tooltip": [{"op": "hover", "x": 600, "y": 262}, {"op": "step", "frames": 60}],
        # The Material view (component browser, rail.2): the app's glass controls, an open menu and
        # the tooltip over a gradient and text, the menu given time to open.
        "material": story("material") + [{"op": "step", "frames": 240}],
        # The playground's own panels, beside the story each shows.
        "playground-docrow": story("docRow"),
        "playground-filtermenu": story("filterMenu"),
        "playground-motion": story("motion"),
    }


def render(actions, png):
    result = subprocess.run(
        [str(APP), "--agent-inspect", "--assert-invariants", "--screenshot", str(png),
         "--actions", json.dumps(actions)],
        capture_output=True, text=True)
    if result.returncode != 0 and not result.stdout.strip():
        raise SystemExit(f"glass-baseline: render failed: {result.stderr.strip()}")
    return json.loads(result.stdout)


def pixdiff(a, b):
    result = subprocess.run(["node", str(PIXDIFF), str(a), str(b)], capture_output=True, text=True)
    return json.loads(result.stdout)


def capture(out_dir, runs):
    out_dir.mkdir(parents=True, exist_ok=True)
    scratch = out_dir / ".runs"
    scratch.mkdir(exist_ok=True)
    failed = False
    for name, actions in scenes().items():
        png = out_dir / f"{name}.png"
        times, first = [], None
        for run in range(runs):
            target = png if run == 0 else scratch / f"{name}-{run}.png"
            report = render(actions, target)
            if first is None:
                first = report
            times.append(report["metrics"]["gpuExecMs"])
            if run > 0:
                diff = pixdiff(png, target)
                if diff.get("differing"):
                    print(f"  {name}: run {run + 1} drew differently: {diff}")
                    failed = True
                target.unlink()
        invariants = first["invariants"]
        failed_actions = [a for a in first["actionLog"] if not a.get("ok", True)]
        record = {
            "actions": actions,
            "gpuExecMsMedian": statistics.median(times),
            "gpuExecMsRuns": times,
            "metrics": first["metrics"],
            "invariantsPassed": invariants["allPassed"],
            "failedActions": failed_actions,
        }
        (out_dir / f"{name}.json").write_text(json.dumps(record, indent=2) + "\n")
        flag = "" if invariants["allPassed"] and not failed_actions else "  (invariants or actions failed)"
        failed = failed or bool(flag)
        print(f"  {name}: gpu {record['gpuExecMsMedian']:.2f} ms median of {runs}{flag}")
    scratch.rmdir()
    return 1 if failed else 0


def compare(before, after):
    differs = False
    for png in sorted(before.glob("*.png")):
        other = after / png.name
        if not other.exists():
            print(f"  {png.stem}: missing from {after}")
            differs = True
            continue
        diff = pixdiff(png, other)
        a = json.loads((before / f"{png.stem}.json").read_text())["gpuExecMsMedian"]
        b = json.loads((after / f"{png.stem}.json").read_text())["gpuExecMsMedian"]
        pixels = diff.get("differing", "size mismatch")
        differs = differs or pixels != 0
        extra = f", max delta {diff['maxDelta']}, box {diff['box']}" if pixels else ""
        print(f"  {png.stem}: {pixels} pixels differ{extra}; gpu {a:.2f} → {b:.2f} ms")
    return 1 if differs else 0


def main(argv):
    if len(argv) >= 2 and argv[0] == "capture":
        runs = int(argv[argv.index("--runs") + 1]) if "--runs" in argv else 5
        return capture(Path(argv[1]), runs)
    if len(argv) == 3 and argv[0] == "compare":
        return compare(Path(argv[1]), Path(argv[2]))
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
