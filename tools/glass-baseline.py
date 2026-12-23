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


def click(target):
    return {"op": "click", "id": target}


def hover(target):
    return {"op": "hover", "id": target}


def step(frames):
    """`frames` at 120 Hz."""
    return {"op": "step", "frames": frames}


def settled(action, frames=120):
    return [action, step(frames)]


def token_scenes(check):
    """The page's own states that draw the values in the Color, Ink, Shape and Motion families:
    hovers, filter chips, sort headers, focus, and motions caught part way."""
    doc = check.split(".check.")[1].split("/")[0]
    row_menu = f"menu.row/trigger:0.{doc}"
    select = settled(click(check), 60)
    chips = settled(click("menu.filter/trigger")) + settled(click("menu.filter/item:status.unpaid"), 200)
    commands = {"op": "key", "key": "k", "cmd": True}
    sort = "table.0.sort.amount/root"
    # Expanded, "Show less" is below the window: scroll it up.
    more = settled(click("table.0.more/root"), 240) + settled({"op": "scroll", "dy": 300}, 200)
    return {
        # The rail: a section that isn't current, under the pointer.
        "rail-hover": settled(hover("rail/item:3"), 60),
        # The keyboard's focus ring on the rail, which has its own radius.
        "rail-focus": settled(click("rail/item:0"), 30) + settled({"op": "key", "key": "down"}, 30),
        # A row under the pointer: its fill, edge and unchecked box.
        "row-hover": settled({"op": "hover", "x": 700, "y": 643}, 60),
        "row-menu-hover": settled(hover(row_menu), 60),
        "row-menu-open": settled(click(row_menu), 200),
        "filter-button-hover": settled(hover("menu.filter/trigger"), 60),
        "filter-menu-open": settled(click("menu.filter/trigger"), 200),
        "show-more-hover": settled(hover("table.0.more/root"), 60),
        # Every row shown, "Show less" (its chevron turned up) hovered.
        "show-less-hover": more + settled(hover("table.0.less/root"), 60),
        # Checked boxes and their tick, the selection fill and the bar over them.
        "selected-rows": select + settled({"op": "hover", "clear": True}, 60),
        "selection-button-hover": select + settled(hover("selection.agent/root"), 60),
        "selection-clear-hover": select + settled(hover("selection.clear/root"), 60),
        "chips": chips + settled({"op": "hover", "clear": True}, 60),
        "chip-remove-hover": chips + settled(hover("toolbar.filter.remove.unpaid/root"), 60),
        "chip-clear-hover": chips + settled(hover("toolbar.filter.clear/root"), 60),
        "chip-add-hover": chips + settled(hover("menu.filter/trigger"), 60),
        # A column header's tab and clearing glyph under the pointer, then sorted.
        "sort-hover": settled(hover(sort), 90),
        "sorted": settled(click(sort), 200),
        # The command menu: the hairline under its field.
        "commands-open": settled(commands, 200),
        "search-typed": settled(click("search/control"), 40) + settled({"op": "type", "text": "north"}, 300),

        # Motions caught part way. The clock is fixed, so a frame count is a moment.
        "hover-fade-mid": settled(hover("table.0.more/root"), 7),
        # The bar's first entry snaps; from the second it rises from where it left to.
        "selection-bar-entering": (select + settled(click("selection.clear/root"), 120)
                                   + [click(check), step(8)]),
        "selection-bar-leaving": select + [click("selection.clear/root"), step(8)],
        "row-batch-mid": [click("table.0.more/root"), step(18)],
        "row-batch-less-mid": more + [click("table.0.less/root"), step(18)],
        # "north" leaves only three results: letters and status icons change in the rows that stay,
        # then the other tables, reflowed down to one row, fold away.
        "search-morph-mid": settled(click("search/control"), 40) + [{"op": "type", "text": "north"}, step(20)],
        "section-fold-mid": (settled(click("search/control"), 40) + settled({"op": "scroll", "dy": 300}, 60)
                             + [{"op": "type", "text": "north"}, step(112)]),
        # The next period: cell and header letters, statuses, rings and the period's own rows.
        "period-step-early": [click("period.next/root"), step(8)],
        "period-step-mid": [click("period.next/root"), step(24)],
        "select-rows-arriving": [click("period/trigger"), step(24)],
        # The command menu, which comes from where the selection bar would.
        "commands-arriving": [commands, step(8)],
        "menu-rows-arriving": [click(row_menu), step(7)],
        "sort-clearing-mid": (settled(click(sort), 200) + settled(click(sort), 200)
                              + [click(sort), step(12)]),
        # The grid and card layouts' hairlines and shapes.
        "layout-grid": settled(click("toolbar.layout/item:1"), 240),
        "layout-third": settled(click("toolbar.layout/item:2"), 240),
    }


def scenes():
    """Every glass surface the app draws, at rest and in motion, the page states that draw the
    tunable values, and the playground's panels. Points are in page points at the reference viewport
    (1440 × 900)."""
    check = table_check_id()

    def story(name):
        """The component browser (rail.2) with one story open."""
        return [{"op": "click", "id": "rail/item:2"}, {"op": "step", "frames": 30},
                {"op": "click", "id": f"cb.story.{name}/root"}, {"op": "step", "frames": 30}]

    return {
        **token_scenes(check),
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
        failed_checks = [c["name"] for c in invariants["checks"] if not c["passed"]]
        failed_actions = [a for a in first["actionLog"] if not a.get("ok", True)]
        record = {
            "actions": actions,
            "gpuExecMsMedian": statistics.median(times),
            "gpuExecMsRuns": times,
            "metrics": first["metrics"],
            "invariantsPassed": invariants["allPassed"],
            "failedChecks": failed_checks,
            "failedActions": failed_actions,
        }
        (out_dir / f"{name}.json").write_text(json.dumps(record, indent=2) + "\n")
        flag = "" if invariants["allPassed"] and not failed_actions else f"  (failed: {failed_checks or failed_actions})"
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
