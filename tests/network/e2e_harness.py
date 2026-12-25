"""Harness for Samurai Sword Online network E2E tests (stdlib only).

Starts a real headless Godot server (`--server`) and real headless Godot bot
processes (`tests/network/bot_client.tscn`). Each bot runs a JSON plan and
prints `BOT_SUMMARY {json}` before exiting. Python only orchestrates processes
and checks the collected protocol facts.
"""

from __future__ import annotations

import json
import os
import re
import shutil
import socket
import subprocess
import tempfile
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_GODOT = r"D:\tools\godot-4.8-stable\Godot_v4.8-stable_win64_console.exe"
GODOT = (
    os.environ.get("GODOT_BIN")
    or os.environ.get("GODOT")
    or (DEFAULT_GODOT if Path(DEFAULT_GODOT).exists() else "godot")
)
TEMP_BASE = Path(
    os.environ.get("SS_E2E_TMP")
    or r"C:\Users\Vladimir\AppData\Local\Temp\opencode"
)
TEMP_BASE.mkdir(parents=True, exist_ok=True)
KEEP_ARTIFACTS = os.environ.get("SS_E2E_KEEP", "") not in ("", "0", "false")

SERVER_ENV_KEYS = (
    "SS_PORT",
    "SS_INVITE_PASSWORD",
    "SS_INVITE_PASSWORD_FILE",
    "SS_ADMIN_PASSWORD",
    "SS_ADMIN_PASSWORD_FILE",
    "SS_GRACE_SECONDS",
    "SS_SEED",
    "SS_VERBOSE",
    "SS_JOIN_RATE_MAX",
    "SS_JOIN_RATE_WINDOW",
    "SS_JOIN_TIMEOUT",
)
KNOWN_BOOT_ERROR = "Parent node is busy adding/removing children"
HEX32_RE = re.compile(r"\b[0-9a-f]{32}\b")


def free_udp_port() -> int:
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])
    finally:
        s.close()


def clean_env() -> dict[str, str]:
    env = os.environ.copy()
    for key in SERVER_ENV_KEYS:
        env.pop(key, None)
    return env


class LineProcess:
    """Popen wrapper with a reader thread and line-wait helpers."""

    def __init__(self, args, env, cwd=None):
        self._cond = threading.Condition()
        self.lines: list[str] = []
        self.eof = False
        self.proc = subprocess.Popen(
            args,
            cwd=str(cwd) if cwd is not None else None,
            env=env,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            encoding="utf-8",
            errors="replace",
            bufsize=1,
        )
        self._thread = threading.Thread(target=self._read_loop, daemon=True)
        self._thread.start()

    def _read_loop(self) -> None:
        try:
            assert self.proc.stdout is not None
            for raw in self.proc.stdout:
                line = raw.rstrip("\r\n")
                with self._cond:
                    self.lines.append(line)
                    self._on_line_locked(line)
                    self._cond.notify_all()
        finally:
            with self._cond:
                self.eof = True
                self._cond.notify_all()

    def _on_line_locked(self, _line: str) -> None:
        pass

    def wait_line(self, predicate, timeout: float, start: int = 0) -> str | None:
        deadline = time.monotonic() + timeout
        with self._cond:
            while True:
                for line in self.lines[start:]:
                    if predicate(line):
                        return line
                remaining = deadline - time.monotonic()
                if remaining <= 0 or self.eof:
                    return None
                self._cond.wait(min(remaining, 0.2))

    def wait_eof(self, timeout: float) -> bool:
        deadline = time.monotonic() + timeout
        with self._cond:
            while not self.eof:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    return False
                self._cond.wait(min(remaining, 0.2))
            return True

    def snapshot(self) -> list[str]:
        with self._cond:
            return list(self.lines)

    def stop(self, timeout: float = 3.0) -> None:
        try:
            if self.proc.poll() is None:
                self.proc.terminate()
                try:
                    self.proc.wait(timeout=timeout)
                except subprocess.TimeoutExpired:
                    self.proc.kill()
                    self.proc.wait(timeout=timeout)
        except OSError:
            pass
        try:
            if self.proc.stdout is not None:
                self.proc.stdout.close()
        except OSError:
            pass
        self._thread.join(timeout=1.0)


class ServerProc(LineProcess):
    def __init__(
        self,
        port: int | None = None,
        *,
        password: str | None = None,
        admin_password: str | None = None,
        grace: float | None = None,
        seed: int | None = None,
        join_rate_max: int | None = None,
        join_rate_window: float | None = None,
        join_timeout: float | None = None,
        verbose: bool = False,
        extra_args: list[str] | None = None,
    ):
        self.port = port or free_udp_port()
        self.password = password
        self.admin_password = admin_password
        env = clean_env()
        if password:
            env["SS_INVITE_PASSWORD"] = password
        if admin_password:
            env["SS_ADMIN_PASSWORD"] = admin_password
        args = [
            GODOT,
            "--headless",
            "--path",
            str(ROOT),
            "--",
            "--server",
            f"--port={self.port}",
        ]
        if grace is not None:
            args.append(f"--grace={grace}")
        if seed is not None:
            args.append(f"--seed={seed}")
        if join_rate_max is not None:
            args.append(f"--join-rate-max={join_rate_max}")
        if join_rate_window is not None:
            args.append(f"--join-rate-window={join_rate_window}")
        if join_timeout is not None:
            args.append(f"--join-timeout={join_timeout}")
        if verbose:
            args.append("--verbose")
        if extra_args:
            args.extend(extra_args)
        super().__init__(args, env, cwd=ROOT)
        line = self.wait_line(
            lambda l: "[server] Samurai Sword Online" in l, timeout=35.0
        )
        if line is None:
            self.stop()
            raise AssertionError(
                "server did not print startup line; output:\n"
                + "\n".join(self.snapshot()[-30:])
            )

    def wait_log(self, needle: str, timeout: float = 5.0, start: int = 0) -> str | None:
        return self.wait_line(lambda l: needle in l, timeout=timeout, start=start)

    def has_log(self, needle: str) -> bool:
        return any(needle in l for l in self.snapshot())

    def log_text(self) -> str:
        return "\n".join(self.snapshot())

    def unexpected_errors(self) -> list[str]:
        out: list[str] = []
        for raw in self.snapshot():
            line = raw.strip()
            if not line:
                continue
            if line.startswith(
                ("ERROR:", "SCRIPT ERROR:", "USER ERROR:", "USER SCRIPT ERROR:")
            ):
                if KNOWN_BOOT_ERROR in line:
                    continue
                out.append(line)
        return out

    def secret_leaks(
        self, password: str | None = None, admin_password: str | None = None
    ) -> list[str]:
        leaks: list[str] = []
        text = self.log_text()
        if password and password in text:
            leaks.append("invite password appears in server log")
        if admin_password and admin_password in text:
            leaks.append("admin password appears in server log")
        if HEX32_RE.search(text):
            leaks.append("32-hex token-like string appears in server log")
        return leaks


class BotProc(LineProcess):
    SUMMARY_PREFIX = "BOT_SUMMARY "

    def __init__(self, scenario: "Scenario", key: str, plan: dict):
        self.key = key
        self.plan = plan
        self.summary: dict | None = None
        self.parse_error: str | None = None
        self.returncode: int | None = None
        plan_path = scenario.plans_dir / f"{key}.json"
        plan_path.write_text(json.dumps(plan, ensure_ascii=False), encoding="utf-8")
        self.plan_path = plan_path
        args = [
            GODOT,
            "--headless",
            "--path",
            str(ROOT),
            "res://tests/network/bot_client.tscn",
            "--",
            f"--plan={plan_path}",
        ]
        super().__init__(args, clean_env(), cwd=ROOT)

    def _on_line_locked(self, line: str) -> None:
        if line.startswith(self.SUMMARY_PREFIX):
            try:
                self.summary = json.loads(line[len(self.SUMMARY_PREFIX):])
            except Exception as exc:  # pragma: no cover - diagnostic path
                self.parse_error = f"{type(exc).__name__}: {exc}"

    def wait_done(self, timeout: float = 30.0) -> dict:
        deadline = time.monotonic() + timeout
        with self._cond:
            while self.summary is None and not self.eof:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    break
                self._cond.wait(min(remaining, 0.2))
        if self.summary is None:
            self.stop()
            self.returncode = self.proc.poll()
            raise AssertionError(
                f"bot {self.key} did not print BOT_SUMMARY within {timeout}s "
                f"(exit={self.returncode}, parse_error={self.parse_error}); lines:\n"
                + "\n".join(self.snapshot()[-25:])
            )
        try:
            self.returncode = self.proc.wait(timeout=max(deadline - time.monotonic(), 3.0))
        except subprocess.TimeoutExpired:
            self.stop()
            self.returncode = self.proc.poll()
            raise AssertionError(f"bot {self.key} printed summary but did not exit")
        try:
            if self.proc.stdout is not None:
                self.proc.stdout.close()
        except OSError:
            pass
        self._thread.join(timeout=1.0)
        return self.summary

    def alive(self) -> bool:
        return self.proc.poll() is None


PLAN_END_LABEL = "done"


def wait_event(
    event: str,
    where: dict | None = None,
    *,
    where_in: dict | None = None,
    occurrence: int = 1,
    timeout: float = 10.0,
    optional: bool = False,
) -> dict:
    step: dict = {"cmd": "wait", "event": event}
    if where:
        step["where"] = where
    if where_in:
        step["where_in"] = where_in
    if occurrence != 1:
        step["occurrence"] = occurrence
    if timeout != 10.0:
        step["timeout"] = timeout
    if optional:
        step["optional"] = True
    return step


def wait_state(timeout: float = 10.0, **where) -> dict:
    return {"cmd": "wait_state", "where": where, "timeout": timeout}


def wait_gate(scenario: "Scenario", gate: str, timeout: float = 20.0) -> dict:
    return {"cmd": "wait_file", "path": str(scenario.gates_dir / f"{gate}.gate"), "timeout": timeout}


def mark(label: str) -> dict:
    return {"cmd": "mark", "label": label}


def connect(
    name: str | None = None,
    password: str | None = None,
    resume: bool = True,
    admin_password: str | None = None,
) -> dict:
    step: dict = {"cmd": "connect"}
    if name is not None:
        step["name"] = name
    if password is not None:
        step["password"] = password
    if admin_password is not None:
        step["admin_password"] = admin_password
    if not resume:
        step["resume"] = False
    return step


def raw_send(msg_type: str, payload: dict | None = None, **kwargs) -> dict:
    step: dict = {"cmd": "raw_send", "type": msg_type, "payload": payload or {}}
    step.update(kwargs)
    return step


def raw_connect() -> dict:
    return {"cmd": "raw_connect"}


def set_ready(ready: bool = True) -> dict:
    return {"cmd": "set_ready", "ready": ready}


def start_game() -> dict:
    return {"cmd": "start_game"}


def rematch() -> dict:
    return {"cmd": "rematch"}


def kick_all() -> dict:
    return {"cmd": "kick_all"}


def kick_player(player_id: int) -> dict:
    return {"cmd": "kick_player", "player_id": int(player_id)}


def request_state() -> dict:
    return {"cmd": "request_state"}


def leave() -> dict:
    return {"cmd": "leave"}


def net_drop() -> dict:
    return {"cmd": "net_drop"}


def net_close() -> dict:
    return {"cmd": "net_close"}


def end_turn() -> dict:
    return {"cmd": "end_turn"}


def respond(decision: str, card_uid: int = -1) -> dict:
    step: dict = {"cmd": "respond", "decision": decision}
    if card_uid >= 0:
        step["card_uid"] = card_uid
    return step


def play_card(card_uid: int, **params) -> dict:
    step: dict = {"cmd": "play_card", "card_uid": card_uid}
    if params:
        step["params"] = params
    return step


def raw_dup_end_turn() -> dict:
    return {"cmd": "raw_dup_end_turn"}


def auto_play(mode: str = "end_turn") -> dict:
    return {"cmd": "auto_play", "mode": mode}


def wait_my_turn(timeout: float = 15.0) -> dict:
    return {"cmd": "wait_my_turn", "timeout": timeout}


def sleep(seconds: float) -> dict:
    return {"cmd": "sleep", "seconds": seconds}


def end_gate(scenario: "Scenario", label: str = PLAN_END_LABEL, gate: str = "finish") -> list[dict]:
    return [mark(label), wait_gate(scenario, gate, timeout=45.0)]


class Scenario:
    def __init__(self, name: str, /, **server_kwargs):
        self.name = name
        self.dir = Path(tempfile.mkdtemp(prefix=f"ss_e2e_{name}_", dir=str(TEMP_BASE)))
        self.plans_dir = self.dir / "plans"
        self.markers_dir = self.dir / "markers"
        self.gates_dir = self.dir / "gates"
        for d in (self.plans_dir, self.markers_dir, self.gates_dir):
            d.mkdir(parents=True, exist_ok=True)
        try:
            self.server = ServerProc(**server_kwargs)
        except Exception:
            if not KEEP_ARTIFACTS:
                shutil.rmtree(self.dir, ignore_errors=True)
            raise
        self.bots: dict[str, BotProc] = {}
        self.finish_gate = "finish"
        self._finish_written = False
        self._collected: dict[str, dict] = {}

    def __enter__(self) -> "Scenario":
        return self

    def __exit__(self, exc_type, exc, _tb) -> bool:
        ok = exc_type is None
        for bot in self.bots.values():
            try:
                if bot.alive() or bot.summary is None:
                    bot.stop()
            except Exception:
                pass
        try:
            self.server.stop()
        except Exception:
            pass
        if ok and not KEEP_ARTIFACTS:
            shutil.rmtree(self.dir, ignore_errors=True)
        elif not ok:
            print(f"[harness] artifacts kept at: {self.dir}")
        return False

    # -- bots ---------------------------------------------------------------
    def bot(
        self,
        key: str,
        steps: list[dict],
        *,
        player_name: str | None = None,
        password: str | None = None,
        admin_password: str | None = None,
        auto_connect: bool = True,
    ) -> BotProc:
        name = player_name or key
        full_steps: list[dict] = []
        if auto_connect:
            full_steps.append(connect(name, password=password, admin_password=admin_password))
        full_steps.extend(steps)
        plan = {
            "host": "127.0.0.1",
            "port": self.server.port,
            "name": name,
            "marker_dir": str(self.markers_dir),
            "steps": full_steps,
        }
        bot = BotProc(self, key, plan)
        self.bots[key] = bot
        return bot

    def marker_path(self, bot_or_name, label: str) -> Path:
        if isinstance(bot_or_name, BotProc):
            raw_name = str(bot_or_name.plan.get("name", bot_or_name.key))
        else:
            raw_name = str(bot_or_name)
        safe = raw_name.replace(" ", "_").replace("/", "_")
        return self.markers_dir / f"{safe}__{label}.marker"

    def wait_marker(self, bot_or_name, label: str, timeout: float = 20.0) -> None:
        path = self.marker_path(bot_or_name, label)
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if path.exists():
                return
            if isinstance(bot_or_name, BotProc) and not bot_or_name.alive() and bot_or_name.summary is not None:
                raise AssertionError(
                    f"bot {bot_or_name.key} exited before mark '{label}': "
                    f"{bot_or_name.summary.get('failed_steps')}"
                )
            time.sleep(0.03)
        diag = ""
        if isinstance(bot_or_name, BotProc):
            diag = f" lines={bot_or_name.snapshot()[-8:]}"
        raise AssertionError(f"marker '{label}' for {bot_or_name} not seen in {timeout}s{diag}")

    def gate(self, name: str) -> None:
        (self.gates_dir / f"{name}.gate").write_text("1", encoding="utf-8")

    def release(self) -> None:
        if not self._finish_written:
            self._finish_written = True
            self.gate(self.finish_gate)

    def collect(self, timeout: float = 35.0, clean: bool = True) -> dict[str, dict]:
        self.release()
        remaining = timeout
        for key, bot in self.bots.items():
            if key in self._collected:
                continue
            started = time.monotonic()
            summary = bot.wait_done(timeout=max(remaining, 5.0))
            remaining = max(0.5, remaining - (time.monotonic() - started))
            self._collected[key] = summary
            if clean:
                self.assert_bot_clean(key, summary)
        return dict(self._collected)

    def assert_bot_clean(self, key: str, summary: dict) -> None:
        bot = self.bots[key]
        expect(
            bot.returncode == 0,
            f"bot {key} exited with {bot.returncode}; failed_steps={summary.get('failed_steps')} "
            f"protocol_issues={summary.get('protocol_issues')} privacy={summary.get('privacy_violations')}",
        )
        expect(summary.get("exit_code") == 0, f"bot {key} summary exit_code={summary.get('exit_code')}")
        expect(not summary.get("failed_steps"), f"bot {key} failed_steps={summary.get('failed_steps')}")
        expect(not summary.get("protocol_issues"), f"bot {key} protocol_issues={summary.get('protocol_issues')}")
        expect(not summary.get("privacy_violations"), f"bot {key} privacy_violations={summary.get('privacy_violations')}")

    # -- assertions / diagnostics ------------------------------------------
    def assert_server_log_clean(
        self, *, password: str | None = None, admin_password: str | None = None
    ) -> None:
        errs = self.server.unexpected_errors()
        expect(not errs, f"unexpected server errors: {errs}")
        leaks = self.server.secret_leaks(
            password if password is not None else self.server.password,
            admin_password if admin_password is not None else self.server.admin_password,
        )
        expect(not leaks, f"server log leaks: {leaks}")

    def finish(
        self,
        timeout: float = 35.0,
        *,
        password: str | None = None,
        admin_password: str | None = None,
    ) -> dict[str, dict]:
        summaries = self.collect(timeout=timeout)
        self.assert_server_log_clean(password=password, admin_password=admin_password)
        return summaries


# ---------------------------------------------------------------------------
# Summary inspection helpers
# ---------------------------------------------------------------------------

def expect(cond, msg: str) -> None:
    if not cond:
        raise AssertionError(msg)


def eq(actual, expected, msg: str) -> None:
    if actual != expected:
        raise AssertionError(f"{msg}: expected {expected!r}, got {actual!r}")


def envelopes(summary: dict, msg_type: str | None = None) -> list[dict]:
    return [
        e for e in summary.get("envelopes", [])
        if msg_type is None or e.get("type") == msg_type
    ]


def env_payloads(summary: dict, msg_type: str) -> list[dict]:
    return [e.get("payload", {}) for e in envelopes(summary, msg_type)]


def env_revs(summary: dict, msg_type: str) -> list[int]:
    return [int(e.get("rev", 0)) for e in envelopes(summary, msg_type)]


def evs(summary: dict, ev: str) -> list[dict]:
    return [e for e in summary.get("event_names", []) if e.get("ev") == ev]


def ev(summary: dict, name: str) -> list[dict]:
    return evs(summary, name)


def matching(events: list[dict], **where) -> list[dict]:
    out = []
    for e in events:
        ok = True
        for k, v in where.items():
            if e.get(k) != v:
                ok = False
                break
        if ok:
            out.append(e)
    return out


def mark_data(summary, label: str) -> dict:
    """Reads a mark from a bot summary or, while the bot is still running, its marker file."""
    if isinstance(summary, BotProc):
        bot = summary
        if isinstance(bot.summary, dict):
            m = bot.summary.get("marks", {}).get(label)
            if isinstance(m, dict):
                return m
        marker_dir = str(bot.plan.get("marker_dir", ""))
        raw_name = str(bot.plan.get("name", bot.key))
        safe = raw_name.replace(" ", "_").replace("/", "_")
        path = Path(marker_dir) / f"{safe}__{label}.marker"
        deadline = time.monotonic() + 5.0
        while time.monotonic() < deadline:
            if path.exists():
                try:
                    data = json.loads(path.read_text(encoding="utf-8"))
                    if isinstance(data, dict):
                        return data
                except (OSError, ValueError):
                    pass
            time.sleep(0.02)
        raise AssertionError(f"mark '{label}' not found for bot {bot.key} (file {path})")
    if isinstance(summary, dict):
        m = summary.get("marks", {}).get(label)
        if isinstance(m, dict):
            return m
        raise AssertionError(f"mark '{label}' not found in bot {summary.get('bot')}")
    raise AssertionError(f"mark_data: unsupported source {summary!r}")


def codes(summary: dict, key: str = "rejects") -> list[str]:
    return [str(r.get("code", "")) for r in summary.get(key, [])]


def reject_codes(summary: dict) -> list[str]:
    return codes(summary, "rejects")


def error_codes(summary: dict) -> list[str]:
    return codes(summary, "errors")


def notices(summary: dict) -> list[dict]:
    return [n for n in summary.get("notices", []) if isinstance(n, dict)]


def joined_payloads(summary: dict) -> list[dict]:
    return env_payloads(summary, "JOIN_ACCEPTED")


def rejected_payloads(summary: dict) -> list[dict]:
    return env_payloads(summary, "JOIN_REJECTED")


def game_state_updated(summary: dict) -> list[dict]:
    return envelopes(summary, "GAME_STATE_UPDATED")


def assert_seq_contiguous(summary: dict) -> None:
    seqs = [int(e.get("seq", 0)) for e in summary.get("envelopes", [])]
    expect(bool(seqs), f"bot {summary.get('bot')} has no envelopes")
    prev = 0
    for seq in seqs:
        # A reconnect is a new peer/connection: the server sequence restarts at 1.
        if seq == 1 and prev != 0:
            prev = 1
            continue
        expected = prev + 1
        expect(seq == expected, f"bot {summary.get('bot')} sequence gap: expected {expected}, got {seq} in {seqs[:25]}")
        prev = seq
