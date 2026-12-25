extends "res://tests/unit/test_framework.gd"
## Unit tests for the auto-pass rule (docs/game-rules.md §3.3):
## when the active player in the Play phase has no legal action (no playable card
## and no usable ability), the turn is passed automatically.

const H = preload("res://tests/unit/test_helpers.gd")
const GameEngine = preload("res://scripts/game/rules/game_engine.gd")
const GameRules = preload("res://scripts/game/rules/game_rules.gd")
const Enums = preload("res://scripts/shared/enums/game_enums.gd")
const Events = preload("res://scripts/shared/events/game_events.gd")
const NP = preload("res://scripts/network/network_protocol.gd")

const ROLES_4 := [Enums.ROLE_SHOGUN, Enums.ROLE_SAMURAI, [Enums.ROLE_NINJA, 3], [Enums.ROLE_NINJA, 1]]


func run_all() -> void:
	test_play_option_queries()
	test_auto_pass_at_turn_start()
	test_auto_pass_after_last_card()
	test_auto_pass_chain_through_several_players()
	test_auto_pass_over_hand_limit_enters_discard()
	test_auto_pass_respects_nobunaga_ability()
	test_auto_pass_after_parry_response()
	test_no_auto_pass_while_pending()
	test_auto_pass_after_group_response()


func _neutral_state(n: int = 4):
	var st = H.start_state(n, 17)
	if n == 4:
		H.set_roles(st, ROLES_4)
	# Ginchiyo has no active ability, so only cards decide whether a player can act.
	H.set_all_characters(st, Enums.CHAR_GINCHIYO)
	return st


func _clear_hands(st) -> void:
	for pid in st.seat_order:
		H.set_hand(st, int(pid), [])


## Prepares the deck so the next draws are exactly `defs` in order (defs[0] first).
## Distinct cards are taken out of the deck (front to back) and pushed to the top
## (the end of deck.cards) in reverse order.
func _set_next_draws(st, defs: Array) -> void:
	var picked: Array = []
	for def_id in defs:
		var uid := -1
		for i in range(st.deck.cards.size()):
			if st.card_def(int(st.deck.cards[i])) == str(def_id):
				uid = int(st.deck.cards[i])
				st.deck.cards.remove_at(i)
				break
		if uid < 0:
			push_error("Test helper: no card '%s' left in the deck" % str(def_id))
		picked.append(uid)
	for i in range(picked.size() - 1, -1, -1):
		if int(picked[i]) >= 0:
			st.deck.cards.append(int(picked[i]))


func _has_auto_pass(events: Array, player_id: int) -> bool:
	return not H.find_event(events, Events.TURN_AUTO_PASSED, {"player_id": player_id}).is_empty()


# =====================================================================================
# QUERIES
# =====================================================================================

func test_play_option_queries() -> void:
	begin("auto-pass: has_play_option / is_card_playable_in_play queries")
	var st = _neutral_state()
	var p1: int = int(st.seat_order[0])
	var p2: int = int(st.seat_order[1])
	var p3: int = int(st.seat_order[2])
	var p4: int = int(st.seat_order[3])
	_clear_hands(st)

	# Parry is never playable in your own Play phase.
	H.set_hand(st, p1, ["parry"])
	var parry_uid: int = H.hand_uid(st, p1, "parry")
	check(not GameRules.is_card_playable_in_play(st, st.players[p1], st.cards[parry_uid]), "Parry is not playable in own Play phase")
	check(not GameRules.has_play_option(st, st.players[p1]), "hand with only Parry has no play option")
	check(not GameRules.has_play_option(st, null), "null player has no play option")

	# Properties and always-playable actions.
	for def_id in ["armor", "focus", "fast_draw", "battle_cry", "jujutsu", "tea_ceremony", "daimyo", "breathing"]:
		H.set_hand(st, p1, [def_id])
		check(GameRules.has_play_option(st, st.players[p1]), "%s is playable" % def_id)

	# Weapons need at least one non-harmless target.
	H.set_hand(st, p1, ["bo"])
	check(not GameRules.has_play_option(st, st.players[p1]), "Weapon without targets (all others harmless) is not playable")
	H.set_hand(st, p2, ["armor"])
	check(GameRules.has_play_option(st, st.players[p1]), "Weapon with a non-harmless adjacent target is playable")
	H.set_hand(st, p1, ["bo", "bo"])
	st.players[p1].weapons_played = 1
	check(not GameRules.has_play_option(st, st.players[p1]), "Weapon over the per-turn limit is not playable")
	H.set_character(st, p1, Enums.CHAR_GOEMON)
	check(GameRules.has_play_option(st, st.players[p1]), "Goemon with limit 2 and 1 used still has a Weapon option")
	st.players[p1].weapons_played = 2
	check(not GameRules.has_play_option(st, st.players[p1]), "Goemon with limit 2 and 2 used has no Weapon option")
	H.set_character(st, p1, Enums.CHAR_GINCHIYO)
	st.players[p1].weapons_played = 0

	# Difficulty: Bō (difficulty 1) cannot reach a target with 2 Armor (difficulty 3).
	H.set_hand(st, p1, ["bo"])
	H.set_hand(st, p2, [])
	H.set_hand(st, p3, ["parry"])
	H.set_hand(st, p4, [])
	H.give_in_play(st, p3, "armor")
	H.give_in_play(st, p3, "armor")
	eq(GameRules.attack_difficulty(st, p1, p3), 3, "target + 2 Armor = difficulty 3 (harmless seats ignored)")
	check(not GameRules.has_play_option(st, st.players[p1]), "Bō cannot reach the difficulty 3 target")
	H.set_character(st, p1, Enums.CHAR_KOJIRO)
	check(GameRules.has_play_option(st, st.players[p1]), "Kojirō ignores Weapon difficulty")
	H.set_character(st, p1, Enums.CHAR_GINCHIYO)
	H.set_hand(st, p1, ["daikyu"])
	check(GameRules.has_play_option(st, st.players[p1]), "Daikyū (difficulty 4) can reach the same target")

	# Diversion / Geisha / Bushido on a clean state.
	var st2 = _neutral_state()
	_clear_hands(st2)
	check(not GameRules.has_play_option(st2, st2.players[p1]), "empty hand has no play option")

	H.set_hand(st2, p1, ["diversion"])
	check(not GameRules.has_play_option(st2, st2.players[p1]), "Diversion with no cards in other hands is not playable")
	H.set_hand(st2, p2, ["armor"])
	check(GameRules.has_play_option(st2, st2.players[p1]), "Diversion with a card in another hand is playable")
	H.set_hand(st2, p2, [])
	H.give_in_play(st2, p2, "armor")
	check(not GameRules.has_play_option(st2, st2.players[p1]), "Diversion ignores cards in play (no hand cards anywhere)")

	H.set_hand(st2, p1, ["geisha"])
	check(GameRules.has_play_option(st2, st2.players[p1]), "Geisha with a card in front of another player is playable")
	var st3 = _neutral_state()
	_clear_hands(st3)
	H.set_hand(st3, p1, ["geisha"])
	check(not GameRules.has_play_option(st3, st3.players[p1]), "Geisha with no other hand/in-play cards is not playable")
	H.set_hand(st3, p2, ["armor"])
	check(GameRules.has_play_option(st3, st3.players[p1]), "Geisha with a card in another hand is playable")

	# Bushido: only playable when no Bushido is in play.
	H.set_hand(st2, p1, ["bushido"])
	check(GameRules.has_play_option(st2, st2.players[p1]), "Bushido is playable when none is in play")
	H.give_in_play(st2, p2, "bushido")
	check(not GameRules.has_play_option(st2, st2.players[p1]), "Bushido is not playable when one is already in play")

	# Nobunaga ability counts as a play option while Resilience >= 2.
	var st4 = _neutral_state()
	_clear_hands(st4)
	H.set_character(st4, p1, Enums.CHAR_NOBUNAGA)
	H.set_hand(st4, p1, ["parry"])
	st4.players[p1].resilience = 2
	check(GameRules.has_play_option(st4, st4.players[p1]), "Nobunaga with Resilience 2 and only Parry can still use the ability")
	st4.players[p1].resilience = 1
	check(not GameRules.has_play_option(st4, st4.players[p1]), "Nobunaga with Resilience 1 and only Parry has no play option")


# =====================================================================================
# AUTO-PASS AT TURN START
# =====================================================================================

func test_auto_pass_at_turn_start() -> void:
	begin("auto-pass: players with only unplayable cards pass automatically at turn start")
	var st = _neutral_state()
	var p1: int = int(st.seat_order[0])
	var p2: int = int(st.seat_order[1])
	var p3: int = int(st.seat_order[2])
	var p4: int = int(st.seat_order[3])
	_clear_hands(st)
	H.set_hand(st, p1, ["armor"])
	# p2, p3, p4 each draw two Parry cards; p1 draws Armor + Parry and can act.
	_set_next_draws(st, ["parry", "parry", "parry", "parry", "parry", "parry", "armor", "parry"])
	H.make_active(st, p1)
	var turn0: int = st.turn.turn_number
	var res: Dictionary = H.act(st, p1, {"type": "end_turn"})
	ok(res, "p1 ends turn")
	eq(st.turn.active_player_id, p1, "chain went around and stopped at p1 (who can play Armor)")
	eq(st.turn.phase, Enums.PHASE_PLAY, "p1 is in the Play phase")
	eq(st.turn.turn_number, turn0 + 4, "four turns started")
	eq(st.pending, {}, "nothing pending")
	var evs: Array = res["events"]
	for pid in [p2, p3, p4]:
		check(_has_auto_pass(evs, int(pid)), "turn_auto_passed emitted for p%d" % int(pid))
		check(not H.find_event(evs, Events.TURN_ENDED, {"player_id": int(pid)}).is_empty(), "turn_ended emitted for p%d" % int(pid))
	check(not _has_auto_pass(evs, p1), "no auto-pass for p1 (has a playable card)")
	for pid in [p2, p3, p4]:
		eq(st.players[int(pid)].hand.size(), 2, "p%d kept the 2 drawn Parry cards" % int(pid))
		eq(H.count_def_in_hand(st, int(pid), "parry"), 2, "p%d hand is two Parry cards" % int(pid))
	eq(st.players[p1].hand.size(), 3, "p1 has Armor + 2 drawn cards")
	# The auto-pass events must follow the Play phase event of each skipped player.
	var idx_play_p2: int = -1
	var idx_pass_p2: int = -1
	for i in evs.size():
		var ev: Dictionary = evs[i]
		if str(ev.get("type", "")) == Events.PHASE_CHANGED and int(ev.get("player_id", -1)) == p2 and str(ev.get("phase", "")) == Enums.PHASE_PLAY:
			idx_play_p2 = i
		if str(ev.get("type", "")) == Events.TURN_AUTO_PASSED and int(ev.get("player_id", -1)) == p2 and idx_pass_p2 < 0:
			idx_pass_p2 = i
	check(idx_play_p2 >= 0 and idx_pass_p2 > idx_play_p2, "auto-pass happens after the Play phase starts")


# =====================================================================================
# AUTO-PASS AFTER THE LAST PLAYABLE CARD
# =====================================================================================

func test_auto_pass_after_last_card() -> void:
	# --- Property card as the last card in hand ---
	begin("auto-pass: playing the last playable card ends the turn immediately")
	var st = _neutral_state()
	var p1: int = int(st.seat_order[0])
	var p2: int = int(st.seat_order[1])
	_clear_hands(st)
	H.set_hand(st, p1, ["armor"])
	H.set_hand(st, p2, ["armor"])
	H.make_active(st, p1)
	var res: Dictionary = H.act(st, p1, {"type": "play_card", "card_uid": H.hand_uid(st, p1, "armor"), "target_id": p1})
	ok(res, "p1 plays the only card (Armor)")
	eq(st.players[p1].hand.size(), 0, "p1 hand is empty")
	check(not H.find_event(res["events"], Events.CARD_PLAYED, {"player_id": p1}).is_empty(), "card_played emitted")
	check(_has_auto_pass(res["events"], p1), "p1 auto-passed after playing the last card")
	eq(st.turn.active_player_id, p2, "p2 is now active")
	eq(st.turn.phase, Enums.PHASE_PLAY, "p2 in Play phase")
	check(not H.find_event(res["events"], Events.TURN_STARTED, {"player_id": p2}).is_empty(), "p2 turn started in the same action result")
	check(not H.find_event(res["events"], Events.TURN_ENDED, {"player_id": p1}).is_empty(), "p1 turn ended")

	# --- Weapon attack as the last card (immediate hit, no pending) ---
	var st2 = _neutral_state()
	p1 = int(st2.seat_order[0])
	p2 = int(st2.seat_order[1])
	_clear_hands(st2)
	H.set_hand(st2, p1, ["bo"])
	H.set_hand(st2, p2, ["armor"])
	H.make_active(st2, p1)
	res = H.act(st2, p1, {"type": "play_card", "card_uid": H.hand_uid(st2, p1, "bo"), "target_id": p2})
	ok(res, "p1 attacks p2 with the only card (Bō)")
	eq(st2.players[p2].resilience, 3, "p2 took 1 wound (Ginchiyo 4 -> 3)")
	eq(st2.pending, {}, "no pending after an immediate hit")
	check(_has_auto_pass(res["events"], p1), "p1 auto-passed after the attack")
	eq(st2.turn.active_player_id, p2, "turn passed to p2")
	eq(st2.turn.phase, Enums.PHASE_PLAY, "p2 in Play phase")

	# --- Only unplayable Parry left in hand -> the turn still ends ---
	var st3 = _neutral_state()
	p1 = int(st3.seat_order[0])
	p2 = int(st3.seat_order[1])
	_clear_hands(st3)
	H.set_hand(st3, p1, ["armor", "parry"])
	H.set_hand(st3, p2, ["armor"])
	H.make_active(st3, p1)
	res = H.act(st3, p1, {"type": "play_card", "card_uid": H.hand_uid(st3, p1, "armor"), "target_id": p1})
	ok(res, "p1 plays Armor, only Parry remains in hand")
	check(_has_auto_pass(res["events"], p1), "auto-pass when only Parry remains in hand")
	eq(st3.turn.active_player_id, p2, "turn passed to p2 (only Parry remained)")
	eq(st3.players[p1].hand.size(), 1, "p1 keeps the Parry card")

	# --- The turn stays with the player while another playable card remains ---
	var st4 = _neutral_state()
	p1 = int(st4.seat_order[0])
	p2 = int(st4.seat_order[1])
	_clear_hands(st4)
	H.set_hand(st4, p1, ["armor", "focus"])
	H.set_hand(st4, p2, ["armor"])
	H.make_active(st4, p1)
	res = H.act(st4, p1, {"type": "play_card", "card_uid": H.hand_uid(st4, p1, "armor"), "target_id": p1})
	ok(res, "p1 plays Armor, Focus remains in hand")
	check(not _has_auto_pass(res["events"], p1), "no auto-pass while Focus is still playable")
	eq(st4.turn.active_player_id, p1, "p1 keeps the turn")
	eq(st4.turn.phase, Enums.PHASE_PLAY, "p1 stays in Play phase")


func test_auto_pass_chain_through_several_players() -> void:
	begin("auto-pass: a chain of players with no actions skips everyone in one action result")
	var st = _neutral_state()
	var p1: int = int(st.seat_order[0])
	var p2: int = int(st.seat_order[1])
	var p3: int = int(st.seat_order[2])
	var p4: int = int(st.seat_order[3])
	_clear_hands(st)
	H.set_hand(st, p1, ["armor"])
	# p2, p3, p4 draw only Parry; p1 draws Armor + Parry when the turn comes back.
	_set_next_draws(st, ["parry", "parry", "parry", "parry", "parry", "parry", "armor", "parry"])
	H.make_active(st, p1)
	var turn0: int = st.turn.turn_number
	var res: Dictionary = H.act(st, p1, {"type": "play_card", "card_uid": H.hand_uid(st, p1, "armor"), "target_id": p1})
	ok(res, "p1 plays the only card")
	var evs: Array = res["events"]
	eq(H.count_events(evs, Events.TURN_AUTO_PASSED), 4, "four auto-passes in one chain (p1, p2, p3, p4)")
	for pid in [p1, p2, p3, p4]:
		check(_has_auto_pass(evs, int(pid)), "turn_auto_passed for p%d" % int(pid))
	eq(st.turn.active_player_id, p1, "turn returned to p1")
	eq(st.turn.phase, Enums.PHASE_PLAY, "p1 in Play phase")
	eq(st.turn.turn_number, turn0 + 4, "four new turns started")
	eq(st.players[p1].hand.size(), 2, "p1 drew 2 cards on the new turn")
	check(H.count_def_in_hand(st, p1, "armor") == 1, "p1 can act again (drew an Armor)")
	# Event order: p1 auto-pass before p2 turn started, ..., p4 auto-pass before p1 turn started.
	var idx_pass_p1: int = -1
	var idx_start_p2: int = -1
	var idx_pass_p4: int = -1
	var idx_start_p1: int = -1
	for i in evs.size():
		var ev: Dictionary = evs[i]
		var et: String = str(ev.get("type", ""))
		var pid: int = int(ev.get("player_id", -1))
		if et == Events.TURN_AUTO_PASSED and pid == p1 and idx_pass_p1 < 0:
			idx_pass_p1 = i
		if et == Events.TURN_STARTED and pid == p2 and idx_start_p2 < 0:
			idx_start_p2 = i
		if et == Events.TURN_AUTO_PASSED and pid == p4 and idx_pass_p4 < 0:
			idx_pass_p4 = i
		if et == Events.TURN_STARTED and pid == p1 and i > idx_pass_p4 and idx_pass_p4 >= 0:
			idx_start_p1 = i
	check(idx_pass_p1 >= 0 and idx_start_p2 > idx_pass_p1, "p1 auto-pass precedes p2 turn start")
	check(idx_start_p2 >= 0 and idx_pass_p4 > idx_start_p2, "p4 auto-pass follows p2 turn start")
	check(idx_pass_p4 >= 0 and idx_start_p1 > idx_pass_p4, "p4 auto-pass precedes p1 turn start")


# =====================================================================================
# HAND LIMIT -> DISCARD PHASE
# =====================================================================================

func test_auto_pass_over_hand_limit_enters_discard() -> void:
	begin("auto-pass: with more than 7 cards and no playable cards the turn goes to Discard")
	var st = _neutral_state()
	var p1: int = int(st.seat_order[0])
	var p2: int = int(st.seat_order[1])
	_clear_hands(st)
	H.set_hand(st, p2, ["armor"])
	# Hand: 1 playable Armor + 8 unplayable Parry cards = 9 cards.
	H.set_hand(st, p1, ["armor", "parry", "parry", "parry", "parry", "parry", "parry", "parry", "parry"])
	eq(st.players[p1].hand.size(), 9, "p1 starts with 9 cards")
	H.make_active(st, p1)
	var res: Dictionary = H.act(st, p1, {"type": "play_card", "card_uid": H.hand_uid(st, p1, "armor"), "target_id": p1})
	ok(res, "p1 plays Armor")
	var evs: Array = res["events"]
	check(_has_auto_pass(evs, p1), "turn_auto_passed for p1")
	eq(st.players[p1].hand.size(), 8, "8 Parry cards left in hand")
	eq(st.turn.active_player_id, p1, "p1 keeps the turn")
	eq(st.turn.phase, Enums.PHASE_DISCARD, "auto-pass sends an over-limit hand to the Discard phase")
	check(not H.find_event(evs, Events.PHASE_CHANGED, {"player_id": p1, "phase": Enums.PHASE_DISCARD}).is_empty(), "phase_changed discard emitted")
	check(H.find_event(evs, Events.TURN_ENDED, {"player_id": p1}).is_empty(), "turn is not finished yet")

	# The player still chooses which card to discard; at 7 cards the turn passes.
	var parry_uid: int = H.hand_uid(st, p1, "parry")
	res = H.act(st, p1, {"type": "discard_card", "card_uid": parry_uid})
	ok(res, "p1 discards one Parry (8 -> 7)")
	eq(st.players[p1].hand.size(), 7, "hand is 7")
	eq(st.turn.active_player_id, p2, "turn passed to p2")
	eq(st.turn.phase, Enums.PHASE_PLAY, "p2 in Play phase")
	check(not _has_auto_pass(res["events"], p1), "no second auto-pass after the hand is fixed")
	check(not H.find_event(res["events"], Events.TURN_ENDED, {"player_id": p1}).is_empty(), "p1 turn ended after discarding")


# =====================================================================================
# NOBUNAGA ABILITY KEEPS THE TURN
# =====================================================================================

func test_auto_pass_respects_nobunaga_ability() -> void:
	begin("auto-pass: Nobunaga's ability keeps the turn while Resilience >= 2")
	var st = _neutral_state()
	var p1: int = int(st.seat_order[0])
	var p2: int = int(st.seat_order[1])
	_clear_hands(st)
	H.set_character(st, p1, Enums.CHAR_NOBUNAGA)
	H.set_hand(st, p1, ["armor"])
	H.set_hand(st, p2, ["armor"])
	H.make_active(st, p1)
	_set_next_draws(st, ["parry", "parry", "parry", "parry"])
	var res: Dictionary = H.act(st, p1, {"type": "play_card", "card_uid": H.hand_uid(st, p1, "armor"), "target_id": p1})
	ok(res, "Nobunaga plays the only card")
	eq(st.players[p1].resilience, 5, "Nobunaga has Resilience 5")
	check(not _has_auto_pass(res["events"], p1), "no auto-pass: the ability is still usable")
	eq(st.turn.active_player_id, p1, "Nobunaga keeps the turn")
	eq(st.turn.phase, Enums.PHASE_PLAY, "still in Play phase")
	eq(st.players[p1].hand.size(), 0, "hand is empty")

	# First ability use: 5 -> 4, draws Parry (still Resilience >= 2 -> keeps the turn).
	res = H.act(st, p1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW})
	ok(res, "Nobunaga uses the ability (5 -> 4)")
	eq(st.players[p1].resilience, 4, "Resilience 4")
	eq(H.count_def_in_hand(st, p1, "parry"), 1, "drew one card (Parry)")
	check(not _has_auto_pass(res["events"], p1), "no auto-pass: Resilience still >= 2")
	eq(st.turn.active_player_id, p1, "Nobunaga still active")

	# Second ability use: 4 -> 3, draws Parry (still keeps the turn).
	res = H.act(st, p1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW})
	ok(res, "Nobunaga uses the ability (4 -> 3)")
	eq(st.players[p1].resilience, 3, "Resilience 3")
	check(not _has_auto_pass(res["events"], p1), "no auto-pass at Resilience 3")
	eq(st.turn.active_player_id, p1, "Nobunaga still active at 3")

	# Third ability use: 3 -> 2, draws Parry (ability is still available at Resilience 2).
	res = H.act(st, p1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW})
	ok(res, "Nobunaga uses the ability (3 -> 2)")
	eq(st.players[p1].resilience, 2, "Resilience 2")
	check(not _has_auto_pass(res["events"], p1), "no auto-pass at Resilience 2 (ability still available)")
	eq(st.turn.active_player_id, p1, "Nobunaga still active at 2")

	# Fourth ability use: 2 -> 1, draws Parry; now Resilience < 2 and only Parry is in hand -> auto-pass.
	res = H.act(st, p1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW})
	ok(res, "Nobunaga uses the ability (2 -> 1)")
	eq(st.players[p1].resilience, 1, "Resilience 1")
	eq(H.count_def_in_hand(st, p1, "parry"), 4, "four Parry cards drawn")
	check(_has_auto_pass(res["events"], p1), "turn_auto_passed once Resilience drops to 1")
	eq(st.turn.active_player_id, p2, "turn passed to p2")
	eq(st.turn.phase, Enums.PHASE_PLAY, "p2 in Play phase")
	check(not H.find_event(res["events"], Events.TURN_ENDED, {"player_id": p1}).is_empty(), "p1 turn ended")

	# Ability is rejected at Resilience 1 (the auto-pass does not change this rule).
	var st2 = _neutral_state()
	p1 = int(st2.seat_order[0])
	p2 = int(st2.seat_order[1])
	_clear_hands(st2)
	H.set_character(st2, p1, Enums.CHAR_NOBUNAGA)
	H.set_hand(st2, p1, ["parry"])
	st2.players[p1].resilience = 1
	H.make_active(st2, p1)
	var bad: Dictionary = H.act(st2, p1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW})
	fail(bad, NP.ERR_ABILITY_UNAVAILABLE, "ability rejected at Resilience 1")


# =====================================================================================
# RESPONSES (PARRY / GROUP)
# =====================================================================================

func test_no_auto_pass_while_pending() -> void:
	begin("auto-pass: no auto-pass while a response is pending")
	var st = _neutral_state()
	var p1: int = int(st.seat_order[0])
	var p2: int = int(st.seat_order[1])
	_clear_hands(st)
	H.set_hand(st, p1, ["bo"])
	H.set_hand(st, p2, ["parry"])
	H.make_active(st, p1)
	var res: Dictionary = H.act(st, p1, {"type": "play_card", "card_uid": H.hand_uid(st, p1, "bo"), "target_id": p2})
	ok(res, "p1 attacks p2 (who holds Parry)")
	eq(str(st.pending.get("type", "")), Enums.PENDING_PARRY, "pending parry created")
	eq(st.players[p1].hand.size(), 0, "p1 has no cards left")
	check(not _has_auto_pass(res["events"], p1), "no auto-pass while waiting for p2's Parry decision")
	eq(st.turn.active_player_id, p1, "p1 is still the active player")
	eq(st.turn.phase, Enums.PHASE_PLAY, "still in Play phase")


func test_auto_pass_after_parry_response() -> void:
	# --- Decline: attack lands, attacker has no cards -> auto-pass ---
	begin("auto-pass: triggers after the attacker's last attack is answered")
	var st = _neutral_state()
	var p1: int = int(st.seat_order[0])
	var p2: int = int(st.seat_order[1])
	_clear_hands(st)
	H.set_hand(st, p1, ["bo"])
	H.set_hand(st, p2, ["parry"])
	_set_next_draws(st, ["armor", "parry"])
	H.make_active(st, p1)
	var res: Dictionary = H.act(st, p1, {"type": "play_card", "card_uid": H.hand_uid(st, p1, "bo"), "target_id": p2})
	ok(res, "p1 attacks p2")
	eq(str(st.pending.get("type", "")), Enums.PENDING_PARRY, "pending parry")
	res = H.act(st, p2, {"type": "respond", "decision": Enums.DECISION_DECLINE})
	ok(res, "p2 declines to parry")
	eq(st.pending, {}, "pending cleared")
	eq(st.players[p2].resilience, 3, "p2 took 1 wound")
	check(not H.find_event(res["events"], Events.ATTACK_RESOLVED, {"parried": false}).is_empty(), "attack resolved as a hit")
	check(_has_auto_pass(res["events"], p1), "p1 auto-passed after the attack resolved")
	eq(st.turn.active_player_id, p2, "turn passed to p2")
	eq(st.turn.phase, Enums.PHASE_PLAY, "p2 in Play phase")
	check(not H.find_event(res["events"], Events.TURN_STARTED, {"player_id": p2}).is_empty(), "p2 turn started in the same result")

	# --- Parry: attack is parried, attacker has no cards -> auto-pass ---
	st = _neutral_state()
	p1 = int(st.seat_order[0])
	p2 = int(st.seat_order[1])
	_clear_hands(st)
	H.set_hand(st, p1, ["bo"])
	H.set_hand(st, p2, ["parry"])
	H.set_hand(st, int(st.seat_order[2]), ["armor"])
	H.set_hand(st, int(st.seat_order[3]), ["armor"])
	_set_next_draws(st, ["armor", "parry"])
	H.make_active(st, p1)
	res = H.act(st, p1, {"type": "play_card", "card_uid": H.hand_uid(st, p1, "bo"), "target_id": p2})
	ok(res, "p1 attacks p2 (second scenario)")
	res = H.act(st, p2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": H.hand_uid(st, p2, "parry")})
	ok(res, "p2 parries")
	eq(st.pending, {}, "pending cleared after Parry")
	eq(st.players[p2].resilience, 4, "p2 took no wound")
	check(not H.find_event(res["events"], Events.PARRY_PLAYED, {"player_id": p2}).is_empty(), "parry_played emitted")
	check(_has_auto_pass(res["events"], p1), "p1 auto-passed after the parry")
	eq(st.turn.active_player_id, p2, "turn passed to p2")
	eq(st.turn.phase, Enums.PHASE_PLAY, "p2 in Play phase")
	# p3/p4 still had playable Armor cards, so p2 must be the one stopping the chain.
	eq(st.turn.turn_number, 2, "only p2's turn started (p3/p4 were not skipped)")


func test_auto_pass_after_group_response() -> void:
	# --- Battle Cry ---
	begin("auto-pass: triggers after the last Battle Cry / Jujutsu response")
	var st = _neutral_state()
	var p1: int = int(st.seat_order[0])
	var p2: int = int(st.seat_order[1])
	var p3: int = int(st.seat_order[2])
	var p4: int = int(st.seat_order[3])
	_clear_hands(st)
	H.set_hand(st, p1, ["battle_cry"])
	H.set_hand(st, p2, ["armor"])
	H.set_hand(st, p3, ["armor"])
	H.set_hand(st, p4, ["armor"])
	_set_next_draws(st, ["parry", "parry"])
	H.make_active(st, p1)
	var res: Dictionary = H.act(st, p1, {"type": "play_card", "card_uid": H.hand_uid(st, p1, "battle_cry"), "target_id": -1})
	ok(res, "p1 plays Battle Cry as the last card")
	eq(str(st.pending.get("type", "")), Enums.PENDING_BATTLE_CRY, "pending battle_cry")
	check(not _has_auto_pass(res["events"], p1), "no auto-pass before the responses")
	res = H.act(st, p2, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND})
	ok(res, "p2 takes a wound")
	check(not _has_auto_pass(res["events"], p1), "no auto-pass while p3/p4 still have to respond")
	eq(int(st.pending.get("actor_id", -1)), p3, "pending actor moved to p3")
	res = H.act(st, p3, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND})
	ok(res, "p3 takes a wound")
	check(not _has_auto_pass(res["events"], p1), "no auto-pass while p4 still has to respond")
	eq(int(st.pending.get("actor_id", -1)), p4, "pending actor moved to p4")
	res = H.act(st, p4, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND})
	ok(res, "p4 takes a wound (last response)")
	eq(st.pending, {}, "pending cleared")
	for pid in [p2, p3, p4]:
		eq(st.players[int(pid)].resilience, 3, "p%d took 1 wound" % int(pid))
	check(_has_auto_pass(res["events"], p1), "p1 auto-passed after the last response")
	eq(st.turn.active_player_id, p2, "turn passed to p2")
	eq(st.turn.phase, Enums.PHASE_PLAY, "p2 in Play phase")

	# --- Jujutsu: free the chain via discard_wound when the actor is skipped ---
	st = _neutral_state()
	p1 = int(st.seat_order[0])
	p2 = int(st.seat_order[1])
	p3 = int(st.seat_order[2])
	p4 = int(st.seat_order[3])
	_clear_hands(st)
	H.set_hand(st, p1, ["jujutsu"])
	H.set_hand(st, p2, ["bo"])
	H.set_hand(st, p3, ["armor"])
	H.set_hand(st, p4, ["armor"])
	_set_next_draws(st, ["parry", "armor"])
	H.make_active(st, p1)
	res = H.act(st, p1, {"type": "play_card", "card_uid": H.hand_uid(st, p1, "jujutsu"), "target_id": -1})
	ok(res, "p1 plays Jujutsu as the last card")
	eq(str(st.pending.get("type", "")), Enums.PENDING_JUJUTSU, "pending jujutsu")
	res = H.act(st, p2, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": H.hand_uid(st, p2, "bo")})
	ok(res, "p2 discards a Weapon")
	eq(st.players[p2].hand.size(), 0, "p2 hand is empty")
	eq(int(st.pending.get("actor_id", -1)), p3, "pending actor moved to p3")
	res = H.act(st, p3, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND})
	ok(res, "p3 takes a wound")
	res = H.act(st, p4, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND})
	ok(res, "p4 takes a wound (last response)")
	eq(st.pending, {}, "pending cleared")
	eq(st.players[p2].resilience, 4, "p2 took no wound")
	eq(st.players[p3].resilience, 3, "p3 took 1 wound")
	eq(st.players[p4].resilience, 3, "p4 took 1 wound")
	check(_has_auto_pass(res["events"], p1), "p1 auto-passed after the last Jujutsu response")
	eq(st.turn.active_player_id, p2, "turn passed to p2")
	eq(st.turn.phase, Enums.PHASE_PLAY, "p2 in Play phase")
	check(H.count_def_in_hand(st, p2, "armor") == 1, "p2 drew cards for the new turn")
