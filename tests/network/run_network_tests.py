"""Network E2E tests for Samurai Sword Online (stdlib only).

Each test starts a real headless Godot server (`--server`) on a free UDP port
and one or more real headless client processes (`tests/network/bot_client.tscn`).
The bots drive the real `ClientController`; adversarial cases use raw RPC
envelopes on the `Net` autoload.

Run:
    python tests/network/run_network_tests.py
    python tests/network/run_network_tests.py --only=resume
    python tests/network/run_network_tests.py --list
"""

from __future__ import annotations

import json
import sys
import time
import traceback
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import e2e_harness as H  # noqa: E402

PASSWORD = "s3cret-Pa55"
ADMIN_PASSWORD = "Adm1n-9xQ2-Pa55"
GAME_REASONS = ("victory_of_honor", "victory_of_swordmaster")
SEED_PARRY = 1  # 3p: shogun=player 2 (Bob), weapon uid 30 -> target player 3 (Carol) needs parry


# ---------------------------------------------------------------------------
# 1. JOIN validation: names
# ---------------------------------------------------------------------------


def test_join_name_validation():
    with H.Scenario("names", join_rate_max=50) as sc:
        bad = [("short", "A"), ("long", "A" * 21), ("blank", "   "), ("ctrl", "Al\u0001ice")]
        for key, nm in bad:
            sc.bot(
                key,
                [H.wait_event("join_failed", where={"code": "NAME_INVALID"}, timeout=10), H.mark("rejected")],
                player_name=nm,
            )
        alice = sc.bot(
            "alice",
            [H.wait_event("lobby", where={"count": 1}, timeout=10), H.mark("joined"), H.wait_gate(sc, "finish")],
            player_name="Alice",
        )
        sc.wait_marker(alice, "joined", timeout=15)
        alice2 = sc.bot(
            "alice2",
            [H.wait_event("join_failed", where={"code": "NAME_TAKEN"}, timeout=10), H.mark("rejected")],
            player_name="Alice",
        )
        sc.wait_marker(alice2, "rejected", timeout=15)
        s = sc.finish(timeout=30)
        for key, _ in bad:
            H.eq(H.env_payloads(s[key], "JOIN_REJECTED")[-1].get("code"), "NAME_INVALID", f"{key} reject code")
        H.eq(H.env_payloads(s["alice2"], "JOIN_REJECTED")[-1].get("code"), "NAME_TAKEN", "duplicate name reject code")
        H.eq(int(s["alice"]["join_accepted"][0].get("player_id", 0)), 1, "alice player_id")


# ---------------------------------------------------------------------------
# 2. JOIN validation: invite password
# ---------------------------------------------------------------------------


def test_join_password():
    with H.Scenario("passwords", password=PASSWORD, join_rate_max=50) as sc:
        wrong = sc.bot(
            "wrong",
            [H.wait_event("join_failed", where={"code": "PASSWORD_INCORRECT"}, timeout=10), H.mark("rejected")],
            password="wrong-" + PASSWORD,
        )
        empty = sc.bot(
            "empty",
            [H.wait_event("join_failed", where={"code": "PASSWORD_REQUIRED"}, timeout=10), H.mark("rejected")],
            password="",
        )
        good = sc.bot(
            "good",
            [H.wait_event("lobby", where={"count": 1}, timeout=10), H.mark("joined"), H.wait_gate(sc, "finish")],
            password=PASSWORD,
        )
        sc.wait_marker(good, "joined", timeout=15)
        sc.wait_marker(wrong, "rejected", timeout=15)
        sc.wait_marker(empty, "rejected", timeout=15)
        s = sc.finish(timeout=30, password=PASSWORD)
        H.eq(H.env_payloads(s["wrong"], "JOIN_REJECTED")[-1].get("code"), "PASSWORD_INCORRECT", "wrong password code")
        H.eq(H.env_payloads(s["empty"], "JOIN_REJECTED")[-1].get("code"), "PASSWORD_REQUIRED", "empty password code")
        H.eq(int(s["good"]["join_accepted"][0].get("player_id", 0)), 1, "good join accepted")
        # The password must never reach client summaries/logs.
        for key, summary in s.items():
            H.expect(PASSWORD not in json.dumps(summary, ensure_ascii=False), f"password leaked to bot summary {key}")


# ---------------------------------------------------------------------------
# 3. Lobby rules: owner / readiness / min players / in-game rejections
# ---------------------------------------------------------------------------


def test_lobby_rules():
    with H.Scenario("lobby_rules", join_rate_max=50, seed=11) as sc:
        alice_steps = [
            H.wait_event("lobby", where={"count": 1}, timeout=10),
            H.mark("joined"),
            H.wait_gate(sc, "g1"),
            H.start_game(),
            H.wait_event("action_rejected", where={"code": "CANNOT_START"}, timeout=10),
            H.mark("few_players"),
            H.wait_gate(sc, "g2"),
            H.set_ready(True),
            H.wait_event("lobby", where={"can_start": True, "count": 3}, timeout=20),
            H.start_game(),
            H.wait_event("game_started", timeout=10),
            H.mark("started"),
            H.wait_gate(sc, "g3"),
            H.set_ready(True),
            H.wait_event("action_rejected", where={"code": "NOT_IN_LOBBY"}, timeout=10),
            H.start_game(),
            H.wait_event("action_rejected", where={"code": "GAME_ALREADY_RUNNING"}, timeout=10),
            H.mark("in_game_rejects"),
            H.wait_gate(sc, "finish"),
        ]
        alice = sc.bot("alice", alice_steps, player_name="Alice")
        sc.wait_marker(alice, "joined", timeout=15)

        bob_steps = [
            H.wait_event("lobby", where={"count": 2}, timeout=10),
            H.mark("joined"),
            H.wait_gate(sc, "g1"),
            H.start_game(),
            H.wait_event("action_rejected", where={"code": "NOT_OWNER"}, timeout=10),
            H.mark("not_owner"),
            H.wait_gate(sc, "g_ready"),
            H.set_ready(True),
            H.mark("ready"),
            H.wait_gate(sc, "after_start"),
            H.wait_event("game_started", timeout=10),
            H.mark("in_game"),
            H.wait_gate(sc, "finish"),
        ]
        bob = sc.bot("bob", bob_steps, player_name="Bob")
        sc.wait_marker(bob, "joined", timeout=15)

        carol_steps = [
            H.wait_event("lobby", where={"count": 3}, timeout=10),
            H.mark("joined"),
            H.set_ready(True),
            H.mark("ready"),
            H.wait_event("game_started", timeout=15),
            H.mark("in_game"),
            H.wait_gate(sc, "finish"),
        ]
        sc.gate("g1")
        sc.wait_marker(alice, "few_players", timeout=15)
        sc.wait_marker(bob, "not_owner", timeout=15)
        sc.gate("g_ready")
        sc.wait_marker(bob, "ready", timeout=10)
        sc.gate("g2")
        carol = sc.bot("carol", carol_steps, player_name="Carol")
        sc.wait_marker(carol, "joined", timeout=15)
        sc.wait_marker(alice, "started", timeout=20)
        sc.gate("after_start")
        sc.wait_marker(bob, "in_game", timeout=10)
        sc.wait_marker(carol, "in_game", timeout=10)
        sc.gate("g3")
        sc.wait_marker(alice, "in_game_rejects", timeout=15)
        s = sc.finish(timeout=30)
        H.eq(H.codes(s["alice"]), ["CANNOT_START", "NOT_IN_LOBBY", "GAME_ALREADY_RUNNING"], "alice reject codes")
        H.eq(H.codes(s["bob"]), ["NOT_OWNER"], "bob reject codes")
        H.eq(H.codes(s["carol"]), [], "carol reject codes")


# ---------------------------------------------------------------------------
# 4. Full room (7 players) -> SERVER_FULL, in-game -> GAME_IN_PROGRESS
# ---------------------------------------------------------------------------


def test_room_full_and_game_in_progress():
    keys = ["alice", "bob", "carol", "dave", "erin", "frank", "grace"]
    names = ["Alice", "Bob", "Carol", "Dave", "Erin", "Frank", "Grace"]
    with H.Scenario("full7", join_rate_max=50, seed=7) as sc:
        owner_steps = [
            H.wait_event("lobby", where={"count": 1}, timeout=10),
            H.mark("joined"),
            H.set_ready(True),
            H.wait_event("lobby", where={"can_start": True, "count": 7}, timeout=30),
            H.mark("ready_all"),
            H.wait_gate(sc, "start"),
            H.start_game(),
            H.wait_event("game_started", timeout=15),
            H.mark("in_game"),
        ]
        bots = {}
        a = sc.bot("alice", owner_steps, player_name="Alice")
        bots["alice"] = a
        sc.wait_marker(a, "joined", timeout=15)
        expected_count = 2
        for key, nm in zip(keys[1:], names[1:]):
            steps = [
                H.wait_event("lobby", where={"count": expected_count}, timeout=15),
                H.mark("joined"),
                H.set_ready(True),
                H.wait_gate(sc, "start"),
                H.wait_event("game_started", timeout=15),
                H.mark("in_game"),
            ]
            bots[key] = sc.bot(key, steps, player_name=nm)
            sc.wait_marker(bots[key], "joined", timeout=15)
            expected_count += 1

        sc.wait_marker(a, "ready_all", timeout=25)
        # 8th player while lobby has 7: SERVER_FULL.
        eighth = sc.bot(
            "eighth",
            [H.wait_event("join_failed", where={"code": "SERVER_FULL"}, timeout=10), H.mark("rejected")],
            player_name="Eighth",
        )
        sc.wait_marker(eighth, "rejected", timeout=15)

        sc.gate("start")
        for key in keys:
            sc.wait_marker(bots[key], "in_game", timeout=20)

        # 9th player while the match is running: GAME_IN_PROGRESS.
        ninth = sc.bot(
            "ninth",
            [H.wait_event("join_failed", where={"code": "GAME_IN_PROGRESS"}, timeout=10), H.mark("rejected")],
            player_name="Ninth",
        )
        sc.wait_marker(ninth, "rejected", timeout=15)

        s = sc.finish(timeout=40)
        H.eq(H.env_payloads(s["eighth"], "JOIN_REJECTED")[-1].get("code"), "SERVER_FULL", "8th reject code")
        H.eq(H.env_payloads(s["ninth"], "JOIN_REJECTED")[-1].get("code"), "GAME_IN_PROGRESS", "9th reject code")
        for key in keys:
            H.assert_seq_contiguous(s[key])
            H.expect(not s[key]["privacy_violations"], f"{key} privacy violations: {s[key]['privacy_violations']}")
        mark_in_game = H.mark_data(s["alice"], "in_game")
        H.eq(len(mark_in_game["view"].get("players", [])), 7, "7 players in game view")


# ---------------------------------------------------------------------------
# 5. Per-IP JOIN rate limit
# ---------------------------------------------------------------------------


def test_join_rate_limit():
    with H.Scenario("rate_limit", join_rate_max=2, join_rate_window=60.0) as sc:
        a = sc.bot(
            "a",
            [H.wait_event("lobby", where={"count": 1}, timeout=10), H.mark("joined"), H.wait_gate(sc, "finish")],
            player_name="Anna",
        )
        sc.wait_marker(a, "joined", timeout=15)
        b = sc.bot(
            "b",
            [H.wait_event("lobby", where={"count": 2}, timeout=10), H.mark("joined"), H.wait_gate(sc, "finish")],
            player_name="Boris",
        )
        sc.wait_marker(b, "joined", timeout=15)
        c = sc.bot(
            "c",
            [H.wait_event("join_failed", where={"code": "RATE_LIMITED"}, timeout=10), H.mark("rejected")],
            player_name="Cesar",
        )
        sc.wait_marker(c, "rejected", timeout=15)
        s = sc.finish(timeout=25)
        H.eq(H.env_payloads(s["c"], "JOIN_REJECTED")[-1].get("code"), "RATE_LIMITED", "third join from same IP")
        H.eq(len(H.mark_data(s["b"], "joined")["lobby"].get("players", [])), 2, "two players in lobby")
        H.eq(len(H.mark_data(s["a"], "joined")["lobby"].get("players", [])), 1, "one player when first joined")


# ---------------------------------------------------------------------------
# 6. JOIN timeout + violations without session (TOO_MANY_VIOLATIONS)
# ---------------------------------------------------------------------------


def test_join_timeout_and_unjoined_violations():
    with H.Scenario("join_timeout", join_timeout=1.0, join_rate_max=50) as sc:
        sc.bot(
            "lurker",
            [
                H.raw_connect(),
                H.wait_event("net_connected", timeout=10),
                H.wait_event("net_server_disconnected", timeout=8),
                H.mark("timed_out"),
            ],
            auto_connect=False,
            player_name="Lurker",
        )
        sc.bot(
            "violator",
            [
                H.raw_connect(),
                H.wait_event("net_connected", timeout=10),
                H.raw_send("END_TURN", {"action": {"type": "end_turn"}}),
                H.raw_send("END_TURN", {"action": {"type": "end_turn"}}),
                H.raw_send("END_TURN", {"action": {"type": "end_turn"}}),
                H.wait_event("envelope", where={"type": "ERROR", "payload.code": "TOO_MANY_VIOLATIONS"}, timeout=8),
                H.wait_event("net_server_disconnected", timeout=8),
                H.mark("kicked"),
            ],
            auto_connect=False,
            player_name="Violator",
        )
        s = sc.finish(timeout=25)
        codes = [e["code"] for e in s["violator"]["errors"]]
        H.eq(codes, ["NOT_IN_SESSION", "NOT_IN_SESSION", "NOT_IN_SESSION", "TOO_MANY_VIOLATIONS"], "unjoined errors")
        H.expect(sc.server.has_log("не вошёл за отведённое время"), "server did not log JOIN timeout kick")
        H.expect(sc.server.has_log("Слишком много нарушений"), "server did not log TOO_MANY_VIOLATIONS kick")


# ---------------------------------------------------------------------------
# 7. Malformed / oversized / mismatched envelopes -> violations -> kick
# ---------------------------------------------------------------------------


def test_malformed_and_oversized_envelopes():
    with H.Scenario("malformed", join_rate_max=50) as sc:
        sc.bot(
            "abuser",
            [
                H.raw_connect(),
                H.wait_event("net_connected", timeout=10),
                H.raw_send("END_TURN", {"blob": "x" * 40000}),
                H.wait_event("envelope", where={"type": "ERROR", "payload.code": "BAD_REQUEST"}, timeout=10),
                H.raw_send("PLAY_CARD", {"action": {"type": "play_card"}}, protocol_version=99),
                H.wait_event("envelope", where={"type": "ERROR", "payload.code": "PROTOCOL_MISMATCH"}, timeout=10),
                H.raw_send("NOT_A_TYPE", {}),
                H.wait_event("envelope", where={"type": "ERROR", "payload.code": "UNKNOWN_MESSAGE"}, timeout=10),
                H.wait_event("envelope", where={"type": "ERROR", "payload.code": "TOO_MANY_VIOLATIONS"}, timeout=10),
                H.wait_event("net_server_disconnected", timeout=8),
                H.mark("kicked"),
            ],
            auto_connect=False,
            player_name="Abuser",
        )
        s = sc.finish(timeout=30)
        codes = [e["code"] for e in s["abuser"]["errors"]]
        H.eq(
            codes,
            ["BAD_REQUEST", "PROTOCOL_MISMATCH", "UNKNOWN_MESSAGE", "TOO_MANY_VIOLATIONS"],
            "malformed envelope error codes",
        )
        H.expect(sc.server.has_log("Слишком большое сообщение"), "server did not log oversized envelope")
        H.expect(sc.server.has_log("Слишком много нарушений"), "server did not log violation kick")


# ---------------------------------------------------------------------------
# 8. In-game protocol: DUPLICATE_REQUEST, STALE_REVISION, REQUEST_GAME_STATE,
#    PENDING_RESPONSE, NOT_PENDING_ACTOR, NOT_APPLICABLE, NOT_YOUR_TURN,
#    REMATCH not applicable, wrong session_id
# ---------------------------------------------------------------------------


def test_game_protocol_rejections():
    # seed=1: shogun is player 2 (Bob, Musashi); weapon uid 30 (difficulty 3) can hit player 3
    # (Carol, Benkei, resilience 5): 4 damage, Carol has parry options -> pending parry for Carol.
    with H.Scenario("game_protocol", join_rate_max=50, seed=SEED_PARRY) as sc:
        alice_steps = [
            H.wait_event("lobby", where={"count": 1}, timeout=10),
            H.mark("joined"),
            H.set_ready(True),
            H.wait_event("lobby", where={"can_start": True, "count": 3}, timeout=20),
            H.start_game(),
            H.wait_event("game_started", timeout=15),
            H.mark("started"),
            H.wait_gate(sc, "alice_pending"),
            H.end_turn(),
            H.wait_event("action_rejected", where={"code": "PENDING_RESPONSE"}, timeout=10),
            H.mark("pending_rejected"),
            H.wait_gate(sc, "alice_respond"),
            H.respond("decline"),
            H.wait_event("action_rejected", where={"code": "NOT_PENDING_ACTOR"}, timeout=10),
            H.mark("not_actor"),
            H.wait_gate(sc, "alice_after"),
            H.respond("decline"),
            H.wait_event("action_rejected", where={"code": "NOT_APPLICABLE"}, timeout=10),
            H.mark("not_applicable"),
            H.end_turn(),
            H.wait_event("action_rejected", where={"code": "NOT_YOUR_TURN"}, timeout=10),
            H.mark("not_your_turn"),
            H.wait_gate(sc, "alice_stale"),
            H.raw_send("END_TURN", {"action": {"type": "end_turn"}}, expected_revision=0),
            H.wait_event("action_rejected", where={"code": "STALE_REVISION"}, timeout=10),
            H.wait_event("envelope", where={"type": "GAME_STATE"}, timeout=10),
            H.mark("stale"),
            H.request_state(),
            H.wait_event("envelope", where={"type": "GAME_STATE"}, occurrence=3, timeout=10),
            H.mark("state_requested"),
        ]
        owner = sc.bot("alice", alice_steps, player_name="Alice")
        sc.wait_marker(owner, "joined", timeout=15)

        bob_steps = [
            H.wait_event("lobby", where={"count": 2}, timeout=10),
            H.mark("joined"),
            H.set_ready(True),
            H.wait_event("game_started", timeout=15),
            H.mark("started"),
            H.wait_gate(sc, "bob_attack"),
            H.play_card(30, target_id=3),
            H.wait_state(timeout=5, pending_type="parry", pending_actor=3),
            H.mark("pending"),
            H.wait_gate(sc, "bob_rematch_check"),
            H.rematch(),
            H.wait_event("action_rejected", where={"code": "NOT_APPLICABLE"}, timeout=10),
            H.mark("rematch_rejected"),
            H.wait_gate(sc, "bob_dup"),
            H.raw_dup_end_turn(),
            H.wait_event("action_rejected", where={"code": "DUPLICATE_REQUEST"}, timeout=10),
            H.mark("dup"),
        ]
        bob = sc.bot("bob", bob_steps, player_name="Bob")
        sc.wait_marker(bob, "joined", timeout=15)

        carol_steps = [
            H.wait_event("lobby", where={"count": 3}, timeout=10),
            H.mark("joined"),
            H.set_ready(True),
            H.wait_event("game_started", timeout=15),
            H.mark("started"),
            H.wait_gate(sc, "carol_decline"),
            H.respond("decline"),
            H.wait_state(timeout=5, pending_type=""),
            H.mark("declined"),
            H.wait_gate(sc, "carol_bad_session"),
            H.raw_send("END_TURN", {"action": {"type": "end_turn"}}, session_id="bogus-session"),
            H.wait_event("disconnected", where={"reason": "not_in_session"}, timeout=10),
            H.mark("bad_session"),
        ]
        carol = sc.bot("carol", carol_steps, player_name="Carol")
        sc.wait_marker(carol, "joined", timeout=15)

        for key in ("alice", "bob", "carol"):
            sc.wait_marker(sc.bots[key], "started", timeout=15)
        # Verify who acts: seed=1 -> player 2 (Bob) is shogun and starts.
        started = H.mark_data(bob, "started")
        H.eq(int(started["view"].get("active_player_id", 0)), 2, "seed 1 active player is Bob")
        H.eq(str(started["view"].get("phase", "")), "play", "seed 1 starts in play phase")

        sc.gate("bob_attack")
        sc.wait_marker(bob, "pending", timeout=15)

        sc.gate("alice_pending")
        sc.wait_marker(owner, "pending_rejected", timeout=10)
        sc.gate("alice_respond")
        sc.wait_marker(owner, "not_actor", timeout=10)
        sc.gate("bob_rematch_check")
        sc.wait_marker(bob, "rematch_rejected", timeout=10)
        sc.gate("carol_decline")
        sc.wait_marker(carol, "declined", timeout=10)
        sc.gate("alice_after")
        sc.wait_marker(owner, "not_your_turn", timeout=10)
        sc.gate("bob_dup")
        sc.wait_marker(bob, "dup", timeout=10)
        sc.gate("alice_stale")
        sc.wait_marker(owner, "state_requested", timeout=15)
        sc.gate("carol_bad_session")
        sc.wait_marker(carol, "bad_session", timeout=10)

        s = sc.finish(timeout=30)
        H.eq(
            H.codes(s["alice"]),
            ["PENDING_RESPONSE", "NOT_PENDING_ACTOR", "NOT_APPLICABLE", "NOT_YOUR_TURN", "STALE_REVISION"],
            "alice reject codes",
        )
        H.eq(H.codes(s["bob"]), ["NOT_APPLICABLE", "DUPLICATE_REQUEST"], "bob reject codes")
        H.eq(H.codes(s["carol"]), [], "carol reject codes")
        # After decline, Alice's attack: Carol lost 4 of 5 resilience, 0 honor lost.
        declined = H.mark_data(carol, "declined")
        view = declined["view"]
        carol_entry = [p for p in view["players"] if int(p["player_id"]) == 3][0]
        H.eq(int(carol_entry.get("resilience", -1)), 1, "Carol lost 4 resilience from Nodachi hit")
        H.eq(str(view.get("status", "")), "in_progress", "game still in progress")
        # Bob's duplicated END_TURN advanced the turn exactly once: turn number = 2.
        dup_view = H.mark_data(bob, "dup")["view"]
        H.eq(int(dup_view.get("turn_number", 0)), 2, "duplicated END_TURN applied once")
        H.eq(H.mark_data(bob, "dup")["revision"], 4, "revision progression (start, attack, decline, end_turn)")


# ---------------------------------------------------------------------------
# 9. LEAVE_SESSION during a match -> GAME_ABORTED + back to lobby
# ---------------------------------------------------------------------------


def test_leave_in_game_aborts():
    with H.Scenario("leave_game", join_rate_max=50, seed=11) as sc:
        alice = sc.bot(
            "alice",
            [
                H.wait_event("lobby", where={"count": 1}, timeout=10),
                H.mark("joined"),
                H.set_ready(True),
                H.wait_event("lobby", where={"can_start": True, "count": 3}, timeout=25),
                H.mark("all_ready"),
                H.wait_gate(sc, "start"),
                H.start_game(),
                H.wait_event("game_started", timeout=15),
                H.mark("in_game"),
                H.wait_gate(sc, "leave"),
                H.leave(),
                H.wait_event("disconnected", where={"reason": "left"}, timeout=10),
                H.mark("left"),
            ],
            player_name="Alice",
        )
        sc.wait_marker(alice, "joined", timeout=15)
        bob = sc.bot(
            "bob",
            [
                H.wait_event("lobby", where={"count": 2}, timeout=10),
                H.mark("joined"),
                H.set_ready(True),
                H.wait_gate(sc, "start"),
                H.wait_event("game_started", timeout=15),
                H.mark("in_game"),
                H.wait_event("game_aborted", where={"reason": "player_left"}, timeout=15),
                H.mark("aborted"),
                H.wait_event("lobby", where={"state": "lobby", "count": 2}, timeout=10),
                H.mark("back_to_lobby"),
            ],
            player_name="Bob",
        )
        sc.wait_marker(bob, "joined", timeout=15)
        carol = sc.bot(
            "carol",
            [
                H.wait_event("lobby", where={"count": 3}, timeout=10),
                H.mark("joined"),
                H.set_ready(True),
                H.wait_gate(sc, "start"),
                H.wait_event("game_started", timeout=15),
                H.mark("in_game"),
                H.wait_event("game_aborted", where={"reason": "player_left"}, timeout=15),
                H.mark("aborted"),
                H.wait_event("lobby", where={"state": "lobby", "count": 2}, timeout=10),
                H.mark("back_to_lobby"),
            ],
            player_name="Carol",
        )
        sc.wait_marker(carol, "joined", timeout=15)
        sc.wait_marker(alice, "all_ready", timeout=25)
        sc.gate("start")
        for key in ("alice", "bob", "carol"):
            sc.wait_marker(sc.bots[key], "in_game", timeout=15)
        sc.gate("leave")
        sc.wait_marker(alice, "left", timeout=10)
        sc.wait_marker(bob, "aborted", timeout=15)
        sc.wait_marker(carol, "aborted", timeout=15)
        sc.wait_marker(bob, "back_to_lobby", timeout=10)
        sc.wait_marker(carol, "back_to_lobby", timeout=10)
        s = sc.finish(timeout=30)
        H.eq(H.codes(s["alice"]), [], "alice reject codes")
        H.eq(H.codes(s["bob"]), [], "bob reject codes")
        H.eq(H.codes(s["carol"]), [], "carol reject codes")
        payload = H.env_payloads(s["bob"], "GAME_ABORTED")[-1]
        H.eq(payload.get("reason"), "player_left", "GAME_ABORTED reason")
        H.expect(bool(str(payload.get("message", "")).strip()), "GAME_ABORTED message is empty")
        lobby = H.mark_data(bob, "back_to_lobby")["lobby"]
        H.eq(int(lobby.get("owner_id", 0)), 2, "bob becomes owner after alice left")
        H.eq([int(p["player_id"]) for p in lobby.get("players", [])], [2, 3], "remaining players after leave")
        H.eq(str(lobby.get("state", "")), "lobby", "lobby state after abort")
        H.assert_seq_contiguous(s["bob"])
        H.assert_seq_contiguous(s["carol"])


# ---------------------------------------------------------------------------
# 10. Full match with 3 bots + REMATCH (owner only) -> SESSION_RESET
# ---------------------------------------------------------------------------


def test_full_match_and_rematch():
    with H.Scenario("rematch", join_rate_max=50) as sc:
        alice = sc.bot(
            "alice",
            [
                H.wait_event("lobby", where={"count": 1}, timeout=10),
                H.mark("joined"),
                H.set_ready(True),
                H.wait_event("lobby", where={"can_start": True, "count": 3}, timeout=25),
                H.mark("all_ready"),
                H.wait_gate(sc, "start"),
                H.start_game(),
                H.wait_event("game_started", timeout=15),
                H.mark("started"),
                H.auto_play("aggressive"),
                H.wait_event("game_finished", timeout=120),
                H.mark("finished"),
                H.wait_gate(sc, "owner_rematch"),
                H.rematch(),
                H.wait_event("session_reset", timeout=20),
                H.wait_event("lobby", where={"state": "lobby", "count": 3}, timeout=15),
                H.mark("reset"),
            ],
            player_name="Alice",
        )
        sc.wait_marker(alice, "joined", timeout=15)
        bob = sc.bot(
            "bob",
            [
                H.wait_event("lobby", where={"count": 2}, timeout=10),
                H.mark("joined"),
                H.set_ready(True),
                H.wait_gate(sc, "start"),
                H.wait_event("game_started", timeout=15),
                H.mark("started"),
                H.auto_play("aggressive"),
                H.wait_event("game_finished", timeout=120),
                H.mark("finished"),
                H.wait_gate(sc, "bob_rematch"),
                H.rematch(),
                H.wait_event("action_rejected", where={"code": "NOT_OWNER"}, timeout=10),
                H.mark("not_owner"),
                H.wait_gate(sc, "owner_rematch_go"),
                H.wait_event("session_reset", timeout=20),
                H.wait_event("lobby", where={"state": "lobby", "count": 3}, timeout=15),
                H.mark("reset"),
            ],
            player_name="Bob",
        )
        sc.wait_marker(bob, "joined", timeout=15)
        carol = sc.bot(
            "carol",
            [
                H.wait_event("lobby", where={"count": 3}, timeout=10),
                H.mark("joined"),
                H.set_ready(True),
                H.wait_gate(sc, "start"),
                H.wait_event("game_started", timeout=15),
                H.mark("started"),
                H.auto_play("aggressive"),
                H.wait_event("game_finished", timeout=120),
                H.mark("finished"),
                H.wait_gate(sc, "owner_rematch_go"),
                H.wait_event("session_reset", timeout=20),
                H.wait_event("lobby", where={"state": "lobby", "count": 3}, timeout=15),
                H.mark("reset"),
            ],
            player_name="Carol",
        )
        sc.wait_marker(carol, "joined", timeout=15)
        sc.wait_marker(alice, "all_ready", timeout=25)
        sc.gate("start")
        for key in ("alice", "bob", "carol"):
            sc.wait_marker(sc.bots[key], "finished", timeout=150)
        sc.gate("bob_rematch")
        sc.wait_marker(bob, "not_owner", timeout=10)
        sc.gate("owner_rematch_go")
        sc.gate("owner_rematch")
        for key in ("alice", "bob", "carol"):
            sc.wait_marker(sc.bots[key], "reset", timeout=20)
        s = sc.finish(timeout=30)
        for key in ("alice", "bob", "carol"):
            H.assert_seq_contiguous(s[key])
            H.expect(not s[key]["privacy_violations"], f"{key} privacy violations: {s[key]['privacy_violations']}")
            fin = H.ev(s[key], "game_finished")
            H.expect(bool(fin), f"{key} has no game_finished event")
            H.expect(fin[-1].get("reason") in GAME_REASONS, f"{key} unexpected game finish reason: {fin[-1]}")
            m = H.mark_data(s[key], "finished")
            H.eq(str(m["view"].get("status", "")), "finished", f"{key} view status at finish")
            H.expect(bool(m["result"].get("players")), f"{key} result.players missing")
            H.eq(len(m["result"].get("teams", [])), 3, f"{key} result.teams count")
            H.expect("reason" in m["result"] and "winner_team" in m["result"], f"{key} result keys missing")
            H.expect(isinstance(m["result"].get("deadly_strike"), dict), f"{key} deadly_strike missing")
            # After finish every player entry has a revealed role and team.
            for p in m["view"].get("players", []):
                H.expect(str(p.get("role", "")) not in ("", "hidden"), f"{key} unrevealed role after finish")
                H.expect(bool(p.get("role_revealed", False)), f"{key} role_revealed false after finish")
        # Auto-play may probe an out-of-range weapon target; ignore that retry noise.
        bob_codes = [c for c in H.codes(s["bob"]) if c != "TARGET_TOO_FAR"]
        H.eq(bob_codes, ["NOT_OWNER"], "bob rematch reject code")
        reset_lobby = H.mark_data(alice, "reset")["lobby"]
        H.eq(int(reset_lobby.get("owner_id", 0)), 1, "owner after reset")
        H.eq(bool(reset_lobby.get("can_start", True)), False, "can_start false after reset (ready reset)")
        H.eq(H.mark_data(alice, "reset")["session_state"], "lobby", "session state after rematch")
        H.eq([int(p["ready"]) for p in reset_lobby.get("players", [])], [0, 0, 0], "all ready flags reset")
        H.expect(sc.server.has_log("Реванш: комната возвращена в лобби"), "server did not log rematch")


# ---------------------------------------------------------------------------
# 11. Disconnect in game + resume by token (seat, view, revision preserved)
# ---------------------------------------------------------------------------


def test_disconnect_and_resume():
    with H.Scenario("resume", join_rate_max=50, seed=11, grace=8.0) as sc:
        alice = sc.bot(
            "alice",
            [
                H.wait_event("lobby", where={"count": 1}, timeout=10),
                H.mark("joined"),
                H.set_ready(True),
                H.wait_event("lobby", where={"can_start": True, "count": 3}, timeout=25),
                H.mark("all_ready"),
                H.wait_gate(sc, "start"),
                H.start_game(),
                H.wait_event("game_started", timeout=15),
                H.mark("started"),
                H.wait_gate(sc, "drop"),
                H.net_drop(),
                H.wait_event("disconnected", timeout=15),
                H.mark("dropped"),
                H.wait_gate(sc, "reconnect"),
                H.connect("Alice"),
                H.wait_event("cc_state", where={"state": "joined"}, occurrence=2, timeout=15),
                H.wait_event("game_started", occurrence=2, timeout=15),
                H.wait_state(timeout=5, session_state="in_game", in_game=True, has_view=True),
                H.mark("resumed"),
            ],
            player_name="Alice",
        )
        sc.wait_marker(alice, "joined", timeout=15)
        bob = sc.bot(
            "bob",
            [
                H.wait_event("lobby", where={"count": 2}, timeout=10),
                H.mark("joined"),
                H.set_ready(True),
                H.wait_gate(sc, "start"),
                H.wait_event("game_started", timeout=15),
                H.mark("started"),
                H.wait_event("game_updated", where={"offline": [1]}, timeout=15),
                H.mark("saw_offline"),
                H.wait_event("game_updated", where={"offline": []}, timeout=20),
                H.mark("saw_online"),
            ],
            player_name="Bob",
        )
        sc.wait_marker(bob, "joined", timeout=15)
        carol = sc.bot(
            "carol",
            [
                H.wait_event("lobby", where={"count": 3}, timeout=10),
                H.mark("joined"),
                H.set_ready(True),
                H.wait_gate(sc, "start"),
                H.wait_event("game_started", timeout=15),
                H.mark("started"),
                H.wait_event("game_updated", where={"offline": [1]}, timeout=15),
                H.mark("saw_offline"),
                H.wait_event("game_updated", where={"offline": []}, timeout=20),
                H.mark("saw_online"),
            ],
            player_name="Carol",
        )
        sc.wait_marker(carol, "joined", timeout=15)
        sc.wait_marker(alice, "all_ready", timeout=25)
        sc.gate("start")
        for key in ("alice", "bob", "carol"):
            sc.wait_marker(sc.bots[key], "started", timeout=15)
        sc.gate("drop")
        sc.wait_marker(alice, "dropped", timeout=15)
        sc.wait_marker(bob, "saw_offline", timeout=15)
        sc.wait_marker(carol, "saw_offline", timeout=15)
        offline_view = H.mark_data(bob, "saw_offline")["view"]
        alice_entry = [p for p in offline_view["players"] if int(p["player_id"]) == 1][0]
        H.eq(bool(alice_entry.get("connected", True)), False, "Bob sees Alice offline")
        sc.gate("reconnect")
        sc.wait_marker(alice, "resumed", timeout=20)
        sc.wait_marker(bob, "saw_online", timeout=20)
        sc.wait_marker(carol, "saw_online", timeout=20)
        s = sc.finish(timeout=30)
        dropped = H.mark_data(alice, "dropped")
        resumed = H.mark_data(alice, "resumed")
        H.eq(dropped["has_resume_token"], True, "resume token kept after drop")
        H.eq(dropped["disconnected_count"], 1, "client saw server loss once")
        H.eq(resumed["session_state"], "in_game", "session_state after resume")
        H.eq(resumed["has_resume_token"], True, "resume token after resume")
        H.eq(resumed["player_id"], 1, "player_id preserved after resume")
        H.eq(H.mark_data(alice, "started")["session_id"], resumed["session_id"], "session_id preserved")
        H.eq(str(resumed["view"].get("status", "")), "in_progress", "view status after resume")
        H.eq(len(resumed["view"].get("players", [])), 3, "players after resume")
        H.eq(int(H.mark_data(bob, "saw_online")["revision"]), int(resumed["revision"]), "revisions aligned after resume")
        for key in ("alice", "bob", "carol"):
            H.assert_seq_contiguous(s[key])
        H.expect(sc.server.has_log("Игрок восстановил место в партии: Alice"), "server did not log resume")
        H.expect(sc.server.has_log("Игрок отключился в партии: Alice"), "server did not log in-game disconnect")


# ---------------------------------------------------------------------------
# 12. Disconnect in game + grace expiry -> reconnect_timeout abort
# ---------------------------------------------------------------------------


def test_resume_timeout():
    with H.Scenario("resume_timeout", join_rate_max=50, seed=11, grace=1.5) as sc:
        alice = sc.bot(
            "alice",
            [
                H.wait_event("lobby", where={"count": 1}, timeout=10),
                H.mark("joined"),
                H.set_ready(True),
                H.wait_event("lobby", where={"can_start": True, "count": 3}, timeout=25),
                H.mark("all_ready"),
                H.wait_gate(sc, "start"),
                H.start_game(),
                H.wait_event("game_started", timeout=15),
                H.mark("started"),
                H.wait_gate(sc, "drop"),
                H.net_drop(),
                H.sleep(0.3),
                H.mark("dropped"),
                H.sleep(3.0),
            ],
            player_name="Alice",
        )
        sc.wait_marker(alice, "joined", timeout=15)
        bob = sc.bot(
            "bob",
            [
                H.wait_event("lobby", where={"count": 2}, timeout=10),
                H.mark("joined"),
                H.set_ready(True),
                H.wait_gate(sc, "start"),
                H.wait_event("game_started", timeout=15),
                H.mark("started"),
                H.wait_event("game_aborted", where={"reason": "reconnect_timeout"}, timeout=15),
                H.mark("aborted"),
                H.wait_event("lobby", where={"state": "lobby", "count": 2}, timeout=10),
                H.mark("back_to_lobby"),
            ],
            player_name="Bob",
        )
        sc.wait_marker(bob, "joined", timeout=15)
        carol = sc.bot(
            "carol",
            [
                H.wait_event("lobby", where={"count": 3}, timeout=10),
                H.mark("joined"),
                H.set_ready(True),
                H.wait_gate(sc, "start"),
                H.wait_event("game_started", timeout=15),
                H.mark("started"),
                H.wait_event("game_aborted", where={"reason": "reconnect_timeout"}, timeout=15),
                H.mark("aborted"),
                H.wait_event("lobby", where={"state": "lobby", "count": 2}, timeout=10),
                H.mark("back_to_lobby"),
            ],
            player_name="Carol",
        )
        sc.wait_marker(carol, "joined", timeout=15)
        sc.wait_marker(alice, "all_ready", timeout=25)
        sc.gate("start")
        for key in ("alice", "bob", "carol"):
            sc.wait_marker(sc.bots[key], "started", timeout=15)
        sc.gate("drop")
        sc.wait_marker(alice, "dropped", timeout=10)
        sc.wait_marker(bob, "aborted", timeout=15)
        sc.wait_marker(carol, "aborted", timeout=15)
        sc.wait_marker(bob, "back_to_lobby", timeout=10)
        sc.wait_marker(carol, "back_to_lobby", timeout=10)
        s = sc.finish(timeout=40)
        payload = H.env_payloads(s["bob"], "GAME_ABORTED")[-1]
        H.eq(payload.get("reason"), "reconnect_timeout", "GAME_ABORTED reason")
        H.expect(bool(str(payload.get("message", "")).strip()), "GAME_ABORTED message is empty")
        lobby = H.mark_data(bob, "back_to_lobby")["lobby"]
        H.eq(int(lobby.get("owner_id", 0)), 2, "bob becomes owner after timeout")
        H.eq([int(p["player_id"]) for p in lobby.get("players", [])], [2, 3], "players after timeout removal")
        H.eq(H.codes(s["bob"]), [], "bob reject codes")
        H.eq(H.codes(s["carol"]), [], "carol reject codes")
        H.expect(sc.server.has_log("Игрок не вернулся в партию: Alice"), "server did not log reconnect timeout")


# ---------------------------------------------------------------------------
# 13. Server process loss -> clients get `disconnected` (server_lost)
# ---------------------------------------------------------------------------


def test_server_loss():
    with H.Scenario("server_loss", join_rate_max=50) as sc:
        alice = sc.bot(
            "alice",
            [
                H.wait_event("lobby", where={"count": 1}, timeout=10),
                H.mark("joined"),
                H.wait_gate(sc, "wait_loss"),
                H.wait_event("disconnected", where={"reason": "server_lost"}, timeout=30),
                H.mark("lost"),
            ],
            player_name="Alice",
        )
        sc.wait_marker(alice, "joined", timeout=15)
        bob = sc.bot(
            "bob",
            [
                H.wait_event("lobby", where={"count": 2}, timeout=10),
                H.mark("joined"),
                H.wait_gate(sc, "wait_loss"),
                H.wait_event("disconnected", where={"reason": "server_lost"}, timeout=30),
                H.mark("lost"),
            ],
            player_name="Bob",
        )
        sc.wait_marker(bob, "joined", timeout=15)
        sc.server.stop()
        sc.gate("wait_loss")
        sc.wait_marker(alice, "lost", timeout=35)
        sc.wait_marker(bob, "lost", timeout=35)
        s = sc.collect(timeout=10)
        for key in ("alice", "bob"):
            H.expect(not s[key]["failed_steps"], f"{key} failed_steps={s[key]['failed_steps']}")
            H.eq(s[key]["exit_code"], 0, f"{key} exit_code")


# ---------------------------------------------------------------------------
# 14. Full match with 3 bots (plain flow, privacy scan, result)
# ---------------------------------------------------------------------------


def test_full_match_3p():
    with H.Scenario("full_match", join_rate_max=50, seed=5) as sc:
        alice = sc.bot(
            "alice",
            [
                H.wait_event("lobby", where={"count": 1}, timeout=10),
                H.mark("joined"),
                H.set_ready(True),
                H.wait_event("lobby", where={"can_start": True, "count": 3}, timeout=25),
                H.mark("all_ready"),
                H.wait_gate(sc, "start"),
                H.start_game(),
                H.wait_event("game_started", timeout=15),
                H.mark("started"),
                H.auto_play("aggressive"),
                H.wait_event("game_finished", timeout=120),
                H.mark("finished"),
            ],
            player_name="Alice",
        )
        sc.wait_marker(alice, "joined", timeout=15)
        bots = {"alice": alice}
        for key, nm, count in (("bob", "Bob", 2), ("carol", "Carol", 3)):
            bots[key] = sc.bot(
                key,
                [
                    H.wait_event("lobby", where={"count": count}, timeout=10),
                    H.mark("joined"),
                    H.set_ready(True),
                    H.wait_gate(sc, "start"),
                    H.wait_event("game_started", timeout=15),
                    H.mark("started"),
                    H.auto_play("aggressive"),
                    H.wait_event("game_finished", timeout=120),
                    H.mark("finished"),
                ],
                player_name=nm,
            )
            sc.wait_marker(bots[key], "joined", timeout=15)
        sc.wait_marker(alice, "all_ready", timeout=25)
        sc.gate("start")
        for key in ("alice", "bob", "carol"):
            sc.wait_marker(bots[key], "finished", timeout=150)
        s = sc.finish(timeout=40)
        for key in ("alice", "bob", "carol"):
            H.assert_seq_contiguous(s[key])
            H.expect(not s[key]["privacy_violations"], f"{key} privacy: {s[key]['privacy_violations']}")
            fin = H.ev(s[key], "game_finished")
            H.expect(len(fin) == 1, f"{key} game_finished events: {len(fin)}")
            H.expect(fin[0].get("reason") in GAME_REASONS, f"{key} reason: {fin[0].get('reason')}")
            m = H.mark_data(s[key], "finished")
            H.eq(str(m["view"].get("status", "")), "finished", f"{key} status")
            H.expect(str(m["result"].get("winner_team", "")) != "", f"{key} winner_team empty")
            H.expect(len(m["result"].get("winner_player_ids", [])) >= 1, f"{key} no winners")
            for p in m["view"].get("players", []):
                H.expect(str(p.get("role", "")) not in ("", "hidden"), f"{key} hidden role after finish")
                H.expect(bool(p.get("role_revealed", False)), f"{key} role not revealed after finish")
        # Revision in the last mark agrees between all clients (replicated log).
        revs = [H.mark_data(s[k], "finished")["revision"] for k in ("alice", "bob", "carol")]
        H.eq(len(set(revs)), 1, f"clients disagree on final revision: {revs}")


# ---------------------------------------------------------------------------
# 15. Owner KICK_ALL: non-owner reject, kick all, cleanup, rejoin, in-game reject
# ---------------------------------------------------------------------------


def test_kick_all_lobby():
    with H.Scenario("kick_all", join_rate_max=50, seed=11) as sc:
        alice_steps = [
            H.wait_event("lobby", where={"count": 1}, timeout=10),
            H.mark("joined"),
            H.wait_event("lobby", where={"count": 3}, timeout=20),
            H.mark("full"),
            H.wait_gate(sc, "kick_all"),
            H.kick_all(),
            H.wait_state(timeout=10, session_state="lobby", lobby_count=1, lobby_owner_id=1),
            H.mark("alone"),
            H.kick_all(),
            H.sleep(0.4),
            H.mark("alone_noop"),
            H.wait_state(timeout=15, lobby_count=2, lobby_player_ids=[1, 4]),
            H.mark("bob_back"),
            H.wait_state(timeout=15, lobby_count=3, lobby_player_ids=[1, 4, 5]),
            H.mark("carol_back"),
            H.set_ready(True),
            H.wait_state(timeout=15, lobby_can_start=True, lobby_ready_count=3, lobby_count=3),
            H.mark("ready_all"),
            H.wait_gate(sc, "start"),
            H.start_game(),
            H.wait_event("game_started", timeout=15),
            H.mark("started"),
            H.wait_gate(sc, "in_game_kick"),
            H.kick_all(),
            H.wait_event("action_rejected", where={"code": "NOT_IN_LOBBY"}, timeout=10),
            H.mark("in_game_rejected"),
        ]
        alice = sc.bot("alice", alice_steps, player_name="Alice")
        sc.wait_marker(alice, "joined", timeout=15)

        bob_steps = [
            H.wait_event("lobby", where={"count": 2}, timeout=10),
            H.mark("joined"),
            H.wait_gate(sc, "bob_not_owner"),
            H.kick_all(),
            H.wait_event("action_rejected", where={"code": "NOT_OWNER"}, timeout=10),
            H.mark("not_owner"),
            H.wait_gate(sc, "kick_all"),
            H.wait_event("disconnected", where={"reason": "kicked"}, timeout=15),
            H.mark("kicked"),
            H.wait_gate(sc, "bob_rejoin"),
            H.connect("Bob"),
            H.wait_state(timeout=15, session_state="lobby", lobby_count=2, player_id=4, has_resume_token=True),
            H.mark("rejoined"),
            H.set_ready(True),
            H.wait_gate(sc, "start"),
            H.wait_event("game_started", timeout=15),
            H.mark("started"),
        ]
        bob = sc.bot("bob", bob_steps, player_name="Bob")
        sc.wait_marker(bob, "joined", timeout=15)
        sc.gate("bob_not_owner")
        sc.wait_marker(bob, "not_owner", timeout=10)

        carol_steps = [
            H.wait_event("lobby", where={"count": 3}, timeout=10),
            H.mark("joined"),
            H.wait_gate(sc, "kick_all"),
            H.wait_event("disconnected", where={"reason": "kicked"}, timeout=15),
            H.mark("kicked"),
            H.wait_gate(sc, "carol_rejoin"),
            H.connect("Carol"),
            H.wait_state(timeout=15, session_state="lobby", lobby_count=3, player_id=5, has_resume_token=True),
            H.mark("rejoined"),
            H.set_ready(True),
            H.wait_gate(sc, "start"),
            H.wait_event("game_started", timeout=15),
            H.mark("started"),
        ]
        carol = sc.bot("carol", carol_steps, player_name="Carol")
        sc.wait_marker(carol, "joined", timeout=15)
        sc.wait_marker(alice, "full", timeout=20)

        sc.gate("kick_all")
        sc.wait_marker(alice, "alone", timeout=15)
        sc.wait_marker(bob, "kicked", timeout=15)
        sc.wait_marker(carol, "kicked", timeout=15)
        # Let the owner's no-op KICK_ALL finish before anyone rejoins.
        sc.wait_marker(alice, "alone_noop", timeout=15)

        sc.gate("bob_rejoin")
        sc.wait_marker(bob, "rejoined", timeout=15)
        sc.wait_marker(alice, "bob_back", timeout=15)
        sc.gate("carol_rejoin")
        sc.wait_marker(carol, "rejoined", timeout=15)
        sc.wait_marker(alice, "carol_back", timeout=15)

        sc.wait_marker(alice, "ready_all", timeout=20)
        sc.gate("start")
        for key in ("alice", "bob", "carol"):
            sc.wait_marker(sc.bots[key], "started", timeout=20)
        sc.gate("in_game_kick")
        sc.wait_marker(alice, "in_game_rejected", timeout=10)
        s = sc.finish(timeout=40)

        H.eq(H.codes(s["alice"]), ["NOT_IN_LOBBY"], "alice reject codes")
        H.eq(H.codes(s["bob"]), ["NOT_OWNER"], "bob reject codes")
        H.eq(H.codes(s["carol"]), [], "carol reject codes")

        # Each kicked client gets its own PLAYER_LEFT reason="kicked" and cleans up.
        bob_left = H.env_payloads(s["bob"], "PLAYER_LEFT")
        H.eq(len(bob_left), 1, "bob PLAYER_LEFT count")
        H.eq(int(bob_left[0].get("player_id", 0)), 2, "bob PLAYER_LEFT player_id")
        H.eq(str(bob_left[0].get("reason", "")), "kicked", "bob PLAYER_LEFT reason")
        carol_left = H.env_payloads(s["carol"], "PLAYER_LEFT")
        H.eq(len(carol_left), 1, "carol PLAYER_LEFT count")
        H.eq(int(carol_left[0].get("player_id", 0)), 3, "carol PLAYER_LEFT player_id")
        H.eq(str(carol_left[0].get("reason", "")), "kicked", "carol PLAYER_LEFT reason")
        for key in ("bob", "carol"):
            kicked = H.mark_data(s[key], "kicked")
            H.eq(kicked["session_state"], "none", f"{key} session_state after kick")
            H.eq(kicked["player_id"], 0, f"{key} player_id after kick")
            H.eq(kicked["session_id"], "", f"{key} session_id after kick")
            H.eq(kicked["has_resume_token"], False, f"{key} resume token cleared after kick")
            H.eq(kicked["lobby"], {}, f"{key} lobby cleared after kick")
            H.eq(kicked["view"], {}, f"{key} view cleared after kick")
            H.eq(kicked["disconnected_count"], 1, f"{key} disconnected count after kick")
            H.eq(kicked["last_envelope"].get("type"), "PLAYER_LEFT", f"{key} last envelope before kick")
            cc_disc = [e for e in H.ev(s[key], "cc_state") if e.get("state") == "disconnected"]
            H.expect(len(cc_disc) >= 1, f"{key} no disconnected cc_state")
            H.eq(cc_disc[-1].get("message"), "Вас исключили из лобби.", f"{key} kick message")

        # Owner sees both kicked players and remains alone.
        alice_left = H.env_payloads(s["alice"], "PLAYER_LEFT")
        H.eq(
            [(int(p.get("player_id", 0)), str(p.get("reason", ""))) for p in alice_left],
            [(2, "kicked"), (3, "kicked")],
            "owner PLAYER_LEFT events",
        )
        alone = H.mark_data(s["alice"], "alone")
        H.eq(alone["session_state"], "lobby", "owner session_state alone")
        H.eq(alone["lobby"].get("owner_id"), 1, "owner id after kick all")
        H.eq([int(p["player_id"]) for p in alone["lobby"].get("players", [])], [1], "owner remains alone")
        # No-op when alone still resends LOBBY_UPDATED.
        alone_noop = H.mark_data(s["alice"], "alone_noop")
        H.eq(alone_noop["envelopes_count"], alone["envelopes_count"] + 1, "no-op kick_all resends one LOBBY_UPDATED")
        H.eq(alone_noop["last_envelope"].get("type"), "LOBBY_UPDATED", "no-op kick_all last envelope")
        H.eq(len(alone_noop["lobby"].get("players", [])), 1, "owner still alone after no-op")

        # Kicked players rejoin as fresh players with compacted seats.
        bob_back = H.mark_data(s["bob"], "rejoined")
        H.eq(bob_back["player_id"], 4, "bob fresh player_id after kick")
        H.eq(bob_back["session_state"], "lobby", "bob session_state after rejoin")
        H.eq(bob_back["has_resume_token"], True, "bob resumed token after fresh join")
        H.eq([int(p["player_id"]) for p in bob_back["lobby"].get("players", [])], [1, 4], "lobby players after bob rejoin")
        H.eq([int(p["seat"]) for p in bob_back["lobby"].get("players", [])], [0, 1], "seats compacted after kick all")
        alice_bob_back = H.mark_data(s["alice"], "bob_back")
        H.eq(alice_bob_back["lobby"].get("owner_id"), 1, "owner keeps ownership after bob rejoin")
        carol_back = H.mark_data(s["carol"], "rejoined")
        H.eq(carol_back["player_id"], 5, "carol fresh player_id after kick")
        H.eq([int(p["player_id"]) for p in carol_back["lobby"].get("players", [])], [1, 4, 5], "lobby players after carol rejoin")
        H.eq([int(p["seat"]) for p in carol_back["lobby"].get("players", [])], [0, 1, 2], "seats after carol rejoin")

        for key in ("alice", "bob", "carol"):
            H.assert_seq_contiguous(s[key])
            H.expect(not s[key]["privacy_violations"], f"{key} privacy violations: {s[key]['privacy_violations']}")
        H.expect(sc.server.has_log("Владелец исключил всех из лобби"), "server did not log kick_all")
        H.expect(sc.server.has_log("Игрок вошёл: Bob"), "server did not log Bob rejoin")


# ---------------------------------------------------------------------------
# 16. Admin login: admin password, owner priority, wrong/disabled password
# ---------------------------------------------------------------------------


def test_admin_login_and_owner():
    with H.Scenario(
        "admin_login",
        password=PASSWORD,
        admin_password=ADMIN_PASSWORD,
        join_rate_max=50,
        seed=11,
    ) as sc:
        bob_steps = [
            H.wait_event(
                "lobby",
                where={
                    "count": 1,
                    "owner_id": 1,
                    "lobby.you.is_admin": False,
                    "lobby.you.is_owner": True,
                },
                timeout=10,
            ),
            H.mark("joined"),
            H.wait_state(
                timeout=10,
                session_state="lobby",
                player_id=1,
                is_admin=False,
                lobby_is_admin=False,
                lobby_is_owner=True,
                lobby_owner_id=1,
                lobby_can_start=False,
            ),
            H.wait_event(
                "lobby",
                where={
                    "count": 2,
                    "owner_id": 2,
                    "lobby.you.is_admin": False,
                    "lobby.you.is_owner": False,
                    "can_start": False,
                },
                timeout=15,
            ),
            H.mark("admin_joined"),
            # Second time the lobby has just Bob: admin has left, ownership returns.
            H.wait_event(
                "lobby",
                where={
                    "count": 1,
                    "owner_id": 1,
                    "lobby.you.is_owner": True,
                    "lobby.you.is_admin": False,
                },
                occurrence=2,
                timeout=15,
            ),
            H.wait_state(
                timeout=10,
                session_state="lobby",
                lobby_count=1,
                lobby_owner_id=1,
                lobby_is_owner=True,
                lobby_is_admin=False,
                lobby_can_start=False,
            ),
            H.mark("owner_again"),
            H.wait_gate(sc, "finish"),
        ]
        bob = sc.bot("bob", bob_steps, player_name="Bob", password=PASSWORD)
        sc.wait_marker(bob, "joined", timeout=15)

        admin_steps = [
            H.wait_event(
                "lobby",
                where={
                    "count": 2,
                    "owner_id": 2,
                    "lobby.you.is_admin": True,
                    "lobby.you.is_owner": True,
                    "can_start": True,
                },
                timeout=10,
            ),
            H.mark("joined"),
            H.wait_state(
                timeout=10,
                session_state="lobby",
                player_id=2,
                is_admin=True,
                lobby_is_admin=True,
                lobby_is_owner=True,
                lobby_owner_id=2,
                lobby_count=2,
                lobby_self_ready=False,
                lobby_ready_count=0,
                lobby_can_start=True,
            ),
            H.mark("state_joined"),
            H.wait_gate(sc, "admin_leave"),
            H.leave(),
            H.mark("left"),
            H.wait_gate(sc, "finish"),
        ]
        admin = sc.bot(
            "admin",
            admin_steps,
            player_name="Admin",
            password="",
            admin_password=ADMIN_PASSWORD,
        )
        sc.wait_marker(admin, "joined", timeout=15)
        sc.wait_marker(admin, "state_joined", timeout=15)
        sc.wait_marker(bob, "admin_joined", timeout=15)

        # Wrong admin password is rejected even with a valid invite password.
        wrong = sc.bot(
            "wrong_admin",
            [
                H.wait_event(
                    "join_failed",
                    where={"code": "ADMIN_PASSWORD_INCORRECT"},
                    timeout=10,
                ),
                H.mark("rejected"),
            ],
            player_name="WrongAdmin",
            password=PASSWORD,
            admin_password="wrong-" + ADMIN_PASSWORD,
        )
        sc.wait_marker(wrong, "rejected", timeout=15)

        sc.gate("admin_leave")
        sc.wait_marker(bob, "owner_again", timeout=15)
        s = sc.finish(timeout=30, password=PASSWORD, admin_password=ADMIN_PASSWORD)

        H.eq(H.reject_codes(s["bob"]), [], "bob reject codes")
        H.eq(H.reject_codes(s["admin"]), [], "admin reject codes")
        H.eq(H.error_codes(s["admin"]), [], "admin error codes")

        # Bob joined first and was the owner; admin took ownership on join.
        bob_joined = H.mark_data(s["bob"], "joined")
        H.eq(bob_joined["player_id"], 1, "bob player_id")
        H.eq(bob_joined["is_admin"], False, "bob is_admin")
        H.eq(bob_joined["lobby"].get("owner_id"), 1, "bob owner_id when alone")
        H.eq(bob_joined["lobby"]["you"].get("is_admin"), False, "bob lobby you.is_admin")
        H.eq(bob_joined["lobby"].get("can_start"), False, "bob can_start alone")
        bob_after_admin = H.mark_data(s["bob"], "admin_joined")
        H.eq(bob_after_admin["lobby"].get("owner_id"), 2, "admin took ownership")
        H.eq(bob_after_admin["lobby"]["you"].get("is_owner"), False, "bob is no longer owner")
        H.eq(bob_after_admin["lobby"]["you"].get("is_admin"), False, "bob is not admin")
        H.eq(bob_after_admin["lobby"].get("can_start"), False, "bob cannot start")
        H.eq(
            [int(p["player_id"]) for p in bob_after_admin["lobby"]["players"]],
            [1, 2],
            "bob sees admin",
        )
        H.eq(
            [bool(p["is_owner"]) for p in bob_after_admin["lobby"]["players"]],
            [False, True],
            "bob sees admin as owner",
        )

        admin_joined = H.mark_data(s["admin"], "joined")
        H.eq(admin_joined["player_id"], 2, "admin player_id")
        H.eq(admin_joined["is_admin"], True, "admin is_admin")
        H.eq(admin_joined["lobby"].get("owner_id"), 2, "admin owner_id")
        H.eq(admin_joined["lobby"]["you"].get("is_admin"), True, "admin lobby you.is_admin")
        H.eq(admin_joined["lobby"]["you"].get("is_owner"), True, "admin lobby you.is_owner")
        H.eq(admin_joined["lobby"].get("can_start"), True, "admin can start with 2 players")
        H.eq(
            [bool(p["ready"]) for p in admin_joined["lobby"]["players"]],
            [False, False],
            "nobody is ready",
        )
        # Admin logged in with an empty invite password.
        H.eq(int(s["admin"]["join_accepted"][-1].get("player_id", 0)), 2, "admin join accepted")

        # Ownership returns to the remaining player after admin leaves.
        bob_owner = H.mark_data(s["bob"], "owner_again")
        H.eq(bob_owner["lobby"].get("owner_id"), 1, "bob owner again")
        H.eq(bob_owner["lobby"]["you"].get("is_owner"), True, "bob is owner again")
        H.eq(bob_owner["lobby"].get("can_start"), False, "bob still cannot start alone")
        admin_left = H.mark_data(s["admin"], "left")
        H.eq(admin_left["session_state"], "none", "admin session cleared after leave")
        H.eq(admin_left["is_admin"], False, "admin flag cleared after leave")

        # Wrong admin password: code + Russian message, no fallback to invite login.
        wrong_rej = H.env_payloads(s["wrong_admin"], "JOIN_REJECTED")[-1]
        H.eq(wrong_rej.get("code"), "ADMIN_PASSWORD_INCORRECT", "wrong admin code")
        H.eq(wrong_rej.get("message"), "Неверный пароль администратора.", "wrong admin message")
        H.expect(not s["wrong_admin"]["join_accepted"], "wrong admin must not join")

        # Secrets never reach client summaries or server logs.
        for key, summary in s.items():
            dumped = json.dumps(summary, ensure_ascii=False)
            H.expect(ADMIN_PASSWORD not in dumped, f"admin password leaked to bot summary {key}")
            H.expect(PASSWORD not in dumped, f"invite password leaked to bot summary {key}")
        H.expect(sc.server.has_log("admin=true"), "server did not log admin login")
        for key in ("bob", "admin"):
            H.assert_seq_contiguous(s[key])
            H.expect(
                not s[key]["privacy_violations"],
                f"{key} privacy violations: {s[key]['privacy_violations']}",
            )

    # Server without SS_ADMIN_PASSWORD: admin login is disabled, normal owner rules hold.
    with H.Scenario("admin_disabled", password=PASSWORD, join_rate_max=50) as sc:
        regular_steps = [
            H.wait_event("lobby", where={"count": 1, "owner_id": 1}, timeout=10),
            H.mark("joined"),
            H.wait_state(
                timeout=10,
                session_state="lobby",
                is_admin=False,
                lobby_is_admin=False,
                lobby_is_owner=True,
                lobby_can_start=False,
            ),
            H.start_game(),
            H.wait_event(
                "action_rejected",
                where={
                    "code": "CANNOT_START",
                    "message": "Недостаточно игроков: нужно минимум 3, сейчас 1.",
                },
                timeout=10,
            ),
            H.mark("cannot_start"),
            H.wait_gate(sc, "finish"),
        ]
        regular = sc.bot("regular", regular_steps, player_name="Bob", password=PASSWORD)
        sc.wait_marker(regular, "joined", timeout=15)
        no_admin = sc.bot(
            "no_admin",
            [
                H.wait_event("join_failed", where={"code": "ADMIN_DISABLED"}, timeout=10),
                H.mark("rejected"),
                H.wait_gate(sc, "finish"),
            ],
            player_name="NoAdmin",
            password="",
            admin_password=ADMIN_PASSWORD,
        )
        sc.wait_marker(no_admin, "rejected", timeout=15)
        s2 = sc.finish(timeout=30, password=PASSWORD, admin_password=ADMIN_PASSWORD)

        rej = H.env_payloads(s2["no_admin"], "JOIN_REJECTED")[-1]
        H.eq(rej.get("code"), "ADMIN_DISABLED", "admin disabled code")
        H.eq(rej.get("message"), "Вход администратора отключён на сервере.", "admin disabled message")
        H.eq(H.reject_codes(s2["regular"]), ["CANNOT_START"], "regular owner reject codes")
        reg_rej = H.ev(s2["regular"], "action_rejected")[-1]
        H.eq(
            reg_rej.get("message"),
            "Недостаточно игроков: нужно минимум 3, сейчас 1.",
            "regular start message",
        )
        H.eq(H.mark_data(s2["regular"], "joined")["is_admin"], False, "regular is not admin")
        for key, summary in s2.items():
            H.expect(
                ADMIN_PASSWORD not in json.dumps(summary, ensure_ascii=False),
                f"admin password leaked to bot summary {key}",
            )


# ---------------------------------------------------------------------------
# 17. Admin KICK_PLAYER (lobby/in-game) + test match start with 1-2 players
# ---------------------------------------------------------------------------


def test_admin_kick_and_test_start():
    with H.Scenario(
        "admin_kick",
        password=PASSWORD,
        admin_password=ADMIN_PASSWORD,
        join_rate_max=50,
        seed=11,
    ) as sc:
        admin_steps = [
            H.wait_event(
                "lobby",
                where={"count": 1, "owner_id": 1, "lobby.you.is_admin": True},
                timeout=10,
            ),
            H.mark("joined"),
            H.wait_event("lobby", where={"count": 3, "owner_id": 1}, timeout=20),
            H.mark("full"),
            H.wait_gate(sc, "admin_invalid"),
            H.kick_player(1),
            H.wait_event(
                "action_rejected",
                where={
                    "code": "INVALID_TARGET",
                    "message": "Нельзя исключить самого себя.",
                },
                timeout=10,
            ),
            H.mark("self_rejected"),
            H.kick_player(999),
            H.wait_event(
                "action_rejected",
                where={"code": "INVALID_TARGET", "message": "Игрок не найден."},
                timeout=10,
            ),
            H.mark("missing_rejected"),
            H.wait_gate(sc, "kick_carol"),
            H.kick_player(3),
            H.wait_state(
                timeout=10,
                session_state="lobby",
                lobby_count=2,
                lobby_player_ids=[1, 2],
                lobby_owner_id=1,
                lobby_is_owner=True,
                lobby_is_admin=True,
                lobby_can_start=True,
            ),
            H.mark("carol_kicked"),
            H.wait_gate(sc, "start_2p"),
            H.start_game(),
            H.wait_event("game_started", timeout=15),
            H.wait_state(
                timeout=10,
                session_state="in_game",
                in_game=True,
                has_view=True,
                player_count=2,
                view_status="in_progress",
            ),
            H.mark("game2_started"),
            H.wait_gate(sc, "bob_ingame_rejected"),
            H.mark("still_in_game"),
            H.wait_gate(sc, "kick_bob_ingame"),
            H.kick_player(2),
            H.wait_event("game_aborted", where={"reason": "player_kicked"}, timeout=10),
            H.wait_state(
                timeout=10,
                session_state="lobby",
                in_game=False,
                has_view=False,
                lobby_count=1,
                lobby_player_ids=[1],
                lobby_owner_id=1,
                lobby_is_owner=True,
                lobby_is_admin=True,
                lobby_can_start=True,
            ),
            H.mark("bob_kicked_in_game"),
            H.wait_gate(sc, "start_1p"),
            H.start_game(),
            H.wait_event("game_started", occurrence=2, timeout=15),
            H.wait_state(
                timeout=10,
                session_state="in_game",
                in_game=True,
                has_view=True,
                player_count=1,
                view_status="in_progress",
            ),
            H.mark("game1_started"),
            H.wait_gate(sc, "finish"),
        ]
        admin = sc.bot(
            "admin",
            admin_steps,
            player_name="Admin",
            password="",
            admin_password=ADMIN_PASSWORD,
        )
        sc.wait_marker(admin, "joined", timeout=15)

        bob_steps = [
            H.wait_event("lobby", where={"count": 2}, timeout=10),
            H.mark("joined"),
            H.wait_event("lobby", where={"count": 3}, timeout=20),
            H.mark("full"),
            H.wait_gate(sc, "bob_non_admin_kick"),
            H.kick_player(1),
            H.wait_event(
                "action_rejected",
                where={
                    "code": "NOT_ADMIN",
                    "message": "Это действие доступно только администратору.",
                },
                timeout=10,
            ),
            H.mark("non_admin_rejected"),
            # Carol (pid 3) is kicked in the lobby -> Bob sees 2 players again.
            H.wait_state(
                timeout=15,
                session_state="lobby",
                lobby_count=2,
                lobby_player_ids=[1, 2],
                lobby_owner_id=1,
                lobby_is_owner=False,
                lobby_is_admin=False,
            ),
            H.mark("after_carol_kick"),
            H.wait_gate(sc, "start_2p"),
            H.wait_event("game_started", timeout=15),
            H.wait_state(
                timeout=10,
                session_state="in_game",
                in_game=True,
                has_view=True,
                player_count=2,
                view_status="in_progress",
            ),
            H.mark("game2_started"),
            H.wait_gate(sc, "bob_ingame_kick"),
            H.kick_player(1),
            H.wait_event("action_rejected", where={"code": "NOT_ADMIN"}, occurrence=2, timeout=10),
            H.mark("bob_ingame_rejected"),
            H.wait_event("disconnected", where={"reason": "kicked"}, timeout=20),
            H.mark("bob_kicked"),
            H.wait_gate(sc, "finish"),
        ]
        bob = sc.bot("bob", bob_steps, player_name="Bob", password=PASSWORD)
        sc.wait_marker(bob, "joined", timeout=15)

        carol_steps = [
            H.wait_event("lobby", where={"count": 3}, timeout=20),
            H.mark("joined"),
            H.wait_event("disconnected", where={"reason": "kicked"}, timeout=20),
            H.mark("kicked"),
            H.wait_gate(sc, "finish"),
        ]
        carol = sc.bot("carol", carol_steps, player_name="Carol", password=PASSWORD)
        sc.wait_marker(carol, "joined", timeout=20)
        sc.wait_marker(admin, "full", timeout=20)
        sc.wait_marker(bob, "full", timeout=20)

        # 1) Non-admin KICK_PLAYER is rejected (NOT_ADMIN); nobody is removed.
        sc.gate("bob_non_admin_kick")
        sc.wait_marker(bob, "non_admin_rejected", timeout=15)

        # 2) Admin cannot kick self or a missing player (INVALID_TARGET).
        sc.gate("admin_invalid")
        sc.wait_marker(admin, "self_rejected", timeout=15)
        sc.wait_marker(admin, "missing_rejected", timeout=15)

        # 3) Admin kicks Carol in the lobby.
        sc.gate("kick_carol")
        sc.wait_marker(admin, "carol_kicked", timeout=15)
        sc.wait_marker(bob, "after_carol_kick", timeout=15)
        sc.wait_marker(carol, "kicked", timeout=15)

        # 4) Admin starts a 2-player test match: nobody is ready.
        sc.gate("start_2p")
        sc.wait_marker(admin, "game2_started", timeout=20)
        sc.wait_marker(bob, "game2_started", timeout=20)

        # 5) Non-admin KICK_PLAYER during the match is rejected; game continues.
        sc.gate("bob_ingame_kick")
        sc.wait_marker(bob, "bob_ingame_rejected", timeout=15)
        sc.gate("bob_ingame_rejected")
        sc.wait_marker(admin, "still_in_game", timeout=15)

        # 6) Admin kicks Bob during the match: match is aborted, room returns to lobby.
        sc.gate("kick_bob_ingame")
        sc.wait_marker(admin, "bob_kicked_in_game", timeout=15)
        sc.wait_marker(bob, "bob_kicked", timeout=15)

        # 7) Admin starts a 1-player test match from the lobby.
        sc.gate("start_1p")
        sc.wait_marker(admin, "game1_started", timeout=20)
        s = sc.finish(timeout=40, password=PASSWORD, admin_password=ADMIN_PASSWORD)

        # --- rejections ---
        H.eq(H.reject_codes(s["bob"]), ["NOT_ADMIN", "NOT_ADMIN"], "bob reject codes")
        H.eq(H.reject_codes(s["admin"]), ["INVALID_TARGET", "INVALID_TARGET"], "admin reject codes")
        H.eq(H.reject_codes(s["carol"]), [], "carol reject codes")
        admin_rejects = H.ev(s["admin"], "action_rejected")
        H.eq(
            [str(e.get("message", "")) for e in admin_rejects],
            ["Нельзя исключить самого себя.", "Игрок не найден."],
            "admin INVALID_TARGET messages",
        )
        bob_rejects = H.ev(s["bob"], "action_rejected")
        H.eq(
            [str(e.get("message", "")) for e in bob_rejects],
            [
                "Это действие доступно только администратору.",
                "Это действие доступно только администратору.",
            ],
            "bob NOT_ADMIN messages",
        )

        # --- Carol kicked in the lobby ---
        carol_left = H.env_payloads(s["carol"], "PLAYER_LEFT")
        H.eq(len(carol_left), 1, "carol PLAYER_LEFT count")
        H.eq(int(carol_left[0].get("player_id", 0)), 3, "carol PLAYER_LEFT player_id")
        H.eq(str(carol_left[0].get("reason", "")), "kicked", "carol PLAYER_LEFT reason")
        carol_kicked = H.mark_data(s["carol"], "kicked")
        H.eq(carol_kicked["session_state"], "none", "carol session_state after kick")
        H.eq(carol_kicked["player_id"], 0, "carol player_id after kick")
        H.eq(carol_kicked["session_id"], "", "carol session_id after kick")
        H.eq(carol_kicked["has_resume_token"], False, "carol resume token cleared")
        H.eq(carol_kicked["lobby"], {}, "carol lobby cleared")
        H.eq(carol_kicked["view"], {}, "carol view cleared")
        H.eq(carol_kicked["disconnected_count"], 1, "carol disconnected count")
        cc_disc_carol = [e for e in H.ev(s["carol"], "cc_state") if e.get("state") == "disconnected"]
        H.eq(
            cc_disc_carol[-1].get("message"),
            "Вас исключили из лобби.",
            "carol lobby kick message",
        )

        admin_carol = H.mark_data(s["admin"], "carol_kicked")
        H.eq(admin_carol["session_state"], "lobby", "admin session_state after lobby kick")
        H.eq(admin_carol["is_admin"], True, "admin is_admin")
        H.eq([int(p["player_id"]) for p in admin_carol["lobby"]["players"]], [1, 2], "lobby players after lobby kick")
        H.eq([int(p["seat"]) for p in admin_carol["lobby"]["players"]], [0, 1], "seats compacted after lobby kick")
        H.eq(admin_carol["lobby"].get("owner_id"), 1, "admin owner after lobby kick")
        H.eq(admin_carol["lobby"]["you"].get("is_admin"), True, "admin you.is_admin after lobby kick")
        H.eq(admin_carol["lobby"].get("can_start"), True, "admin can_start after lobby kick")
        H.eq(
            [bool(p["ready"]) for p in admin_carol["lobby"]["players"]],
            [False, False],
            "no ready flags before 2p test match",
        )
        bob_carol = H.mark_data(s["bob"], "after_carol_kick")
        H.eq([int(p["player_id"]) for p in bob_carol["lobby"]["players"]], [1, 2], "bob lobby players after kick")
        H.eq(bob_carol["lobby"].get("owner_id"), 1, "bob sees admin owner")
        H.eq(bob_carol["lobby"]["you"].get("is_owner"), False, "bob is not owner")
        H.eq(bob_carol["lobby"]["you"].get("is_admin"), False, "bob is not admin")
        H.eq(bob_carol["lobby"].get("can_start"), False, "bob cannot start")

        # --- 2-player test match: Shogun + Ninja, honors 5 / 3 ---
        admin_game2 = H.mark_data(s["admin"], "game2_started")
        bob_game2 = H.mark_data(s["bob"], "game2_started")
        for key, mark in (("admin", admin_game2), ("bob", bob_game2)):
            H.eq(mark["session_state"], "in_game", f"{key} session_state in 2p match")
            H.eq(mark["in_game"], True, f"{key} in_game in 2p match")
            H.eq(mark["view"].get("status"), "in_progress", f"{key} 2p status")
            H.eq(int(mark["view"].get("player_count", 0)), 2, f"{key} 2p player_count")
            H.eq(len(mark["view"].get("players", [])), 2, f"{key} 2p view players")
        admin_role = str(admin_game2["view"]["you"]["role"])
        bob_role = str(bob_game2["view"]["you"]["role"])
        H.eq(sorted([admin_role, bob_role]), ["ninja", "shogun"], "2p roles: shogun + ninja")
        teams = {"shogun": "shogun_samurai", "ninja": "ninja"}
        honors = {"shogun": 5, "ninja": 3}
        H.eq(str(admin_game2["view"]["you"]["team"]), teams[admin_role], "admin 2p team")
        H.eq(str(bob_game2["view"]["you"]["team"]), teams[bob_role], "bob 2p team")
        by_id = {int(p["player_id"]): p for p in admin_game2["view"]["players"]}
        H.eq(int(by_id[1]["honor"]), honors[admin_role], "admin 2p starting honor")
        H.eq(int(by_id[2]["honor"]), honors[bob_role], "bob 2p starting honor")

        # --- non-admin kick rejected mid-game; no abort ---
        admin_still = H.mark_data(s["admin"], "still_in_game")
        H.eq(admin_still["session_state"], "in_game", "admin still in game after non-admin kick")
        H.eq(admin_still["in_game"], True, "admin in_game after non-admin kick")
        H.eq(int(admin_still["view"].get("player_count", 0)), 2, "2p view intact")
        H.eq(len(H.env_payloads(s["bob"], "GAME_ABORTED")), 0, "bob never receives GAME_ABORTED")

        # --- Bob kicked during the match: abort + return to lobby ---
        admin_aborted = H.env_payloads(s["admin"], "GAME_ABORTED")
        H.eq(len(admin_aborted), 1, "admin GAME_ABORTED count")
        H.eq(admin_aborted[0].get("reason"), "player_kicked", "admin GAME_ABORTED reason")
        H.eq(
            admin_aborted[0].get("message"),
            "Игрок исключён администратором. Партия отменена.",
            "admin GAME_ABORTED message",
        )
        admin_abort_ev = H.ev(s["admin"], "game_aborted")
        H.eq(len(admin_abort_ev), 1, "admin game_aborted event count")
        H.eq(admin_abort_ev[0].get("reason"), "player_kicked", "admin game_aborted reason")
        H.eq(
            admin_abort_ev[0].get("message"),
            "Игрок исключён администратором. Партия отменена.",
            "admin game_aborted message",
        )
        admin_left = H.env_payloads(s["admin"], "PLAYER_LEFT")
        H.eq(
            [(int(p.get("player_id", 0)), str(p.get("reason", ""))) for p in admin_left],
            [(3, "kicked"), (2, "kicked")],
            "admin PLAYER_LEFT events",
        )
        admin_kick_mark = H.mark_data(s["admin"], "bob_kicked_in_game")
        H.eq(admin_kick_mark["session_state"], "lobby", "admin session_state after in-game kick")
        H.eq(admin_kick_mark["in_game"], False, "admin in_game after in-game kick")
        H.eq(admin_kick_mark["has_resume_token"], True, "admin keeps session after in-game kick")
        H.eq(admin_kick_mark["view"], {}, "admin view cleared after in-game kick")
        H.eq(len(admin_kick_mark["lobby"].get("players", [])), 1, "admin alone after in-game kick")
        H.eq(int(admin_kick_mark["lobby"]["players"][0]["player_id"]), 1, "admin remains")
        H.eq(int(admin_kick_mark["lobby"]["players"][0]["seat"]), 0, "admin seat compacted")
        H.eq(admin_kick_mark["lobby"].get("owner_id"), 1, "admin owner after in-game kick")
        H.eq(admin_kick_mark["lobby"]["you"].get("is_admin"), True, "admin flag kept")
        H.eq(admin_kick_mark["lobby"]["you"].get("ready"), False, "ready flags reset after abort")
        H.eq(admin_kick_mark["lobby"].get("can_start"), True, "admin can_start 1p test match")
        H.expect(
            any("Bob" in str(n.get("text", "")) for n in H.notices(s["admin"])),
            "admin did not get a notice about Bob being kicked",
        )

        bob_left = H.env_payloads(s["bob"], "PLAYER_LEFT")
        H.eq(
            [(int(p.get("player_id", 0)), str(p.get("reason", ""))) for p in bob_left],
            [(3, "kicked"), (2, "kicked")],
            "bob PLAYER_LEFT events (Carol then self)",
        )
        bob_kicked = H.mark_data(s["bob"], "bob_kicked")
        H.eq(bob_kicked["session_state"], "none", "bob session_state after in-game kick")
        H.eq(bob_kicked["player_id"], 0, "bob player_id after in-game kick")
        H.eq(bob_kicked["session_id"], "", "bob session_id after in-game kick")
        H.eq(bob_kicked["has_resume_token"], False, "bob resume token cleared after in-game kick")
        H.eq(bob_kicked["lobby"], {}, "bob lobby cleared after in-game kick")
        H.eq(bob_kicked["view"], {}, "bob view cleared after in-game kick")
        H.eq(bob_kicked["disconnected_count"], 1, "bob disconnected count")
        H.eq(bob_kicked["last_envelope"].get("type"), "PLAYER_LEFT", "bob last envelope")
        cc_disc_bob = [e for e in H.ev(s["bob"], "cc_state") if e.get("state") == "disconnected"]
        H.eq(cc_disc_bob[-1].get("message"), "Вас исключили из игры.", "bob in-game kick message")
        bob_disc = H.ev(s["bob"], "disconnected")
        H.eq(bob_disc[-1].get("reason"), "kicked", "bob disconnected reason")
        H.eq(bob_disc[-1].get("message"), "Вас исключили из игры.", "bob disconnected message")

        # --- 1-player test match: sole player is the Shogun with 6 Honor ---
        admin_game1 = H.mark_data(s["admin"], "game1_started")
        H.eq(admin_game1["session_state"], "in_game", "admin session_state in 1p match")
        H.eq(admin_game1["in_game"], True, "admin in_game in 1p match")
        H.eq(admin_game1["view"].get("status"), "in_progress", "1p status")
        H.eq(int(admin_game1["view"].get("player_count", 0)), 1, "1p player_count")
        H.eq(int(admin_game1["view"].get("active_player_id", 0)), 1, "1p active player")
        H.eq(str(admin_game1["view"]["you"]["role"]), "shogun", "1p sole role is shogun")
        H.eq(str(admin_game1["view"]["you"]["team"]), "shogun_samurai", "1p team")
        one_players = admin_game1["view"].get("players", [])
        H.eq(len(one_players), 1, "1p view has one player")
        H.eq(int(one_players[0]["player_id"]), 1, "1p player id")
        H.eq(str(one_players[0]["role"]), "shogun", "1p public role is shogun")
        H.eq(int(one_players[0]["honor"]), 6, "1p shogun starting honor")
        H.eq(int(admin_game1["view"]["you"].get("weapons_limit", 0)), 1, "1p weapons limit (no 3p Shogun bonus)")

        # --- server logs: admin actions recorded, secrets absent ---
        H.expect(sc.server.has_log("Администратор исключил игрока: admin_id=1, target_id=3"), "server did not log lobby kick")
        H.expect(sc.server.has_log("Администратор исключил игрока в партии: admin_id=1, target_id=2"), "server did not log in-game kick")
        H.expect(sc.server.has_log("партия отменена"), "server did not log match abort")
        for key, summary in s.items():
            H.expect(
                ADMIN_PASSWORD not in json.dumps(summary, ensure_ascii=False),
                f"admin password leaked to bot summary {key}",
            )
            H.expect(
                not summary["privacy_violations"],
                f"{key} privacy violations: {summary['privacy_violations']}",
            )
        for key in ("admin", "bob", "carol"):
            H.assert_seq_contiguous(s[key])


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------


TESTS = [
    ("join_name_validation", test_join_name_validation),
    ("join_password", test_join_password),
    ("lobby_rules", test_lobby_rules),
    ("room_full_and_game_in_progress", test_room_full_and_game_in_progress),
    ("join_rate_limit", test_join_rate_limit),
    ("join_timeout_and_unjoined_violations", test_join_timeout_and_unjoined_violations),
    ("malformed_and_oversized_envelopes", test_malformed_and_oversized_envelopes),
    ("game_protocol_rejections", test_game_protocol_rejections),
    ("leave_in_game_aborts", test_leave_in_game_aborts),
    ("full_match_and_rematch", test_full_match_and_rematch),
    ("disconnect_and_resume", test_disconnect_and_resume),
    ("resume_timeout", test_resume_timeout),
    ("server_loss", test_server_loss),
    ("full_match_3p", test_full_match_3p),
    ("kick_all_lobby", test_kick_all_lobby),
    ("admin_login_and_owner", test_admin_login_and_owner),
    ("admin_kick_and_test_start", test_admin_kick_and_test_start),
]


def main(argv: list[str]) -> int:
    only = None
    for arg in argv:
        if arg.startswith("--only="):
            only = arg[len("--only="):]
        elif arg == "--list":
            for name, _ in TESTS:
                print(name)
            return 0
    selected = [(n, f) for n, f in TESTS if not only or only in n]
    if not selected:
        print("no tests selected")
        return 2
    passed = 0
    failed = []
    t_all = time.monotonic()
    for name, fn in selected:
        t0 = time.monotonic()
        try:
            fn()
        except AssertionError as exc:
            failed.append(name)
            print(f"FAIL {name} ({time.monotonic() - t0:.1f}s): {ascii(str(exc))}")
        except Exception:  # pragma: no cover - diagnostic path
            failed.append(name)
            print(f"FAIL {name} ({time.monotonic() - t0:.1f}s): unexpected exception")
            traceback.print_exc()
        else:
            passed += 1
            print(f"PASS {name} ({time.monotonic() - t0:.1f}s)")
    print(
        f"NETWORK TESTS: {passed}/{len(selected)} passed, {len(failed)} failed, "
        f"{time.monotonic() - t_all:.1f}s"
    )
    if failed:
        print("failed: " + ", ".join(failed))
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
