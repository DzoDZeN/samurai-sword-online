"""Integration E2E tests for Samurai Sword Online (stdlib only).

Each scenario starts ONE real Dedicated Server process (`--server`) and
several separate headless client processes (one Godot process per player,
`tests/network/bot_client.tscn` driving the real `ClientController`).

Covered scenarios:
  1. lobby_start_views         - lobby, ready flags, start, privacy + view consistency
  2. turn_actions_sync         - PLAY_CARD -> pending parry -> decline -> END_TURN sync
  3. disconnect_resume_full_match - disconnect in game, resume by token, finish match
  4. full_match_rematch_second_match - full match -> NOT_OWNER -> rematch -> second match

Run:
    python tests/integration/run_integration_tests.py
    python tests/integration/run_integration_tests.py --only=resume
    python tests/integration/run_integration_tests.py --list
"""

from __future__ import annotations

import sys
import time
import traceback
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "network"))
import e2e_harness as H  # noqa: E402

GAME_REASONS = ("victory_of_honor", "victory_of_swordmaster")
SEED_PARRY = 1  # 3p: shogun=player 2 (Bob); weapon uid 30 (nodachi) hits player 3
SEED_FULL = 5   # deterministic 3-player match that completes under auto_play("aggressive")


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------


def _player_entry(view: dict, player_id: int) -> dict:
    for p in view.get("players", []):
        if isinstance(p, dict) and int(p.get("player_id", -1)) == player_id:
            return p
    raise AssertionError(f"player {player_id} missing from view.players")


def _public_player(player: dict) -> dict:
    return {
        "player_id": int(player.get("player_id", -1)),
        "name": str(player.get("name", "")),
        "seat": int(player.get("seat", -1)),
        "connected": bool(player.get("connected", False)),
        # role/team/stars are viewer-specific until the match ends (own team is
        # visible to self in players[], hidden for others) -> checked separately.
        "character": str(player.get("character", "")),
        "max_resilience": int(player.get("max_resilience", 0)),
        "resilience": int(player.get("resilience", 0)),
        "honor": int(player.get("honor", 0)),
        "hand_count": int(player.get("hand_count", 0)),
        "in_play": list(player.get("in_play", [])),
        "is_harmless": bool(player.get("is_harmless", False)),
        "is_defeated": bool(player.get("is_defeated", False)),
        "is_active": bool(player.get("is_active", False)),
        "weapons_played": int(player.get("weapons_played", 0)),
        "weapons_limit": int(player.get("weapons_limit", 0)),
    }


def _public_view(view: dict) -> dict:
    return {
        "state_revision": int(view.get("state_revision", 0)),
        "status": str(view.get("status", "")),
        "player_count": int(view.get("player_count", 0)),
        "turn_number": int(view.get("turn_number", 0)),
        "active_player_id": int(view.get("active_player_id", 0)),
        "phase": str(view.get("phase", "")),
        "deck_count": int(view.get("deck_count", 0)),
        "discard": list(view.get("discard", [])),
        "players": [_public_player(p) for p in view.get("players", []) if isinstance(p, dict)],
    }


def _revealed_map(view: dict) -> dict[int, tuple]:
    return {
        int(p.get("player_id", -1)): (
            str(p.get("role", "")),
            bool(p.get("role_revealed", False)),
            str(p.get("team", "")),
            int(p.get("ninja_stars", 0)),
        )
        for p in view.get("players", [])
        if isinstance(p, dict)
    }


def _assert_revealed_agree(views: dict[str, dict], label: str) -> None:
    keys = sorted(views.keys())
    base = _revealed_map(views[keys[0]])
    for key in keys[1:]:
        actual = _revealed_map(views[key])
        if actual != base:
            raise AssertionError(
                f"{label}: revealed role/team mismatch between {keys[0]} and {key}: {base!r} vs {actual!r}"
            )


def _assert_views_agree(views: dict[str, dict], label: str) -> None:
    keys = sorted(views.keys())
    base_key = keys[0]
    base = _public_view(views[base_key])
    for key in keys[1:]:
        actual = _public_view(views[key])
        if actual != base:
            for field in base:
                if actual.get(field) != base.get(field):
                    raise AssertionError(
                        f"{label}: public view mismatch between {base_key} and {key} "
                        f"in field '{field}': {base.get(field)!r} vs {actual.get(field)!r}"
                    )
            raise AssertionError(f"{label}: public view mismatch between {base_key} and {key}")


def _assert_own_hand_consistent(key: str, view: dict) -> None:
    you = view.get("you", {})
    hand = you.get("hand", [])
    pid = int(you.get("player_id", -1))
    entry = _player_entry(view, pid)
    H.eq(len(hand), int(entry.get("hand_count", -1)), f"{key}: you.hand size vs players[self].hand_count")
    for c in hand:
        H.expect(
            isinstance(c, dict) and int(c.get("uid", -1)) > 0 and str(c.get("def", "")) != "",
            f"{key}: malformed own card in hand: {c!r}",
        )
    for p in view.get("players", []):
        H.expect("hand" not in p, f"{key}: players[] entry exposes hand for player {p.get('player_id')}")


def _assert_hand_uids_disjoint_and_counted(summaries: dict[str, dict], label: str) -> None:
    seen: dict[int, str] = {}
    total = 0
    views = {k: summaries[k]["view"] for k in summaries}
    base_view = summaries[sorted(summaries)[0]]["view"]
    expected_total = sum(int(p.get("hand_count", 0)) for p in base_view.get("players", []))
    for key, view in views.items():
        hand = view.get("you", {}).get("hand", [])
        total += len(hand)
        for c in hand:
            uid = int(c.get("uid", -1))
            H.expect(uid > 0, f"{label}: {key} has invalid own card uid {uid}")
            H.expect(uid not in seen, f"{label}: card uid {uid} appears in hands of both {seen.get(uid)} and {key}")
            seen[uid] = key
    H.eq(total, expected_total, f"{label}: sum of own hands equals sum of public hand_count")


def _assert_noise_filtered_codes(summary: dict, expected: list[str], label: str) -> None:
    actual = [c for c in H.codes(summary) if c != "TARGET_TOO_FAR"]
    H.eq(actual, expected, label)


def _assert_finished_mark(key: str, summary: dict, label: str) -> dict:
    m = H.mark_data(summary, label)
    view = m["view"]
    result = m["result"]
    H.eq(str(view.get("status", "")), "finished", f"{key} {label}: view.status")
    H.eq(str(m.get("session_state", "")), "finished", f"{key} {label}: session_state")
    H.eq(bool(m.get("in_game", True)), False, f"{key} {label}: in_game")
    H.expect(bool(result), f"{key} {label}: result missing")
    H.expect(str(result.get("winner_team", "")) != "", f"{key} {label}: winner_team empty")
    H.expect(len(result.get("winner_player_ids", [])) >= 1, f"{key} {label}: no winner_player_ids")
    H.eq(len(result.get("teams", [])), 3, f"{key} {label}: result.teams count")
    for p in view.get("players", []):
        H.expect(str(p.get("role", "")) not in ("", "hidden"), f"{key} {label}: role hidden after finish")
        H.expect(bool(p.get("role_revealed", False)), f"{key} {label}: role not revealed after finish")
        H.expect(str(p.get("team", "")) not in ("", "hidden"), f"{key} {label}: team hidden after finish")
    return m


def _assert_finish_events(summary: dict, key: str, expected_count: int) -> None:
    fin = H.ev(summary, "game_finished")
    H.eq(len(fin), expected_count, f"{key}: game_finished event count")
    for e in fin:
        H.expect(e.get("reason") in GAME_REASONS, f"{key}: unexpected game_finished reason: {e.get('reason')!r}")


# ---------------------------------------------------------------------------
# 1. Lobby -> ready -> start -> personal views + privacy + consistency
# ---------------------------------------------------------------------------


def test_lobby_start_views():
    with H.Scenario("int_lobby_views", join_rate_max=50, seed=SEED_PARRY) as sc:
        alice = sc.bot(
            "alice",
            [
                H.wait_event("lobby", where={"count": 1}, timeout=10),
                H.mark("joined"),
                H.wait_gate(sc, "ready"),
                H.set_ready(True),
                H.wait_event("lobby", where={"can_start": True, "count": 3}, timeout=25),
                H.mark("all_ready"),
                H.wait_gate(sc, "start"),
                H.start_game(),
                H.wait_event("game_started", timeout=15),
                H.mark("started"),
                *H.end_gate(sc),
            ],
            player_name="Alice",
        )
        sc.wait_marker(alice, "joined", timeout=15)

        bob_steps = [
            H.wait_event("lobby", where={"count": 2}, timeout=10),
            H.mark("joined"),
            H.wait_gate(sc, "ready"),
            H.set_ready(True),
            H.mark("ready"),
            H.wait_state(timeout=10, lobby_state="lobby", lobby_count=3, lobby_ready_count=3),
            H.mark("saw_three"),
            H.wait_gate(sc, "start"),
            H.wait_event("game_started", timeout=15),
            H.mark("started"),
            *H.end_gate(sc),
        ]
        bob = sc.bot("bob", bob_steps, player_name="Bob")
        sc.wait_marker(bob, "joined", timeout=15)

        carol_steps = [
            H.wait_event("lobby", where={"count": 3}, timeout=10),
            H.mark("joined"),
            H.wait_gate(sc, "ready"),
            H.set_ready(True),
            H.mark("ready"),
            H.wait_gate(sc, "start"),
            H.wait_event("game_started", timeout=15),
            H.mark("started"),
            *H.end_gate(sc),
        ]
        carol = sc.bot("carol", carol_steps, player_name="Carol")
        sc.wait_marker(carol, "joined", timeout=15)

        # Lobby views: owner is the first connected player, names/seats in join order.
        a_joined = H.mark_data(alice, "joined")
        H.eq(int(a_joined["lobby"].get("owner_id", 0)), 1, "alice owner_id")
        H.eq(a_joined["lobby"].get("state"), "lobby", "lobby state after first join")
        H.eq(bool(a_joined["lobby"].get("can_start", True)), False, "can_start with 1 player")
        H.eq([int(p["player_id"]) for p in a_joined["lobby"].get("players", [])], [1], "players after first join")
        H.eq(bool(a_joined["lobby"].get("you", {}).get("is_owner", False)), True, "alice is_owner in lobby.you")
        H.eq(str(a_joined.get("session_state", "")), "lobby", "alice session_state in lobby")

        b_joined = H.mark_data(bob, "joined")
        H.eq(int(b_joined["lobby"].get("owner_id", 0)), 1, "bob sees alice as owner")
        H.eq(bool(b_joined["lobby"].get("you", {}).get("is_owner", True)), False, "bob is not owner")
        H.eq([int(p["player_id"]) for p in b_joined["lobby"].get("players", [])], [1, 2], "players after second join")
        H.eq(bool(b_joined["lobby"].get("can_start", True)), False, "bob can_start always false")

        c_joined = H.mark_data(carol, "joined")
        H.eq([int(p["player_id"]) for p in c_joined["lobby"].get("players", [])], [1, 2, 3], "players after third join")
        H.eq([str(p["name"]) for p in c_joined["lobby"].get("players", [])], ["Alice", "Bob", "Carol"], "lobby names")
        H.eq([bool(p["ready"]) for p in c_joined["lobby"].get("players", [])], [False, False, False], "nobody ready yet")
        H.eq(bool(c_joined["lobby"].get("can_start", True)), False, "can_start before ready")

        sc.gate("ready")
        sc.wait_marker(alice, "all_ready", timeout=25)
        sc.wait_marker(bob, "ready", timeout=15)
        sc.wait_marker(carol, "ready", timeout=15)
        sc.wait_marker(bob, "saw_three", timeout=15)

        b_three = H.mark_data(bob, "saw_three")["lobby"]
        H.eq(int(b_three.get("owner_id", 0)), 1, "owner before start")
        H.eq([bool(p["ready"]) for p in b_three.get("players", [])], [True, True, True], "all ready flags in lobby")
        H.eq(bool(b_three.get("can_start", True)), False, "non-owner can_start must be false even when all ready")
        a_ready = H.mark_data(alice, "all_ready")["lobby"]
        H.eq(bool(a_ready.get("can_start", False)), True, "owner can_start once all ready")

        sc.gate("start")
        for key, bot in (("alice", alice), ("bob", bob), ("carol", carol)):
            sc.wait_marker(bot, "started", timeout=15)

        started_marks = {k: H.mark_data(sc.bots[k], "started") for k in ("alice", "bob", "carol")}
        views = {k: started_marks[k]["view"] for k in started_marks}
        for key, m in started_marks.items():
            H.eq(str(m.get("session_state", "")), "in_game", f"{key}: session_state after GAME_STARTED")
            H.eq(bool(m.get("in_game", False)), True, f"{key}: in_game after GAME_STARTED")
            H.eq(bool(m["view"].get("state_revision") == 1), True, f"{key}: initial revision is 1")
            H.eq(int(m["view"].get("player_count", 0)), 3, f"{key}: view.player_count")
            H.eq(len(m["view"].get("players", [])), 3, f"{key}: view.players count")
            H.eq(str(m["view"].get("status", "")), "in_progress", f"{key}: view.status")
            H.eq(str(m["view"].get("phase", "")), "play", f"{key}: first turn phase after start")
            H.eq(bool(m["view"].get("pending", None)), False, f"{key}: no pending at start")
            _assert_own_hand_consistent(key, m["view"])

        _assert_views_agree(views, "started views")
        _assert_hand_uids_disjoint_and_counted(
            {k: {"view": views[k]} for k in views}, "started own hands"
        )

        base = views["alice"]
        # Only the shogun role is public before the match ends. Every viewer sees
        # its own team in its own players[] entry, other hidden players' teams stay hidden.
        revealed = [p for p in base["players"] if p["role"] == "shogun"]
        H.eq(len(revealed), 1, "exactly one revealed shogun at start")
        H.eq(revealed[0]["role_revealed"], True, "shogun role_revealed")
        H.eq(revealed[0]["team"], "shogun_samurai", "shogun team is public")
        shogun_id = int(revealed[0]["player_id"])
        for key, view in views.items():
            viewer_id = int(view["you"]["player_id"])
            for p in view["players"]:
                pid = int(p["player_id"])
                if pid == shogun_id:
                    H.eq(p["role"], "shogun", f"{key}: shogun role")
                    H.eq(p["role_revealed"], True, f"{key}: shogun role_revealed")
                    H.eq(p["team"], "shogun_samurai", f"{key}: shogun team")
                else:
                    H.eq(p["role"], "hidden", f"{key}: player {pid} role hidden")
                    H.eq(p["role_revealed"], False, f"{key}: player {pid} role_revealed false")
                    H.eq(int(p["ninja_stars"]), 0, f"{key}: player {pid} ninja stars hidden")
                    if pid == viewer_id:
                        H.eq(p["team"], str(view["you"]["team"]), f"{key}: own team in own players entry")
                        H.expect(p["team"] != "hidden", f"{key}: own team hidden in own players entry")
                    else:
                        H.eq(p["team"], "hidden", f"{key}: player {pid} team hidden from others")
        active_id = int(base["active_player_id"])
        H.eq(active_id, shogun_id, "first active player is the shogun")
        H.eq(int(base["turn_number"]), 1, "turn_number at start")
        for key, m in started_marks.items():
            pid = int(m["view"]["you"]["player_id"])
            you = m["view"]["you"]
            H.expect(pid in (1, 2, 3), f"{key}: unexpected player_id {pid}")
            H.expect(str(you.get("role", "")) != "", f"{key}: own role missing in view.you")
            H.expect(str(you.get("team", "")) in ("shogun_samurai", "ninja"), f"{key}: own team missing")
            H.eq(bool(you.get("can_act", False)), pid == active_id, f"{key}: you.can_act at start")

        s = sc.finish(timeout=40)
        for key in ("alice", "bob", "carol"):
            H.assert_seq_contiguous(s[key])
            H.expect(not s[key]["privacy_violations"], f"{key} privacy violations: {s[key]['privacy_violations']}")
            H.eq(s[key]["errors"], [], f"{key} server ERROR events")


# ---------------------------------------------------------------------------
# 2. Turn actions sync: PLAY_CARD -> pending parry -> decline -> END_TURN
# ---------------------------------------------------------------------------


def test_turn_actions_sync():
    with H.Scenario("int_turn_sync", join_rate_max=50, seed=SEED_PARRY) as sc:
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
                H.wait_gate(sc, "attack"),
                H.wait_state(timeout=8, pending_type="parry", pending_actor=3, revision=2),
                H.mark("saw_pending"),
                H.wait_gate(sc, "decline"),
                H.wait_state(timeout=8, pending_type="", revision=3),
                H.mark("saw_decline"),
                H.wait_gate(sc, "end"),
                H.wait_state(timeout=8, revision=4, turn_number=2, active_player_id=3, phase="play"),
                H.mark("saw_end"),
                *H.end_gate(sc),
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
                H.wait_gate(sc, "attack"),
                H.play_card(30, target_id=3),
                H.wait_state(timeout=8, pending_type="parry", pending_actor=3, revision=2),
                H.mark("attacked"),
                H.wait_gate(sc, "decline"),
                H.wait_state(timeout=8, pending_type="", revision=3),
                H.mark("saw_decline"),
                H.wait_gate(sc, "end"),
                H.end_turn(),
                H.wait_state(timeout=8, revision=4, turn_number=2, active_player_id=3, pending_type=""),
                H.mark("ended"),
                *H.end_gate(sc),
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
                H.wait_state(timeout=8, pending_type="parry", pending_actor=3, revision=2),
                H.mark("pending"),
                H.wait_gate(sc, "decline"),
                H.respond("decline"),
                H.wait_state(timeout=8, pending_type="", revision=3),
                H.mark("declined"),
                H.wait_gate(sc, "end"),
                H.wait_state(timeout=8, revision=4, turn_number=2, active_player_id=3, phase="play"),
                H.mark("saw_end"),
                *H.end_gate(sc),
            ],
            player_name="Carol",
        )
        sc.wait_marker(carol, "joined", timeout=15)

        sc.wait_marker(alice, "all_ready", timeout=25)
        sc.gate("start")
        for key in ("alice", "bob", "carol"):
            sc.wait_marker(sc.bots[key], "started", timeout=15)

        started_views = {k: H.mark_data(sc.bots[k], "started")["view"] for k in ("alice", "bob", "carol")}
        _assert_views_agree(started_views, "started views")
        base = started_views["bob"]
        H.eq(int(base.get("active_player_id", 0)), 2, "seed 1: Bob (player 2) starts")
        H.eq(str(base.get("phase", "")), "play", "seed 1: starts in play phase")
        shogun = _player_entry(base, 2)
        H.eq(shogun["role"], "shogun", "seed 1: Bob is shogun")
        H.eq(int(shogun["resilience"]), 5, "Bob (Musashi) resilience")
        carol_before = _player_entry(base, 3)
        H.eq(carol_before["character"], "benkei", "seed 1: Carol is Benkei")
        H.eq(int(carol_before["resilience"]), 5, "Carol resilience before hit")
        bob_hand_before = len(started_views["bob"]["you"]["hand"])
        alice_hand_before = len(started_views["alice"]["you"]["hand"])
        deck_before = int(base.get("deck_count", -1))

        # --- Attack: Bob plays nodachi (uid 30) against Carol -> pending parry for Carol.
        sc.gate("attack")
        sc.wait_marker(bob, "attacked", timeout=15)
        sc.wait_marker(alice, "saw_pending", timeout=15)
        sc.wait_marker(carol, "pending", timeout=15)

        bob_p = H.mark_data(bob, "attacked")
        alice_p = H.mark_data(alice, "saw_pending")
        carol_p = H.mark_data(carol, "pending")
        pending_views = {
            "alice": alice_p["view"],
            "bob": bob_p["view"],
            "carol": carol_p["view"],
        }
        _assert_views_agree(pending_views, "after attack / pending parry")

        for key, view in pending_views.items():
            pending = view.get("pending")
            H.expect(isinstance(pending, dict) and bool(pending), f"{key}: pending missing after attack")
            H.eq(pending.get("type"), "parry", f"{key}: pending.type")
            H.eq(int(pending.get("actor_id", -1)), 3, f"{key}: pending.actor_id")
            pub = pending.get("public", {})
            H.eq(int(pub.get("attacker_id", -1)), 2, f"{key}: pending.public.attacker_id")
            H.eq(int(pub.get("target_id", -1)), 3, f"{key}: pending.public.target_id")
            H.eq(pub.get("card", {}).get("uid"), 30, f"{key}: pending.public.card.uid")
            H.eq(pub.get("card", {}).get("def"), "nodachi", f"{key}: pending.public.card.def")
            H.eq(int(view.get("state_revision", 0)), 2, f"{key}: revision after attack")
            H.eq(int(view.get("deck_count", -1)), deck_before, f"{key}: deck unchanged by attack")
            H.eq(str(view.get("status", "")), "in_progress", f"{key}: status while pending")
            H.eq(int(view.get("active_player_id", 0)), 2, f"{key}: active_player_id stays Bob")
            H.eq(_player_entry(view, 3)["resilience"], 5, f"{key}: resilience not yet reduced before response")
            H.eq(_player_entry(view, 3)["honor"], carol_before["honor"], f"{key}: honor unchanged")
            H.eq(_player_entry(view, 2)["hand_count"], bob_hand_before - 1, f"{key}: Bob hand_count after playing card")
            H.expect(
                any(c.get("uid") == 30 and c.get("def") == "nodachi" for c in view.get("discard", [])),
                f"{key}: nodachi uid 30 not in public discard after attack",
            )
            you = view["you"]
            if key == "carol":
                opts = list(you.get("pending_options", []))
                H.expect("decline" in opts, f"carol pending_options lacks decline: {opts}")
                H.expect(len(opts) >= 1, "carol pending_options empty")
                H.eq(bool(you.get("can_act", False)), True, "carol can_act while pending actor")
            else:
                H.eq(list(you.get("pending_options", [])), [], f"{key}: pending_options must be empty for non-actor")
                H.eq(bool(you.get("can_act", True)), False, f"{key}: can_act must be false while another player responds")
            _assert_own_hand_consistent(key, view)
        H.eq(len(alice_p["view"]["you"]["hand"]), alice_hand_before, "alice hand unchanged")

        # --- Carol declines: attack resolves immediately, Carol loses 4 resilience.
        sc.gate("decline")
        sc.wait_marker(carol, "declined", timeout=15)
        sc.wait_marker(bob, "saw_decline", timeout=15)
        sc.wait_marker(alice, "saw_decline", timeout=15)

        declined_marks = {
            "alice": H.mark_data(alice, "saw_decline"),
            "bob": H.mark_data(bob, "saw_decline"),
            "carol": H.mark_data(carol, "declined"),
        }
        declined_views = {k: declined_marks[k]["view"] for k in declined_marks}
        _assert_views_agree(declined_views, "after decline")
        for key, view in declined_views.items():
            H.eq(int(view.get("state_revision", 0)), 3, f"{key}: revision after decline")
            H.expect(not view.get("pending"), f"{key}: pending must be cleared after decline")
            H.eq(_player_entry(view, 3)["resilience"], 1, f"{key}: Carol lost 4 resilience (5 -> 1)")
            H.eq(_player_entry(view, 3)["honor"], carol_before["honor"], f"{key}: Carol lost no honor")
            H.eq(int(view.get("deck_count", -1)), deck_before, f"{key}: deck unchanged by parry decline")
            H.eq(int(view.get("active_player_id", 0)), 2, f"{key}: Bob still active")
            H.eq(str(view.get("status", "")), "in_progress", f"{key}: match continues")
            H.eq(_player_entry(view, 2)["hand_count"], bob_hand_before - 1, f"{key}: Bob hand_count unchanged")
            H.eq(declined_marks[key]["view"]["you"]["can_act"], key == "bob", f"{key}: can_act after pending cleared")
            _assert_own_hand_consistent(key, view)
        # Carol's private hand was not touched by the declined parry.
        carol_hand_started = sorted(int(c["uid"]) for c in started_views["carol"]["you"]["hand"])
        carol_hand_now = sorted(int(c["uid"]) for c in declined_views["carol"]["you"]["hand"])
        H.eq(carol_hand_now, carol_hand_started, "Carol hand unchanged after declining parry")

        # --- Bob ends turn: turn 2 starts for Carol.
        sc.gate("end")
        sc.wait_marker(bob, "ended", timeout=15)
        sc.wait_marker(alice, "saw_end", timeout=15)
        sc.wait_marker(carol, "saw_end", timeout=15)

        end_marks = {
            "alice": H.mark_data(alice, "saw_end"),
            "bob": H.mark_data(bob, "ended"),
            "carol": H.mark_data(carol, "saw_end"),
        }
        end_views = {k: end_marks[k]["view"] for k in end_marks}
        _assert_views_agree(end_views, "after end_turn")
        for key, view in end_views.items():
            H.eq(int(view.get("state_revision", 0)), 4, f"{key}: revision after end_turn")
            H.eq(int(view.get("turn_number", 0)), 2, f"{key}: turn_number after end_turn")
            H.eq(int(view.get("active_player_id", 0)), 3, f"{key}: Carol active in turn 2")
            H.eq(str(view.get("phase", "")), "play", f"{key}: turn 2 phase (no pending expected)")
            H.expect(not view.get("pending"), f"{key}: no pending at turn 2 start")
            # Carol draws her start-of-turn cards after END_TURN.
            deck_now = int(view.get("deck_count", -1))
            H.expect(0 <= deck_now < deck_before, f"{key}: deck count should shrink on next turn draw, got {deck_now}")
            H.eq(int(_player_entry(view, 3)["hand_count"]), 5 + (deck_before - deck_now),
                 f"{key}: active player drew start-of-turn cards")
            # discard remains public and unchanged by END_TURN.
            H.expect(
                any(c.get("uid") == 30 and c.get("def") == "nodachi" for c in view.get("discard", [])),
                f"{key}: nodachi uid 30 missing from discard after end_turn",
            )
            H.eq(_player_entry(view, 3)["resilience"], 1, f"{key}: Carol resilience still 1")
            you = view["you"]
            H.eq(bool(you.get("can_act", False)), key == "carol", f"{key}: only Carol can act in turn 2")
            H.eq(list(you.get("pending_options", [])), [], f"{key}: pending_options empty on fresh turn")
            _assert_own_hand_consistent(key, view)

        s = sc.finish(timeout=40)
        for key in ("alice", "bob", "carol"):
            H.assert_seq_contiguous(s[key])
            H.expect(not s[key]["privacy_violations"], f"{key} privacy violations: {s[key]['privacy_violations']}")
            _assert_noise_filtered_codes(s[key], [], f"{key} unexpected rejections")
            H.assert_seq_contiguous(s[key])


# ---------------------------------------------------------------------------
# 3. Disconnect + resume by token during a full match, then finish
# ---------------------------------------------------------------------------


def test_disconnect_resume_full_match():
    with H.Scenario("int_resume_match", join_rate_max=50, seed=SEED_FULL, grace=8.0) as sc:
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
                H.wait_gate(sc, "resume"),
                H.connect("Alice"),
                H.wait_event("cc_state", where={"state": "joined"}, occurrence=2, timeout=15),
                H.wait_event("game_started", occurrence=2, timeout=15),
                H.wait_state(timeout=5, session_state="in_game", in_game=True, has_view=True),
                H.mark("resumed"),
                H.wait_gate(sc, "autoplay"),
                H.auto_play("aggressive"),
                H.wait_event("game_finished", timeout=120),
                H.mark("finished"),
                *H.end_gate(sc),
            ],
            player_name="Alice",
        )
        sc.wait_marker(alice, "joined", timeout=15)

        bob_steps = [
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
            H.wait_gate(sc, "autoplay"),
            H.auto_play("aggressive"),
            H.wait_event("game_finished", timeout=120),
            H.mark("finished"),
            *H.end_gate(sc),
        ]
        bob = sc.bot("bob", bob_steps, player_name="Bob")
        sc.wait_marker(bob, "joined", timeout=15)

        carol_steps = [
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
            H.wait_gate(sc, "autoplay"),
            H.auto_play("aggressive"),
            H.wait_event("game_finished", timeout=120),
            H.mark("finished"),
            *H.end_gate(sc),
        ]
        carol = sc.bot("carol", carol_steps, player_name="Carol")
        sc.wait_marker(carol, "joined", timeout=15)

        sc.wait_marker(alice, "all_ready", timeout=25)
        sc.gate("start")
        for key in ("alice", "bob", "carol"):
            sc.wait_marker(sc.bots[key], "started", timeout=15)

        started = {k: H.mark_data(sc.bots[k], "started") for k in ("alice", "bob", "carol")}
        _assert_views_agree({k: started[k]["view"] for k in started}, "started views")
        a_view = started["alice"]["view"]
        H.eq(int(a_view["you"]["player_id"]), 1, "Alice player_id at start")
        alice_hand_started = sorted(int(c["uid"]) for c in a_view["you"]["hand"])
        session_id_started = str(started["alice"]["session_id"])
        H.expect(session_id_started != "", "session_id missing after join")
        H.expect(bool(started["alice"]["has_resume_token"]), "resume token missing before drop")

        # --- Alice drops mid-match; others see her offline while game stays in progress.
        sc.gate("drop")
        sc.wait_marker(alice, "dropped", timeout=15)
        sc.wait_marker(bob, "saw_offline", timeout=15)
        sc.wait_marker(carol, "saw_offline", timeout=15)

        dropped = H.mark_data(alice, "dropped")
        H.eq(bool(dropped.get("has_resume_token", False)), True, "resume token kept after drop")
        H.eq(int(dropped.get("player_id", 0)), 1, "player_id kept after drop")
        H.eq(int(dropped.get("disconnected_count", 0)), 1, "client saw server loss once")
        H.expect(not dropped.get("view"), "dropped mark: client must clear replica view on server loss")
        H.eq(str(dropped.get("session_state", "")), "none", "disconnected client session_state none")
        H.eq(dropped.get("lobby"), {}, "disconnected client lobby cleared")

        off_b = H.mark_data(bob, "saw_offline")
        off_c = H.mark_data(carol, "saw_offline")
        for key, mark in (("bob", off_b), ("carol", off_c)):
            view = mark["view"]
            H.eq(bool(_player_entry(view, 1).get("connected", True)), False, f"{key}: Alice is offline in view")
            H.eq(bool(_player_entry(view, 2).get("connected", False)), True, f"{key}: Bob stays online")
            H.eq(bool(_player_entry(view, 3).get("connected", False)), True, f"{key}: Carol stays online")
            H.eq(str(view.get("status", "")), "in_progress", f"{key}: match stays in progress while offline")
            H.eq(len(view.get("players", [])), 3, f"{key}: seat preserved while offline")
            H.eq(int(mark["revision"]), int(started[key]["revision"]), f"{key}: disconnect does not bump revision")
            _assert_own_hand_consistent(key, view)
        off_views = {"bob": off_b["view"], "carol": off_c["view"]}
        _assert_views_agree(off_views, "views while Alice offline")

        # --- Alice reconnects with the resume token: same seat/session/hand/revision.
        sc.gate("resume")
        sc.wait_marker(alice, "resumed", timeout=20)
        sc.wait_marker(bob, "saw_online", timeout=20)
        sc.wait_marker(carol, "saw_online", timeout=20)

        resumed = H.mark_data(alice, "resumed")
        on_b = H.mark_data(bob, "saw_online")
        on_c = H.mark_data(carol, "saw_online")
        H.eq(str(resumed.get("session_state", "")), "in_game", "session_state after resume")
        H.eq(bool(resumed.get("in_game", False)), True, "in_game after resume")
        H.eq(bool(resumed.get("has_resume_token", False)), True, "resume token after resume")
        H.eq(int(resumed.get("player_id", 0)), 1, "player_id preserved after resume")
        H.eq(str(resumed.get("session_id", "")), session_id_started, "session_id preserved after resume")
        H.eq(str(resumed["view"].get("status", "")), "in_progress", "resumed view status")
        H.eq(len(resumed["view"].get("players", [])), 3, "players after resume")
        H.eq(int(resumed["view"]["you"]["player_id"]), 1, "resumed view.you.player_id")
        alice_hand_resumed = sorted(int(c["uid"]) for c in resumed["view"]["you"]["hand"])
        H.eq(alice_hand_resumed, alice_hand_started, "Alice hand preserved across resume")
        H.eq(int(on_b["revision"]), int(resumed["revision"]), "Bob and Alice revisions aligned after resume")
        H.eq(int(on_c["revision"]), int(resumed["revision"]), "Carol and Alice revisions aligned after resume")
        for key, mark in (("alice", resumed), ("bob", on_b), ("carol", on_c)):
            view = mark["view"]
            for pid in (1, 2, 3):
                H.eq(bool(_player_entry(view, pid).get("connected", False)), True, f"{key}: player {pid} online after resume")
            _assert_own_hand_consistent(key, view)
        _assert_views_agree(
            {"alice": resumed["view"], "bob": on_b["view"], "carol": on_c["view"]},
            "views after resume",
        )

        # --- Everyone auto-plays to the end of the match.
        sc.gate("autoplay")
        for key in ("alice", "bob", "carol"):
            sc.wait_marker(sc.bots[key], "finished", timeout=150)

        s = sc.finish(timeout=45)
        final_revs = []
        for key in ("alice", "bob", "carol"):
            H.assert_seq_contiguous(s[key])
            H.expect(not s[key]["privacy_violations"], f"{key} privacy violations: {s[key]['privacy_violations']}")
            _assert_finish_events(s[key], key, 1)
            m = _assert_finished_mark(key, s[key], "finished")
            final_revs.append(int(m["view"].get("state_revision", -1)))
            _assert_own_hand_consistent(key, m["view"])
            _assert_noise_filtered_codes(s[key], [], f"{key} unexpected rejections")
        H.eq(len(set(final_revs)), 1, f"clients disagree on final revision after resume match: {final_revs}")
        H.expect(sc.server.has_log("Игрок отключился в партии: Alice"), "server did not log in-game disconnect")
        H.expect(sc.server.has_log("Игрок восстановил место в партии: Alice"), "server did not log resume")


# ---------------------------------------------------------------------------
# 4. Full match -> NOT_OWNER rematch -> SESSION_RESET -> second match
# ---------------------------------------------------------------------------


def test_full_match_rematch_second_match():
    with H.Scenario("int_rematch_second", join_rate_max=50, seed=SEED_FULL) as sc:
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
                H.mark("started1"),
                H.auto_play("aggressive"),
                H.wait_event("game_finished", timeout=120),
                H.mark("finished1"),
                H.wait_gate(sc, "owner_rematch"),
                H.rematch(),
                H.wait_event("session_reset", timeout=20),
                H.wait_event("lobby", where={"state": "lobby", "count": 3}, timeout=15),
                H.mark("reset1"),
                H.wait_gate(sc, "ready2"),
                H.set_ready(True),
                H.wait_state(timeout=25, lobby_state="lobby", lobby_count=3, lobby_ready_count=3, lobby_can_start=True),
                H.mark("all_ready2"),
                H.wait_gate(sc, "start2"),
                H.start_game(),
                H.wait_event("game_started", occurrence=2, timeout=15),
                H.mark("started2"),
                H.auto_play("aggressive"),
                H.wait_event("game_finished", occurrence=2, timeout=120),
                H.mark("finished2"),
                *H.end_gate(sc),
            ],
            player_name="Alice",
        )
        sc.wait_marker(alice, "joined", timeout=15)

        bob_steps = [
            H.wait_event("lobby", where={"count": 2}, timeout=10),
            H.mark("joined"),
            H.set_ready(True),
            H.wait_gate(sc, "start"),
            H.wait_event("game_started", timeout=15),
            H.mark("started1"),
            H.auto_play("aggressive"),
            H.wait_event("game_finished", timeout=120),
            H.mark("finished1"),
            H.wait_gate(sc, "bob_rematch"),
            H.rematch(),
            H.wait_event("action_rejected", where={"code": "NOT_OWNER"}, timeout=10),
            H.mark("not_owner"),
            H.wait_event("session_reset", timeout=20),
            H.wait_event("lobby", where={"state": "lobby", "count": 3}, timeout=15),
            H.mark("reset1"),
            H.wait_gate(sc, "ready2"),
            H.set_ready(True),
            H.mark("ready2"),
            H.wait_gate(sc, "start2"),
            H.wait_event("game_started", occurrence=2, timeout=15),
            H.mark("started2"),
            H.auto_play("aggressive"),
            H.wait_event("game_finished", occurrence=2, timeout=120),
            H.mark("finished2"),
            *H.end_gate(sc),
        ]
        bob = sc.bot("bob", bob_steps, player_name="Bob")
        sc.wait_marker(bob, "joined", timeout=15)

        carol_steps = [
            H.wait_event("lobby", where={"count": 3}, timeout=10),
            H.mark("joined"),
            H.set_ready(True),
            H.wait_gate(sc, "start"),
            H.wait_event("game_started", timeout=15),
            H.mark("started1"),
            H.auto_play("aggressive"),
            H.wait_event("game_finished", timeout=120),
            H.mark("finished1"),
            H.wait_event("session_reset", timeout=20),
            H.wait_event("lobby", where={"state": "lobby", "count": 3}, timeout=15),
            H.mark("reset1"),
            H.wait_gate(sc, "ready2"),
            H.set_ready(True),
            H.mark("ready2"),
            H.wait_gate(sc, "start2"),
            H.wait_event("game_started", occurrence=2, timeout=15),
            H.mark("started2"),
            H.auto_play("aggressive"),
            H.wait_event("game_finished", occurrence=2, timeout=120),
            H.mark("finished2"),
            *H.end_gate(sc),
        ]
        carol = sc.bot("carol", carol_steps, player_name="Carol")
        sc.wait_marker(carol, "joined", timeout=15)

        sc.wait_marker(alice, "all_ready", timeout=25)
        sc.gate("start")
        for key in ("alice", "bob", "carol"):
            sc.wait_marker(sc.bots[key], "started1", timeout=15)

        started1_views = {k: H.mark_data(sc.bots[k], "started1")["view"] for k in ("alice", "bob", "carol")}
        _assert_views_agree(started1_views, "match 1 started views")
        H.eq(int(started1_views["alice"].get("state_revision", 0)), 1, "match 1 starts at revision 1")
        H.eq(len(started1_views["alice"].get("players", [])), 3, "match 1 player count")

        # --- First match completes.
        for key in ("alice", "bob", "carol"):
            sc.wait_marker(sc.bots[key], "finished1", timeout=150)
        fin1_marks = {k: H.mark_data(sc.bots[k], "finished1") for k in ("alice", "bob", "carol")}
        for key in ("alice", "bob", "carol"):
            _assert_finished_mark(key, sc.bots[key], "finished1")
        _assert_views_agree({k: fin1_marks[k]["view"] for k in fin1_marks}, "match 1 finished views")
        _assert_revealed_agree({k: fin1_marks[k]["view"] for k in fin1_marks}, "match 1 finished views")
        revs1 = [int(fin1_marks[k]["view"].get("state_revision", -1)) for k in fin1_marks]
        H.eq(len(set(revs1)), 1, f"clients disagree on match 1 final revision: {revs1}")

        # --- Non-owner rematch is rejected; room stays FINISHED.
        sc.gate("bob_rematch")
        sc.wait_marker(bob, "not_owner", timeout=15)
        no = H.mark_data(bob, "not_owner")
        H.eq(str(no.get("session_state", "")), "finished", "Bob still in finished state after NOT_OWNER")
        H.eq(bool(no.get("in_game", True)), False, "Bob not in_game after NOT_OWNER")
        H.eq(str(no["view"].get("status", "")), "finished", "view still finished after NOT_OWNER")
        H.expect(not (sc.markers_dir / "Bob__reset1.marker").exists(), "SESSION_RESET happened before owner rematch")

        # --- Owner rematch: SESSION_RESET -> LOBBY with ready flags cleared.
        sc.gate("owner_rematch")
        for key in ("alice", "bob", "carol"):
            sc.wait_marker(sc.bots[key], "reset1", timeout=25)
        reset_marks = {k: H.mark_data(sc.bots[k], "reset1") for k in ("alice", "bob", "carol")}
        for key, m in reset_marks.items():
            H.eq(str(m.get("session_state", "")), "lobby", f"{key}: session_state after SESSION_RESET")
            H.eq(bool(m.get("in_game", True)), False, f"{key}: in_game after SESSION_RESET")
            H.eq(str(m["lobby"].get("state", "")), "lobby", f"{key}: lobby.state after reset")
            H.eq(int(m["lobby"].get("owner_id", 0)), 1, f"{key}: owner unchanged after reset")
            H.eq([int(p["player_id"]) for p in m["lobby"].get("players", [])], [1, 2, 3], f"{key}: seats after reset")
            H.eq([bool(p["ready"]) for p in m["lobby"].get("players", [])], [False, False, False], f"{key}: ready flags reset")
            H.eq(bool(m["lobby"].get("can_start", True)), False, f"{key}: can_start false after reset")
            H.expect(not m.get("view"), f"{key}: replica view must be cleared after SESSION_RESET")
            H.eq(m.get("result"), {}, f"{key}: result cleared after SESSION_RESET")
            H.eq(str(m.get("result_reason", "")), "", f"{key}: result_reason cleared after SESSION_RESET")
        H.eq(bool(reset_marks["alice"]["lobby"].get("you", {}).get("is_owner", False)), True, "Alice is_owner after reset")
        H.eq(bool(reset_marks["bob"]["lobby"].get("you", {}).get("is_owner", True)), False, "Bob not owner after reset")

        # --- Second match in the same room: all ready again, owner starts.
        sc.gate("ready2")
        sc.wait_marker(bob, "ready2", timeout=15)
        sc.wait_marker(carol, "ready2", timeout=15)
        sc.wait_marker(alice, "all_ready2", timeout=25)
        a_ready2 = H.mark_data(alice, "all_ready2")["lobby"]
        H.eq(bool(a_ready2.get("can_start", False)), True, "owner can_start for match 2")
        H.eq([bool(p["ready"]) for p in a_ready2.get("players", [])], [True, True, True], "all ready for match 2")
        H.eq(int(a_ready2.get("owner_id", 0)), 1, "owner before match 2")

        sc.gate("start2")
        for key in ("alice", "bob", "carol"):
            sc.wait_marker(sc.bots[key], "started2", timeout=15)
        started2 = {k: H.mark_data(sc.bots[k], "started2") for k in ("alice", "bob", "carol")}
        started2_views = {k: started2[k]["view"] for k in started2}
        _assert_views_agree(started2_views, "match 2 started views")
        for key, m in started2.items():
            H.eq(str(m.get("session_state", "")), "in_game", f"{key}: session_state after start 2")
            H.eq(int(m["view"].get("state_revision", 0)), 1, f"{key}: match 2 starts at revision 1")
            H.eq(str(m["view"].get("status", "")), "in_progress", f"{key}: match 2 starts in progress")
            H.eq(int(m["view"].get("turn_number", 0)), 1, f"{key}: match 2 turn_number 1")
            H.eq(len(m["view"].get("players", [])), 3, f"{key}: match 2 player count")
            _assert_own_hand_consistent(key, m["view"])
        _assert_hand_uids_disjoint_and_counted(
            {k: {"view": started2_views[k]} for k in started2_views}, "match 2 started own hands"
        )
        _assert_views_agree(started1_views, "sanity: match 1 started views still deterministic")
        H.eq(
            _public_view(started2_views["alice"]),
            _public_view(started1_views["alice"]),
            "fixed seed: match 2 initial public state should match match 1",
        )

        # --- Second match completes in the same room.
        for key in ("alice", "bob", "carol"):
            sc.wait_marker(sc.bots[key], "finished2", timeout=150)
        s = sc.finish(timeout=50)

        fin2_marks = {k: H.mark_data(sc.bots[k], "finished2") for k in ("alice", "bob", "carol")}
        for key in ("alice", "bob", "carol"):
            _assert_finished_mark(key, s[key], "finished2")
        _assert_views_agree({k: fin2_marks[k]["view"] for k in fin2_marks}, "match 2 finished views")
        _assert_revealed_agree({k: fin2_marks[k]["view"] for k in fin2_marks}, "match 2 finished views")
        revs2 = [int(fin2_marks[k]["view"].get("state_revision", -1)) for k in fin2_marks]
        H.eq(len(set(revs2)), 1, f"clients disagree on match 2 final revision: {revs2}")

        for key in ("alice", "bob", "carol"):
            H.assert_seq_contiguous(s[key])
            H.expect(not s[key]["privacy_violations"], f"{key} privacy violations: {s[key]['privacy_violations']}")
            _assert_finish_events(s[key], key, 2)
            H.assert_seq_contiguous(s[key])
        _assert_noise_filtered_codes(s["alice"], [], "alice unexpected rejections")
        _assert_noise_filtered_codes(s["bob"], ["NOT_OWNER"], "bob unexpected rejections")
        _assert_noise_filtered_codes(s["carol"], [], "carol unexpected rejections")
        H.expect(sc.server.has_log("Реванш: комната возвращена в лобби"), "server did not log rematch reset")


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------


TESTS = [
    ("lobby_start_views", test_lobby_start_views),
    ("turn_actions_sync", test_turn_actions_sync),
    ("disconnect_resume_full_match", test_disconnect_resume_full_match),
    ("full_match_rematch_second_match", test_full_match_rematch_second_match),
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
            traceback.print_exc()
        except Exception:
            failed.append(name)
            print(f"FAIL {name} ({time.monotonic() - t0:.1f}s): unexpected exception")
            traceback.print_exc()
        else:
            passed += 1
            print(f"PASS {name} ({time.monotonic() - t0:.1f}s)")
    print(
        f"INTEGRATION TESTS: {passed}/{len(selected)} passed, {len(failed)} failed, "
        f"{time.monotonic() - t_all:.1f}s"
    )
    if failed:
        print("failed: " + ", ".join(failed))
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
