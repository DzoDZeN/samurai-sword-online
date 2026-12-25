#!/usr/bin/env python3
"""Runs the complete Samurai Sword Online test suite.

Steps:
    unit         - GameCore unit tests (headless Godot, tests/unit)
    network      - network/protocol E2E tests (tests/network, 14 scenarios)
    integration  - multi-process integration tests (tests/integration, 4 scenarios)
    ui           - UI mock smoke tests (all screens/states, headless, no errors/leaks)

Usage:
    python tools/run_all_tests.py
    python tools/run_all_tests.py --only=unit,ui
    python tools/run_all_tests.py --skip=network,integration
    python tools/run_all_tests.py --list

Exit code: 0 only when every selected step passed.
"""

from __future__ import annotations

import os
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_GODOT = Path(r"D:\tools\godot-4.8-stable\Godot_v4.8-stable_win64_console.exe")

STEP_ORDER = ["unit", "network", "integration", "ui"]

# Extra Windows env vars for a clean UTF-8 subprocess output.
ERROR_PATTERNS = (
    "SCRIPT ERROR",
    "Parse Error",
    "ERROR:",
    "ObjectDB instances leaked",
    "resources still in use at exit",
    "Orphan StringName",
)

# (name, extra CLI args appended after `--`)
UI_SMOKE_CASES: list[tuple[str, list[str]]] = [
    ("menu", ["--ui-mock=menu"]),
    ("connection", ["--ui-mock=connection"]),
    ("connection-error", ["--ui-mock=connection", "--ui-mock-state=error"]),
    ("lobby", ["--ui-mock=lobby"]),
    ("lobby-ready", ["--ui-mock=lobby", "--ui-mock-state=all_ready"]),
    ("lobby-admin", ["--ui-mock=lobby", "--ui-mock-state=admin"]),
    ("lobby-admin-all-ready", ["--ui-mock=lobby", "--ui-mock-state=admin_all_ready"]),
    ("lobby-admin-finished", ["--ui-mock=lobby", "--ui-mock-state=admin_finished"]),
    ("table", ["--ui-mock=table"]),
    ("table-discard", ["--ui-mock=table", "--ui-mock-state=discard"]),
    ("table-admin", ["--ui-mock=table", "--ui-mock-state=admin"]),
    ("table-admin-discard", ["--ui-mock=table", "--ui-mock-state=admin_discard"]),
    ("pending-parry", ["--ui-mock=pending", "--ui-mock-pending=parry"]),
    ("pending-battle-cry", ["--ui-mock=pending", "--ui-mock-pending=battle_cry"]),
    ("pending-jujutsu", ["--ui-mock=pending", "--ui-mock-pending=jujutsu"]),
    ("pending-bushido", ["--ui-mock=pending", "--ui-mock-pending=bushido"]),
    ("pending-ieyasu", ["--ui-mock=pending", "--ui-mock-pending=ieyasu_draw"]),
    ("result", ["--ui-mock=result"]),
    ("result-swordmaster", ["--ui-mock=result", "--ui-mock-state=swordmaster"]),
]


# ---------------------------------------------------------------------------
# Output helpers (console code pages differ; never crash on Cyrillic)
# ---------------------------------------------------------------------------


def out(text: str = "") -> None:
    try:
        print(text, flush=True)
    except UnicodeEncodeError:
        enc = sys.stdout.encoding or "ascii"
        print(text.encode(enc, errors="replace").decode(enc, errors="replace"), flush=True)


def decode(data: bytes | None) -> str:
    if not data:
        return ""
    return data.decode("utf-8", errors="replace")


def resolve_godot() -> str:
    for key in ("GODOT_BIN", "GODOT"):
        value = os.environ.get(key, "")
        if value and (Path(value).exists() or not Path(value).is_absolute()):
            return value
    if DEFAULT_GODOT.exists():
        return str(DEFAULT_GODOT)
    return "godot"


def base_env() -> dict[str, str]:
    env = os.environ.copy()
    if not env.get("GODOT_BIN") and not env.get("GODOT"):
        godot = resolve_godot()
        if godot != "godot":
            env["GODOT_BIN"] = godot
    env["PYTHONIOENCODING"] = "utf-8"
    return env


def run_cmd(cmd: list[str], timeout: float) -> tuple[int, str]:
    """Runs a command, returns (exit_code, combined decoded output)."""
    try:
        proc = subprocess.run(
            cmd,
            cwd=str(ROOT),
            env=base_env(),
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            timeout=timeout,
        )
        return proc.returncode, decode(proc.stdout)
    except subprocess.TimeoutExpired as exc:
        text = decode(exc.stdout)
        return 124, text + f"\n[TIMEOUT after {timeout:.0f}s]"
    except OSError as exc:
        return 127, f"[FAILED TO START] {exc}"


def tail_lines(text: str, count: int) -> str:
    lines = [ln for ln in text.splitlines() if ln.strip() != ""]
    return "\n".join(lines[-count:]) if lines else "(no output)"


def has_runtime_error(text: str) -> list[str]:
    found: list[str] = []
    for pattern in ERROR_PATTERNS:
        for line in text.splitlines():
            if pattern in line:
                found.append(line.strip())
    return found


# ---------------------------------------------------------------------------
# Steps
# ---------------------------------------------------------------------------


def step_unit() -> tuple[bool, str, str]:
    godot = resolve_godot()
    cmd = [godot, "--headless", "--path", str(ROOT), "--script", "res://tests/unit/run_unit_tests.gd"]
    code, text = run_cmd(cmd, timeout=300)
    errs = has_runtime_error(text)
    summary = ""
    for line in text.splitlines():
        if "UNIT TESTS:" in line:
            summary = line.strip()
    if code != 0 or errs or not summary:
        detail = tail_lines(text, 25)
        if errs:
            detail = "runtime errors:\n" + "\n".join(errs[:10]) + "\n" + detail
        return False, f"exit={code}", detail
    return True, summary, ""


def step_external(script: Path, timeout: float) -> tuple[bool, str, str]:
    cmd = [sys.executable, str(script)]
    code, text = run_cmd(cmd, timeout=timeout)
    summary = ""
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.startswith("NETWORK TESTS:") or stripped.startswith("INTEGRATION TESTS:"):
            summary = stripped
    if code != 0 or not summary or re.search(r"\b[1-9]\d* failed\b", summary):
        return False, f"exit={code}", tail_lines(text, 40)
    return True, summary, ""


def step_network() -> tuple[bool, str, str]:
    return step_external(ROOT / "tests" / "network" / "run_network_tests.py", timeout=900)


def step_integration() -> tuple[bool, str, str]:
    return step_external(ROOT / "tests" / "integration" / "run_integration_tests.py", timeout=900)


def step_ui() -> tuple[bool, str, str]:
    godot = resolve_godot()
    passed = 0
    failures: list[str] = []
    for name, mock_args in UI_SMOKE_CASES:
        cmd = [godot, "--headless", "--path", str(ROOT), *mock_args, "--ui-mock-exit"]
        code, text = run_cmd(cmd, timeout=60)
        errs = has_runtime_error(text)
        if code == 124 or code != 0 or errs:
            detail = "; ".join(errs[:3]) if errs else tail_lines(text, 6).replace("\n", " | ")
            failures.append(f"{name}: exit={code} {detail}")
            out(f"  [UI FAIL] {name}: exit={code}")
            for line in errs[:5]:
                out(f"    {line}")
            if not errs:
                out("    " + tail_lines(text, 4).replace("\n", "\n    "))
        else:
            passed += 1
            out(f"  [UI OK] {name}")
    summary = f"UI MOCK SMOKE: {passed}/{len(UI_SMOKE_CASES)} screens passed"
    if failures:
        return False, f"{passed}/{len(UI_SMOKE_CASES)}", "\n".join(failures)
    return True, summary, ""


STEPS = {
    "unit": ("GameCore unit tests", step_unit),
    "network": ("Network E2E tests", step_network),
    "integration": ("Integration tests (1 server + N clients)", step_integration),
    "ui": ("UI mock smoke tests (headless screens)", step_ui),
}


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------


def select_steps(argv: list[str]) -> list[str]:
    only: list[str] = []
    skip: list[str] = []
    for arg in argv:
        if arg == "--list":
            for name in STEP_ORDER:
                out(f"{name}: {STEPS[name][0]}")
            raise SystemExit(0)
        if arg.startswith("--only="):
            only = [s.strip() for s in arg[len("--only="):].split(",") if s.strip()]
        elif arg.startswith("--skip="):
            skip = [s.strip() for s in arg[len("--skip="):].split(",") if s.strip()]
        elif arg in ("-h", "--help"):
            out(__doc__ or "")
            raise SystemExit(0)
        else:
            out(f"Unknown argument: {arg}")
            raise SystemExit(2)
    unknown = [s for s in only + skip if s not in STEPS]
    if unknown:
        out(f"Unknown step(s): {', '.join(unknown)}. Known: {', '.join(STEP_ORDER)}")
        raise SystemExit(2)
    selected = [s for s in STEP_ORDER if (not only or s in only) and s not in skip]
    if not selected:
        out("No steps selected.")
        raise SystemExit(2)
    return selected


def main(argv: list[str]) -> int:
    selected = select_steps(argv)
    out("=" * 62)
    out("Samurai Sword Online - full test suite")
    out(f"Godot: {resolve_godot()}")
    out(f"Steps: {', '.join(selected)}")
    out("=" * 62)
    results: list[tuple[str, bool, str, str]] = []
    t_all = time.monotonic()
    for name in selected:
        title, fn = STEPS[name]
        t0 = time.monotonic()
        out("")
        out(f"--- [{name}] {title} ---")
        ok, summary, detail = fn()
        elapsed = time.monotonic() - t0
        results.append((name, ok, summary, detail))
        status = "PASS" if ok else "FAIL"
        out(f"[{status}] {name} ({summary or 'no summary'}) in {elapsed:.1f}s")
        if not ok and detail:
            out(detail)
    total = time.monotonic() - t_all
    out("")
    out("=" * 62)
    passed = sum(1 for r in results if r[1])
    for name, ok, summary, _ in results:
        out(f"  {'PASS' if ok else 'FAIL'}  {name:<12} {summary}")
    out(f"ALL TESTS: {passed}/{len(results)} steps passed, {len(results) - passed} failed, {total:.1f}s")
    out("=" * 62)
    return 0 if passed == len(results) else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
