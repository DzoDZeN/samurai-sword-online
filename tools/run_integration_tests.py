#!/usr/bin/env python3
"""Wrapper around tests/integration/run_integration_tests.py.

Usage:
    python tools/run_integration_tests.py
    python tools/run_integration_tests.py --only=resume
    python tools/run_integration_tests.py --list

Sets GODOT_BIN to the local portable Godot binary when it exists and the
environment does not already override it. All arguments are passed through.
Exit code is the exit code of the integration test runner.
"""

from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_GODOT = Path(r"D:\tools\godot-4.8-stable\Godot_v4.8-stable_win64_console.exe")


def main(argv: list[str]) -> int:
    env = os.environ.copy()
    if not env.get("GODOT_BIN") and not env.get("GODOT") and DEFAULT_GODOT.exists():
        env["GODOT_BIN"] = str(DEFAULT_GODOT)
    env.setdefault("PYTHONIOENCODING", "utf-8")
    cmd = [sys.executable, str(ROOT / "tests" / "integration" / "run_integration_tests.py"), *argv]
    return subprocess.call(cmd, cwd=str(ROOT), env=env)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
