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
