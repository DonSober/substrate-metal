#!/usr/bin/env python3
"""
Substrate's MCP stdio server for ZeroKit's headless inspector (no dependencies).

Adapted from ZeroKit's `Scripts/zerokit-mcp.py` (see docs/zerokit/CHANGES.md). It runs
`Substrate --agent-inspect` and hands the JSON back to the agent:
  - `zerokit_inspect`: render the page off screen at 2x, run ordered actions (click by hit-region ID,
    hover, drag, scroll, swipe, type, key, change, step, resize, record), and return every hit
    region, the NSAccessibility tree, frame metrics and invariant checks; optionally the PNG.
  - `zerokit_diagnose_click`: can this hit-region ID be clicked, or what covers it?

Build first (`swift build`); the newest of .build/{debug,release}/Substrate is used.
Registered for Claude Code in the project's `.mcp.json`.
"""

import base64
import json
import os
import subprocess
import sys
import tempfile

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))

CHANGES = ["week", "month", "next", "prev", "focus", "list", "grid", "timeline"]
OPS = ["step", "hover", "click", "rightclick", "diagnose_click", "drag", "press", "dragto", "release", "blur", "scroll", "swipe",
       "pinch", "type", "key", "keyup", "change", "resize", "record"]


def resolve_binary() -> tuple[list[str], int]:
    """The newest built binary, or `swift run` when there is none."""
    candidates = [
        os.path.join(REPO_ROOT, ".build", "release", "Substrate"),
        os.path.join(REPO_ROOT, ".build", "debug", "Substrate"),
    ]
    existing = [p for p in candidates if os.path.isfile(p) and os.access(p, os.X_OK)]
    if existing:
        return [max(existing, key=os.path.getmtime)], 60
    return ["swift", "run", "--package-path", REPO_ROOT, "Substrate"], 300


def run_inspect(arguments: dict) -> dict:
    cmd, timeout_s = resolve_binary()
    cmd = cmd + ["--agent-inspect"]
    for key in ("size", "buttons", "scroll", "change", "pointer", "at"):
        if arguments.get(key) not in (None, ""):
            cmd += ["--" + key, str(arguments[key])]

    include_image = bool(arguments.get("include_image"))
    screenshot_path = arguments.get("screenshot")
    if screenshot_path:
        # The path comes from the agent, and the binary writes over whatever is there.
        screenshot_path = os.path.realpath(os.path.join(REPO_ROOT, str(screenshot_path)))
        roots = [os.path.realpath(REPO_ROOT), os.path.realpath(tempfile.gettempdir())]
        inside = any(os.path.commonpath([root, screenshot_path]) == root for root in roots)
        in_git = os.sep + ".git" + os.sep in screenshot_path
        if not inside or in_git or not screenshot_path.lower().endswith(".png"):
            return {
                "content": [{"type": "text", "text": "screenshot takes a .png path in this repository or the temporary folder."}],
                "isError": True,
            }
    temp_png = None
    if include_image and not screenshot_path:
        fd, temp_png = tempfile.mkstemp(prefix="zerokit_mcp_", suffix=".png")
        os.close(fd)
        screenshot_path = temp_png

    if screenshot_path:
        cmd += ["--screenshot", str(screenshot_path)]
    if arguments.get("actions"):
        cmd += ["--actions", json.dumps(arguments["actions"])]
    if arguments.get("assert_invariants"):
        cmd.append("--assert-invariants")

    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout_s, cwd=REPO_ROOT)
    except subprocess.TimeoutExpired:
        if temp_png and os.path.exists(temp_png):
            os.unlink(temp_png)
        return {
            "content": [{"type": "text", "text": f"Substrate inspect timed out after {timeout_s}s."}],
            "isError": True,
        }
    except OSError as exc:
        if temp_png and os.path.exists(temp_png):
            os.unlink(temp_png)
        return {
            "content": [{"type": "text", "text": f"Failed to execute Substrate inspect binary: {exc}"}],
            "isError": True,
        }

    stdout = proc.stdout.strip()
    stderr = proc.stderr.strip()
    is_error = proc.returncode != 0

    if stdout:
        try:
            json.loads(stdout)
            text = stdout
        except json.JSONDecodeError:
            text = stdout + (f"\n[stderr]\n{stderr}" if stderr else "")
            is_error = True
    else:
        text = stderr or f"Substrate inspect exited with code {proc.returncode} and empty output."
        is_error = True

    content: list[dict] = [{"type": "text", "text": text}]
    if not is_error and include_image and screenshot_path and os.path.isfile(screenshot_path):
        try:
            raw = open(screenshot_path, "rb").read()
            if raw:
                b64 = base64.b64encode(raw).decode("ascii")
                content.append({"type": "image", "data": b64, "mimeType": "image/png"})
        except OSError:
            pass
    if temp_png and os.path.exists(temp_png):
        try:
            os.unlink(temp_png)
        except OSError:
            pass

    return {"content": content, "isError": is_error}


PAGE_PROPS = {
    "size": {"type": "string", "description": "Viewport in pt, e.g. '1440x900' (the default)"},
    "buttons": {"type": "string", "enum": ["glass", "web"], "description": "Button faces"},
    "scroll": {"type": "number", "description": "Scroll the panel this many pt down first"},
    "change": {"type": "string", "enum": CHANGES, "description": "Apply this change before the actions"},
    "pointer": {"type": "string", "description": "Rest the pointer at x,y first"},
    "at": {"type": "number", "description": "Milliseconds to advance after the setup, at 120 Hz"},
}

TOOLS = [
    {
        "name": "zerokit_inspect",
        "description": (
            "Render Substrate's page off screen at 2x, run ordered interactions (click/hover by hit-region "
            "ID or point, drag, scroll, swipe the heat map, pinch to zoom a story's stage, type, key, change period or layout, step the "
            "clock, resize, record frames), then return every hit region, the NSAccessibility tree, frame "
            "metrics and invariant checks (non-blank frame, AX tree, no ghost clicks, precompiled shaders, "
            "draw counts within their limits). Set include_image to get the PNG too."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                **PAGE_PROPS,
                "screenshot": {"type": "string", "description": "Optional output PNG path"},
                "include_image": {"type": "boolean", "description": "Also return the rendered PNG as an image block"},
                "actions": {
                    "type": "array",
                    "description": "Ordered interactions, run before the final capture.",
                    "items": {
                        "type": "object",
                        "properties": {
                            "op": {"type": "string", "enum": OPS},
                            "id": {"type": "string", "description": "Hit-region ID (click, rightclick, diagnose_click, hover, press): the pointer goes to its middle, and the log says what it was over, what the press came to, or the menu a right click gets. press leaves the button down for dragto (x, y), release, or blur (the window stops being key); each of those logs what is still held"},
                            "x": {"type": "number"}, "y": {"type": "number"},
                            "clear": {"type": "boolean", "description": "hover: take the pointer away"},
                            "fromX": {"type": "number"}, "fromY": {"type": "number"},
                            "toX": {"type": "number"}, "toY": {"type": "number"},
                            "dy": {"type": "number", "description": "scroll: pt down"},
                            "dx": {"type": "number", "description": "swipe: pt sideways"},
                            "delta": {"type": "number", "description": "pinch: 1.0 doubles the zoom"},
                            "zone": {"type": "string", "description": "swipe: zone ID (default the heat map)"},
                            "frames": {"type": "integer"},
                            "dt": {"type": "number", "description": "Seconds per frame"},
                            "dir": {"type": "string", "description": "drag/record: folder for frame PNGs"},
                            "width": {"type": "number"}, "height": {"type": "number"},
                            "text": {"type": "string"},
                            "key": {"type": "string", "description": "return, escape, tab, backspace, space, arrows, or a letter/digit"},
                            "hold": {"type": "boolean", "description": "key: leave it down until a keyup"},
                            "cmd": {"type": "boolean"}, "shift": {"type": "boolean"}, "option": {"type": "boolean"},
                            "to": {"type": "string", "enum": CHANGES, "description": "change: what to apply"},
                        },
                        "required": ["op"],
                    },
                },
                "assert_invariants": {"type": "boolean"},
            },
        },
    },
    {
        "name": "zerokit_diagnose_click",
        "description": (
            "Check whether a hit-region ID can be clicked, or which higher or clipping region intercepts it."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {**PAGE_PROPS, "target_id": {"type": "string"}},
            "required": ["target_id"],
        },
    },
]


def send(obj: dict) -> None:
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


def main() -> None:
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except json.JSONDecodeError as exc:
            send({
                "jsonrpc": "2.0",
                "id": None,
                "error": {"code": -32700, "message": f"Parse error: {exc}"},
            })
            continue
        if not isinstance(req, dict):
            continue
        req_id = req.get("id")
        method = req.get("method")
        params = req.get("params") or {}

        if method == "initialize":
            send({
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "protocolVersion": "2024-11-05",
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "substrate-zerokit-inspect", "version": "1.0.0"},
                },
            })
        elif method == "notifications/initialized":
            continue
        elif method == "ping":
            send({"jsonrpc": "2.0", "id": req_id, "result": {}})
        elif method == "tools/list":
            send({"jsonrpc": "2.0", "id": req_id, "result": {"tools": TOOLS}})
        elif method == "tools/call":
            name = params.get("name")
            args = params.get("arguments")
            if not isinstance(args, dict):
                args = {}
            if name == "zerokit_inspect":
                res = run_inspect(args)
            elif name == "zerokit_diagnose_click":
                target_id = args.get("target_id")
                if not isinstance(target_id, str) or not target_id.strip():
                    res = {
                        "content": [{"type": "text", "text": "Missing required argument: 'target_id'."}],
                        "isError": True,
                    }
                else:
                    page = {k: args[k] for k in PAGE_PROPS if k in args}
                    res = run_inspect({**page, "actions": [{"op": "diagnose_click", "id": target_id}]})
            else:
                res = {"content": [{"type": "text", "text": f"Unknown tool: {name}"}], "isError": True}
            send({"jsonrpc": "2.0", "id": req_id, "result": res})
        elif req_id is not None:
            send({
                "jsonrpc": "2.0",
                "id": req_id,
                "error": {"code": -32601, "message": f"Method not found: {method}"},
            })


if __name__ == "__main__":
    main()
