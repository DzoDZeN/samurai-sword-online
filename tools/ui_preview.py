#!/usr/bin/env python3
"""Launches the game in UI mock preview mode (no server required).

Uses MockClient inside scripts/ui/ui_manager.gd, so every screen and pending
state can be inspected without a running server.

Usage:
    python tools/ui_preview.py --screen menu
    python tools/ui_preview.py --screen table --state discard
    python tools/ui_preview.py --screen pending --pending battle_cry
    python tools/ui_preview.py --screen result --shot C:\\temp\\result.png
    python tools/ui_preview.py --screen lobby --state all_ready --headless

Screens:  menu | connection | lobby | table | pending | result
Pending types (with --screen pending): parry | battle_cry | jujutsu | bushido | ieyasu_draw
States:   all_ready (lobby), finished, error (connection/lobby table),
          discard/waiting/nobunaga (table), swordmaster (result)

Without --headless the game window stays open until closed. With --shot the
window opens, a PNG screenshot is saved and the process exits automatically.
With --headless the process exits after warm-up frames (smoke check).
"""

from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_GODOT = Path(r"D:\tools\godot-4.8-stable\Godot_v4.8-stable_win64_console.exe")
SCREENS = ("menu", "connection", "lobby", "table", "pending", "result")
PENDING_TYPES = ("parry", "battle_cry", "jujutsu", "bushido", "ieyasu_draw")


def resolve_godot() -> str:
    for key in ("GODOT_BIN", "GODOT"):
        value = os.environ.get(key, "")
        if value:
            return value
    if DEFAULT_GODOT.exists():
        return str(DEFAULT_GODOT)
    return "godot"


def usage() -> str:
    return __doc__ or ""


def parse(argv: list[str]) -> dict:
    opts: dict = {
        "screen": "menu",
        "pending": "",
        "state": "",
        "select": "",
        "shot": "",
        "headless": False,
        "exit": False,
    }
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg in ("-h", "--help"):
            print(usage())
            raise SystemExit(0)
        if arg in ("--headless",):
            opts["headless"] = True
            i += 1
            continue
        if arg in ("--exit",):
            opts["exit"] = True
            i += 1
            continue
        if arg.startswith("--") and "=" in arg:
            key, value = arg[2:].split("=", 1)
            i += 1
        elif arg.startswith("--") and arg[2:] in ("screen", "pending", "state", "select", "shot"):
            if i + 1 >= len(argv):
                raise SystemExit(f"Missing value for {arg}\n\n{usage()}")
            key, value = arg[2:], argv[i + 1]
            i += 2
        else:
            raise SystemExit(f"Unknown argument: {arg}\n\n{usage()}")
        if key not in ("screen", "pending", "state", "select", "shot"):
            raise SystemExit(f"Unknown option: --{key}\n\n{usage()}")
        opts[key] = value
    screen = str(opts["screen"]).strip().lower()
    if screen not in SCREENS:
        raise SystemExit(f"Unknown screen '{screen}'. Known: {', '.join(SCREENS)}")
    opts["screen"] = screen
    return opts


def main(argv: list[str]) -> int:
    opts = parse(argv)
    godot = resolve_godot()
    cmd = [godot, "--path", str(ROOT), f"--ui-mock={opts['screen']}"]
    if opts["pending"]:
        cmd.append(f"--ui-mock-pending={opts['pending']}")
    if opts["state"]:
        cmd.append(f"--ui-mock-state={opts['state']}")
    if opts["select"]:
        cmd.append(f"--ui-mock-select={opts['select']}")
    if opts["shot"]:
        shot_path = str(Path(opts["shot"]).expanduser().resolve())
        cmd.append(f"--ui-mock-shot={shot_path}")
    if opts["headless"]:
        cmd.append("--headless")
    if opts["exit"]:
        cmd.append("--ui-mock-exit")
    print("Running: " + " ".join(f'"{c}"' if " " in c else c for c in cmd), flush=True)
    return subprocess.call(cmd, cwd=str(ROOT))


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
