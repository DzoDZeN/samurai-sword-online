extends "res://tests/unit/test_framework.gd"

const H = preload("res://tests/unit/test_helpers.gd")
const GameEngine = preload("res://scripts/game/rules/game_engine.gd")
const GameRules = preload("res://scripts/game/rules/game_rules.gd")
const Enums = preload("res://scripts/shared/enums/game_enums.gd")
const Events = preload("res://scripts/shared/events/game_events.gd")
const NP = preload("res://scripts/network/network_protocol.gd")

const ROLES_3 := [Enums.ROLE_SHOGUN, [Enums.ROLE_NINJA, 3], [Enums.ROLE_NINJA, 1]]
const ROLES_4 := [Enums.ROLE_SHOGUN, Enums.ROLE_SAMURAI, [Enums.ROLE_NINJA, 3], [Enums.ROLE_NINJA, 1]]


func run_all() -> void:
	test_armor()
	test_focus()
	test_fast_draw()
	test_property_placement_rules()
	test_bushido_placement()
	test_bushido_non_weapon_flip_passes_left()
	test_bushido_weapon_flip_discard_weapon()
	test_bushido_weapon_flip_lose_honor()
	test_bushido_three_player_shogun()
	test_bushido_lose_honor_ends_game()
	test_bushido_empty_deck_and_discard()
	test_bushido_flip_reshuffles()
	test_bushido_only_on_owners_turn()
	test_bushido_pending_validation()


func _state(n: int = 4, seed_value: int = 51):
	var st = H.start_state(n, seed_value)
	if n == 3:
		H.set_roles(st, ROLES_3)
		# starting Honor from the setup for the assigned roles (p1 Shogun, p2-p3 Ninja)
		st.players[1].honor = 6
		st.players[2].honor = 3
		st.players[3].honor = 3
	elif n == 4:
		H.set_roles(st, ROLES_4)
		st.players[1].honor = 5
		st.players[2].honor = 3
		st.players[3].honor = 3
		st.players[4].honor = 3
	H.set_all_characters(st, Enums.CHAR_NOBUNAGA)
	return st


func _hand_with(st, def_id: String) -> void:
	for p in st.seat_order:
		H.set_hand(st, int(p), [def_id])


func _events_types(events: Array) -> Array:
	return H.event_types(events)


func test_armor() -> void:
	begin("properties: Armor is placed in front of self and raises attack difficulty")
	var st = _state(4)
	H.make_active(st, 1)
	H.set_hand(st, 1, ["armor", "bo"])
	var armor_uid: int = H.hand_uid(st, 1, "armor")
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": armor_uid})
	ok(res, "play Armor without explicit target")
	eq(st.players[1].in_play, [armor_uid], "Armor is in front of player 1")
	eq(st.players[1].hand.size(), 1, "Armor left the hand")
	eq(st.discard.size(), 0, "properties are not discarded")
	eq(_events_types(res["events"]), [Events.CARD_PLAYED], "card_played event")
	var cp: Dictionary = res["events"][0]
	eq(int(cp.get("target_id", -1)), 1, "card_played.target_id = owner for own property")
	eq(str(cp.get("card", {}).get("def", "")), "armor", "card_played.card.def = armor")

	# Explicit own target is accepted too
	H.set_hand(st, 1, ["armor"])
	var armor2: int = H.hand_uid(st, 1, "armor")
	res = H.act(st, 1, {"type": "play_card", "card_uid": armor2, "target_id": 1})
	ok(res, "play second Armor with target_id = self")
	eq(st.players[1].in_play.size(), 2, "two Armors in front of player 1")
	eq(GameRules.attack_difficulty(st, 2, 1), 3, "adjacent attack on 2 Armor = 1 + 2 = 3")
	eq(GameRules.attack_difficulty(st, 3, 1), 4, "opposite attack on 2 Armor = 2 + 2 = 4")
	eq(GameRules.attack_difficulty(st, 1, 3), 2, "attacker's own Armor does not matter")

	# Armor cannot be placed in front of someone else
	H.set_hand(st, 1, ["armor"])
	var armor3: int = H.hand_uid(st, 1, "armor")
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var bad: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": armor3, "target_id": 2})
	fail(bad, NP.ERR_INVALID_TARGET, "Armor cannot target another player")
	fail(H.act(st, 1, {"type": "play_card", "card_uid": armor3, "target_id": 99}), NP.ERR_INVALID_TARGET, "Armor target must exist")
	eq(H.fingerprint(st), fp, "rejected property plays do not mutate the state")
	eq(st.revision, rev, "rejected property plays do not bump revision")


func test_focus() -> void:
	begin("properties: Focus adds one Weapon play per turn")
	var st = _state(4)
	_hand_with(st, "armor")
	H.make_active(st, 1)
	H.set_hand(st, 1, ["focus", "bo", "bo", "bo"])
	eq(GameRules.weapons_limit(st, st.players[1]), 1, "base limit = 1")
	var focus_uid: int = H.hand_uid(st, 1, "focus")
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": focus_uid})
	ok(res, "play Focus")
	eq(st.players[1].in_play, [focus_uid], "Focus is in play")
	eq(GameRules.weapons_limit(st, st.players[1]), 2, "one Focus -> 2 Weapon plays")
	eq(int(res["events"][0].get("target_id", -1)), 1, "card_played.target_id = owner")

	# Play two weapons
	res = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	ok(res, "first Weapon with 1 Focus")
	eq(st.players[1].weapons_played, 1, "weapons_played = 1")
	res = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	ok(res, "second Weapon with 1 Focus")
	eq(st.players[1].weapons_played, 2, "weapons_played = 2")
	eq(st.players[2].resilience, 3, "target took 2 wounds from two Bō")
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var third: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	fail(third, NP.ERR_WEAPON_LIMIT_REACHED, "third Weapon rejected with 1 Focus")
	eq(H.fingerprint(st), fp, "rejected third Weapon did not mutate the state")
	eq(st.revision, rev, "rejected third Weapon did not bump revision")

	# Two Focus -> 3 Weapon plays
	H.give_in_play(st, 1, "focus")
	eq(GameRules.weapons_limit(st, st.players[1]), 3, "two Focus -> 3 Weapon plays")
	res = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	ok(res, "third Weapon allowed with two Focus")
	eq(st.players[2].resilience, 2, "target 5 -> 2")

	# Focus in hand does not count
	var st2 = _state(4)
	_hand_with(st2, "bo")
	H.set_hand(st2, 1, ["focus", "focus"])
	eq(GameRules.weapons_limit(st2, st2.players[1]), 1, "Focus in hand does not raise the limit")


func test_fast_draw() -> void:
	begin("properties: Fast Draw adds +1 wound per card to Weapon hits only")
	var st = _state(4)
	_hand_with(st, "bo")
	H.make_active(st, 1)
	H.set_hand(st, 1, ["fast_draw", "bo"])
	var fd_uid: int = H.hand_uid(st, 1, "fast_draw")
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": fd_uid})
	ok(res, "play Fast Draw")
	eq(st.players[1].in_play, [fd_uid], "Fast Draw in play")

	# Bō 1 + 1 = 2 wounds
	res = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	ok(res, "Bō with 1 Fast Draw")
	var ar: Dictionary = H.find_event(res["events"], Events.ATTACK_RESOLVED, {"attacker_id": 1, "target_id": 2})
	eq(int(ar.get("wounds", 0)), 2, "attack_resolved.wounds = 2 (1 + 1 Fast Draw)")
	eq(int(ar.get("rp_lost", 0)), 2, "attack_resolved.rp_lost = 2")
	eq(st.players[2].resilience, 3, "target 5 -> 3")

	# Two Fast Draw + Nodachi 3 = 5 wounds (capped by resilience 5 -> 0)
	var st2 = _state(4)
	_hand_with(st2, "bo")
	H.make_active(st2, 1)
	H.set_hand(st2, 1, ["nodachi"])
	H.give_in_play(st2, 1, "fast_draw")
	H.give_in_play(st2, 1, "fast_draw")
	res = H.act(st2, 1, {"type": "play_card", "card_uid": H.hand_uid(st2, 1, "nodachi"), "target_id": 2})
	ok(res, "Nodachi with 2 Fast Draw")
	ar = H.find_event(res["events"], Events.ATTACK_RESOLVED, {"attacker_id": 1, "target_id": 2})
	eq(int(ar.get("wounds", 0)), 5, "attack_resolved.wounds = 5 (3 + 2 Fast Draw)")
	eq(int(ar.get("rp_lost", 0)), 5, "full 5 resilience lost")
	var wd: Dictionary = H.find_event(res["events"], Events.WOUNDS_DEALT, {"target_id": 2})
	eq(int(wd.get("wounds", 0)), 5, "wounds_dealt.wounds = 5")
	eq(int(wd.get("rp_left", -1)), 0, "rp_left = 0")
	check(not H.find_event(res["events"], Events.PLAYER_DEFEATED, {"player_id": 2}).is_empty(), "target defeated")

	# Non-Weapon damage is not modified: Battle Cry still deals 1
	var st3 = _state(4)
	_hand_with(st3, "bo")
	H.make_active(st3, 1)
	H.set_hand(st3, 1, ["battle_cry"])
	H.give_in_play(st3, 1, "fast_draw")
	H.act(st3, 1, {"type": "play_card", "card_uid": H.hand_uid(st3, 1, "battle_cry")})
	check(not st3.pending.is_empty(), "Battle Cry pending created")
	var target_id: int = int(st3.pending.get("actor_id", -1))
	var resp: Dictionary = H.act(st3, target_id, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND})
	ok(resp, "take Battle Cry wound")
	var wd2: Dictionary = H.find_event(resp["events"], Events.WOUNDS_DEALT, {"target_id": target_id})
	eq(int(wd2.get("wounds", 0)), 1, "Fast Draw does not affect Battle Cry (1 wound)")
	eq(str(wd2.get("source_type", "")), Events.SOURCE_BATTLE_CRY, "source_type battle_cry")


func test_property_placement_rules() -> void:
	begin("properties: play validation (wrong owner, parry cannot be played actively)")
	var st = _state(4)
	H.make_active(st, 1)
	H.set_hand(st, 1, ["parry"])
	H.set_hand(st, 2, ["bo"])
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var r: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "parry")})
	fail(r, NP.ERR_PARRY_NOT_ACTIVE, "Parry cannot be played in own turn")
	r = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 2, "bo")})
	fail(r, NP.ERR_CARD_NOT_IN_HAND, "cannot play a card that is not in your hand")
	r = H.act(st, 2, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "parry")})
	fail(r, NP.ERR_NOT_YOUR_TURN, "non-active player cannot play cards")
	r = H.act(st, 1, {"type": "play_card", "card_uid": 999999})
	fail(r, NP.ERR_CARD_NOT_IN_HAND, "unknown card_uid")
	eq(H.fingerprint(st), fp, "rejected plays do not mutate the state")
	eq(st.revision, rev, "rejected plays do not bump revision")

	# Wrong owner for a property: the active player cannot play a card lying in another hand
	H.set_hand(st, 1, ["focus"])
	H.make_active(st, 1)
	fp = H.fingerprint(st)
	r = H.act(st, 1, {"type": "play_card", "card_uid": -5})
	fail(r, NP.ERR_CARD_NOT_IN_HAND, "negative card_uid rejected")
	eq(H.fingerprint(st), fp, "rejected play does not mutate")


func test_bushido_placement() -> void:
	begin("bushido: can be placed in front of any player (including self and harmless), only one in play")
	var st = _state(4)
	H.make_active(st, 1)
	st.players[2].resilience = 0  # harmless by resilience
	H.set_hand(st, 1, ["bushido", "bushido", "bo"])
	var b1: int = H.hand_uid(st, 1, "bushido")
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": b1, "target_id": 2})
	ok(res, "Bushido in front of a harmless player")
	eq(st.players[2].in_play, [b1], "Bushido placed in front of player 2")
	eq(int(res["events"][0].get("target_id", -1)), 2, "card_played.target_id = 2")
	eq(GameRules.find_bushido(st), {"owner_id": 2, "uid": b1}, "find_bushido reports owner and uid")

	# Target validation happens before placement (fresh state without a Bushido in play)
	var st0 = _state(4)
	H.make_active(st0, 1)
	H.set_hand(st0, 1, ["bushido", "bo"])
	var bad_b: int = H.hand_uid(st0, 1, "bushido")
	var fp0: String = H.fingerprint(st0)
	var rev0: int = st0.revision
	var r0: Dictionary = H.act(st0, 1, {"type": "play_card", "card_uid": bad_b, "target_id": -1})
	fail(r0, NP.ERR_INVALID_TARGET, "Bushido requires a target player")
	r0 = H.act(st0, 1, {"type": "play_card", "card_uid": bad_b, "target_id": 99})
	fail(r0, NP.ERR_INVALID_TARGET, "Bushido target must exist")
	eq(H.fingerprint(st0), fp0, "rejected Bushido targets do not mutate the state")
	eq(st0.revision, rev0, "rejected Bushido targets do not bump revision")

	# Second Bushido anywhere is rejected
	var b2: int = H.hand_uid(st, 1, "bushido")
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var r: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": b2, "target_id": 1})
	fail(r, NP.ERR_BUSHIDO_ALREADY_IN_PLAY, "second Bushido rejected (before target validation)")
	eq(H.fingerprint(st), fp, "rejected second Bushido does not mutate the state")
	eq(st.revision, rev, "rejected second Bushido does not bump revision")

	# Bushido can be placed before self (but only once per game and there is one in play already)
	var st2 = _state(4)
	H.make_active(st2, 1)
	H.set_hand(st2, 1, ["bushido", "bo"])
	var b3: int = H.hand_uid(st2, 1, "bushido")
	res = H.act(st2, 1, {"type": "play_card", "card_uid": b3, "target_id": 1})
	ok(res, "Bushido in front of self")
	eq(st2.players[1].in_play, [b3], "Bushido in own in_play")
	eq(GameRules.find_bushido(st2), {"owner_id": 1, "uid": b3}, "find_bushido owner 1")
	check(GameRules.find_bushido(st2).size() == 2, "find_bushido has owner_id and uid")
	eq(GameRules.find_bushido(_state(4)), {}, "no Bushido -> empty dictionary")


func test_bushido_non_weapon_flip_passes_left() -> void:
	begin("bushido: non-Weapon flip is discarded and Bushido passes to the player on the left")
	var st = _state(4)
	var bush_uid: int = H.give_in_play(st, 2, "bushido")
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.deck_top(st, "parry")
	var flip_uid: int = int(st.deck.cards[st.deck.size() - 1])
	var deck_before: int = st.deck.size()
	var honor_before: int = st.players[2].honor
	var r: Dictionary = H.prepare_turn_start(st, 2)
	ok(r, "turn passes to player 2 and Bushido resolves")
	eq(st.pending, {}, "no pending for a non-Weapon flip")
	eq(st.turn.active_player_id, 2, "player 2 is active")
	eq(st.turn.phase, Enums.PHASE_PLAY, "turn continues to Draw -> Play")
	eq(st.players[2].hand.size(), 3, "player 2 drew 2 cards (1 kept + 2)")
	eq(st.players[2].in_play, [], "Bushido left player 2")
	eq(st.players[3].in_play, [bush_uid], "Bushido passed to player 3 (left)")
	check(st.discard.has(flip_uid), "flipped card is in the discard pile")
	eq(st.deck.size(), deck_before - 1 - 2, "flipped 1 + drew 2 from the deck")
	eq(st.players[2].honor, honor_before, "no Honor lost")
	eq(H.GameRules.find_bushido(st), {"owner_id": 3, "uid": bush_uid}, "Bushido is now in front of player 3")
	var evs: Array = r["events"]
	eq(_events_types(evs), [
		Events.TURN_ENDED, Events.TURN_STARTED, Events.PHASE_CHANGED,
		Events.BUSHIDO_FLIPPED, Events.BUSHIDO_PASSED,
		Events.PHASE_CHANGED, Events.CARD_DRAWN, Events.PHASE_CHANGED,
	], "event sequence for non-Weapon flip")
	eq(str(evs[2].get("phase", "")), Enums.PHASE_RECOVER, "first phase_changed is recover")
	eq(int(evs[2].get("player_id", -1)), 2, "recover phase for player 2")
	var flipped: Dictionary = evs[3]
	eq(int(flipped.get("player_id", -1)), 2, "bushido_flipped.player_id")
	eq(str(flipped.get("card", {}).get("def", "")), "parry", "bushido_flipped.card.def = parry")
	eq(int(flipped.get("card", {}).get("uid", -1)), flip_uid, "bushido_flipped.card.uid")
	var passed: Dictionary = evs[4]
	eq(int(passed.get("from_id", -1)), 2, "bushido_passed.from_id")
	eq(int(passed.get("to_id", -1)), 3, "bushido_passed.to_id")
	eq(str(evs[7].get("phase", "")), Enums.PHASE_PLAY, "final phase is play")
	check(H.find_event(evs, Events.HONOR_LOST).is_empty(), "no honor_lost")
	check(H.find_event(evs, Events.CARD_DISCARDED).is_empty(), "flip does not emit card_discarded")


func test_bushido_weapon_flip_discard_weapon() -> void:
	begin("bushido: Weapon flip requires discarding a Weapon (passes left) or losing Honor")
	var st = _state(4)
	var bush_uid: int = H.give_in_play(st, 2, "bushido")
	H.set_hand(st, 2, ["bo", "parry"])
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.deck_top(st, "nodachi")
	var flip_uid: int = int(st.deck.cards[st.deck.size() - 1])
	var bo_uid: int = H.hand_uid(st, 2, "bo")
	var parry_uid: int = H.hand_uid(st, 2, "parry")
	var honor_before: int = st.players[2].honor
	var r: Dictionary = H.prepare_turn_start(st, 2)
	ok(r, "turn starts and pauses on Bushido pending")
	eq(st.pending.get("type", ""), Enums.PENDING_BUSHIDO, "pending bushido")
	eq(int(st.pending.get("actor_id", -1)), 2, "owner is the pending actor")
	eq(st.pending.get("ctx", {}), {
		"player_id": 2, "bushido_uid": bush_uid, "flipped_uid": flip_uid, "flipped_def": "nodachi",
	}, "pending ctx")
	eq(st.turn.phase, Enums.PHASE_RECOVER, "turn paused at the end of Recover")
	eq(_events_types(r["events"]), [
		Events.TURN_ENDED, Events.TURN_STARTED, Events.PHASE_CHANGED, Events.BUSHIDO_FLIPPED,
	], "events before the owner's decision")
	eq(str(r["events"][3].get("card", {}).get("def", "")), "nodachi", "flipped card reported")
	check(st.discard.has(flip_uid), "flipped Weapon already discarded")
	eq(GameEngine.get_pending_options(st, 2), [Enums.DECISION_DISCARD_WEAPON, Enums.DECISION_LOSE_HONOR], "owner options")
	eq(GameEngine.get_pending_options(st, 3), [], "other players have no options")

	# Rejections do not mutate anything
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	fail(H.act(st, 2, {"type": "end_turn"}), NP.ERR_PENDING_RESPONSE, "cannot end turn while Bushido pending")
	fail(H.act(st, 3, {"type": "respond", "decision": Enums.DECISION_LOSE_HONOR}), NP.ERR_NOT_PENDING_ACTOR, "only the owner answers")
	fail(H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND}), NP.ERR_INVALID_DECISION, "take_wound is not a Bushido option")
	fail(H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_DECLINE}), NP.ERR_INVALID_DECISION, "decline is not a Bushido option")
	fail(H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": parry_uid}), NP.ERR_INVALID_DECISION, "only a Weapon can be discarded")
	fail(H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": 999999}), NP.ERR_CARD_NOT_IN_HAND, "unknown card for discard_weapon")
	fail(H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON}), NP.ERR_CARD_NOT_IN_HAND, "missing card_uid for discard_weapon")
	fail(H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": flip_uid}), NP.ERR_CARD_NOT_IN_HAND, "flipped card is not in hand")
	eq(H.fingerprint(st), fp, "rejected Bushido responses do not mutate the state")
	eq(st.revision, rev, "rejected Bushido responses do not bump revision")

	# Discard a Weapon -> pass left -> continue with Draw phase
	var resp: Dictionary = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": bo_uid})
	ok(resp, "discard Bō to pass Bushido")
	eq(st.pending, {}, "pending cleared")
	eq(st.turn.phase, Enums.PHASE_PLAY, "turn reaches Play phase")
	eq(st.players[2].hand.size(), 3, "kept Parry + drew 2")
	check(not st.players[2].hand.has(bo_uid), "Bō left the hand")
	check(st.players[2].hand.has(parry_uid), "Parry kept")
	check(st.discard.has(bo_uid), "discarded Bō is in the discard pile")
	check(st.discard.has(flip_uid), "flipped card is in the discard pile")
	check(not st.discard.has(bush_uid), "Bushido was passed, not discarded")
	eq(st.players[3].in_play, [bush_uid], "Bushido passed to player 3")
	eq(st.players[2].in_play, [], "Bushido left player 2")
	eq(st.players[2].honor, honor_before, "no Honor lost")
	eq(_events_types(resp["events"]), [
		Events.CARD_DISCARDED, Events.BUSHIDO_PASSED,
		Events.PHASE_CHANGED, Events.CARD_DRAWN, Events.PHASE_CHANGED,
	], "event sequence after discard_weapon")
	var cd: Dictionary = resp["events"][0]
	eq(int(cd.get("player_id", -1)), 2, "card_discarded.player_id")
	eq(str(cd.get("card", {}).get("def", "")), "bo", "card_discarded.card.def")
	eq(str(cd.get("reason", "")), Events.DISCARD_BUSHIDO, "card_discarded.reason = bushido")
	var passed: Dictionary = resp["events"][1]
	eq(int(passed.get("from_id", -1)), 2, "bushido_passed.from_id")
	eq(int(passed.get("to_id", -1)), 3, "bushido_passed.to_id")


func test_bushido_weapon_flip_lose_honor() -> void:
	begin("bushido: losing 1 Honor discards Bushido instead of passing it")
	var st = _state(4)
	var bush_uid: int = H.give_in_play(st, 2, "bushido")
	H.set_hand(st, 2, ["parry"])
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.deck_top(st, "wakizashi")
	var flip_uid: int = int(st.deck.cards[st.deck.size() - 1])
	var honor_before: int = st.players[2].honor
	var r: Dictionary = H.prepare_turn_start(st, 2)
	ok(r, "turn starts with Bushido pending")
	eq(st.pending.get("type", ""), Enums.PENDING_BUSHIDO, "pending bushido")
	eq(GameEngine.get_pending_options(st, 2), [Enums.DECISION_LOSE_HONOR], "no Weapon in hand -> only lose_honor")
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	fail(H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": H.hand_uid(st, 2, "parry")}), NP.ERR_INVALID_DECISION, "cannot discard a non-Weapon with discard_weapon when no Weapon in hand")
	eq(H.fingerprint(st), fp, "rejected response did not mutate")
	eq(st.revision, rev, "rejected response did not bump revision")

	var resp: Dictionary = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_LOSE_HONOR})
	ok(resp, "lose 1 Honor")
	eq(st.pending, {}, "pending cleared")
	eq(st.players[2].honor, honor_before - 1, "Honor -1")
	eq(st.players[2].hand.size(), 3, "Parry kept + drew 2")
	eq(st.players[3].in_play, [], "Bushido was not passed")
	eq(st.players[2].in_play, [], "Bushido left player 2")
	check(st.discard.has(bush_uid), "Bushido is in the discard pile")
	check(st.discard.has(flip_uid), "flipped card is in the discard pile")
	eq(st.turn.phase, Enums.PHASE_PLAY, "turn reaches Play phase")
	eq(_events_types(resp["events"]), [
		Events.HONOR_LOST, Events.BUSHIDO_DISCARDED,
		Events.PHASE_CHANGED, Events.CARD_DRAWN, Events.PHASE_CHANGED,
	], "event sequence after lose_honor")
	var hl: Dictionary = resp["events"][0]
	eq(int(hl.get("player_id", -1)), 2, "honor_lost.player_id")
	eq(int(hl.get("amount", 0)), 1, "honor_lost.amount = 1")
	eq(str(hl.get("reason", "")), Events.HONOR_REASON_BUSHIDO, "honor_lost.reason = bushido")
	eq(int(hl.get("honor_left", -1)), honor_before - 1, "honor_lost.honor_left")
	eq(int(resp["events"][1].get("player_id", -1)), 2, "bushido_discarded.player_id")


func test_bushido_three_player_shogun() -> void:
	begin("bushido: in a 3-player game the Shogun discards Bushido without losing Honor")
	var st = _state(3)
	# Roles: player 1 = Shogun (starting Honor 6)
	eq(st.shogun_id, 1, "player 1 is the Shogun")
	eq(st.players[1].honor, 6, "Shogun starts with 6 Honor")
	var bush_uid: int = H.give_in_play(st, 1, "bushido")
	H.set_hand(st, 1, ["parry"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 2, ["bo"])
	H.deck_top(st, "bo")
	var r: Dictionary = H.prepare_turn_start(st, 1)
	ok(r, "Shogun's turn starts with Bushido pending")
	eq(st.pending.get("type", ""), Enums.PENDING_BUSHIDO, "pending bushido")
	eq(GameEngine.get_pending_options(st, 1), [Enums.DECISION_LOSE_HONOR], "Shogun has only lose_honor")
	var resp: Dictionary = H.act(st, 1, {"type": "respond", "decision": Enums.DECISION_LOSE_HONOR})
	ok(resp, "Shogun chooses lose_honor")
	eq(st.players[1].honor, 6, "3p Shogun loses no Honor from Bushido")
	check(st.discard.has(bush_uid), "Bushido discarded")
	eq(st.players[2].in_play, [], "Bushido was not passed")
	eq(st.status, Enums.STATUS_IN_PROGRESS, "game continues")
	eq(_events_types(resp["events"]), [
		Events.BUSHIDO_DISCARDED, Events.PHASE_CHANGED, Events.CARD_DRAWN, Events.PHASE_CHANGED,
	], "no honor_lost event for the Shogun")
	eq(str(resp["events"][1].get("phase", "")), Enums.PHASE_DRAW, "draw phase")
	eq(int(resp["events"][2].get("count", 0)), 3, "3p Shogun draws 3")
	eq(st.players[1].hand.size(), 4, "1 Parry + 3 drawn")

	# Non-Shogun player in a 3-player game still loses Honor
	var st2 = _state(3)
	var bush2: int = H.give_in_play(st2, 2, "bushido")
	H.set_hand(st2, 2, ["parry"])
	H.set_hand(st2, 1, ["bo"])
	H.set_hand(st2, 3, ["bo"])
	H.deck_top(st2, "bo")
	r = H.prepare_turn_start(st2, 2)
	ok(r, "Ninja's turn starts with Bushido pending")
	resp = H.act(st2, 2, {"type": "respond", "decision": Enums.DECISION_LOSE_HONOR})
	ok(resp, "Ninja chooses lose_honor")
	eq(st2.players[2].honor, 2, "3p Ninja loses 1 Honor (3 -> 2)")
	check(st2.discard.has(bush2), "Bushido discarded")
	eq(str(resp["events"][0].get("type", "")), Events.HONOR_LOST, "honor_lost emitted")


func test_bushido_lose_honor_ends_game() -> void:
	begin("bushido: losing the last Honor ends the game with Victory of Honor")
	var st = _state(4)
	H.give_in_play(st, 2, "bushido")
	H.set_hand(st, 2, ["parry"])
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.deck_top(st, "bo")
	st.players[2].honor = 1
	var r: Dictionary = H.prepare_turn_start(st, 2)
	ok(r, "turn starts with Bushido pending")
	eq(st.pending.get("type", ""), Enums.PENDING_BUSHIDO, "pending bushido")
	var resp: Dictionary = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_LOSE_HONOR})
	ok(resp, "lose the last Honor")
	eq(st.players[2].honor, 0, "Honor 1 -> 0")
	eq(st.status, Enums.STATUS_FINISHED, "game finished")
	eq(st.pending, {}, "pending cleared")
	eq(st.turn.phase, Enums.PHASE_RECOVER, "no Draw/Play phase started")
	eq(_events_types(resp["events"]), [Events.HONOR_LOST, Events.BUSHIDO_DISCARDED, Events.GAME_FINISHED], "events")
	eq(_events_types(r["events"]).has(Events.BUSHIDO_FLIPPED), true, "flip happened earlier")
	eq(int(resp["events"][0].get("honor_left", -1)), 0, "honor_lost.honor_left = 0")
	check(st.result.has("reason"), "result built")
	eq(str(st.result.get("reason", "")), Enums.REASON_VICTORY_OF_HONOR, "reason victory_of_honor")
	eq(st.final_defeat, {}, "no final defeat (Bushido is not a defeat)")
	eq(st.result.get("deadly_strike", {}), {"applied": false, "team": "", "defeated_id": -1, "by_id": -1}, "no Deadly Strike")
	eq(st.result.get("swordmaster_player_id", 0), null, "no Swordmaster")
	eq(str(resp["events"][2].get("reason", "")), Enums.REASON_VICTORY_OF_HONOR, "game_finished.reason")
	# Scores: p2 (Samurai) has 0 Honor after losing the last one; SS = 5 + 0 = 5,
	# ninja team = p3 3 x2 (top stars in 4p) + p4 3 = 9 -> ninja wins.
	eq(str(st.result.get("winner_team", "")), Enums.TEAM_NINJA, "winner computed on final honors")


func test_bushido_empty_deck_and_discard() -> void:
	begin("bushido: with empty deck and discard nothing is flipped; Bushido just passes left")
	var st = _state(4)
	var bush_uid: int = H.give_in_play(st, 2, "bushido")
	H.set_hand(st, 2, ["parry"])
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	st.deck.cards.clear()
	eq(st.discard.size(), 0, "discard is empty")
	var r: Dictionary = H.prepare_turn_start(st, 2)
	ok(r, "turn starts with nothing to flip")
	eq(st.pending, {}, "no pending")
	eq(st.turn.phase, Enums.PHASE_PLAY, "turn reaches Play phase")
	eq(st.players[2].hand.size(), 1, "nothing drawn")
	eq(st.players[2].honor, 3, "no Honor lost")
	eq(st.players[3].in_play, [bush_uid], "Bushido passed to player 3")
	eq(_events_types(r["events"]), [
		Events.TURN_ENDED, Events.TURN_STARTED, Events.PHASE_CHANGED,
		Events.BUSHIDO_PASSED,
		Events.PHASE_CHANGED, Events.PHASE_CHANGED,
	], "no bushido_flipped / card_drawn events")
	check(H.find_event(r["events"], Events.DECK_RESHUFFLED).is_empty(), "no reshuffle")
	check(H.find_event(r["events"], Events.HONOR_LOST).is_empty(), "no honor_lost")
	eq(int(r["events"][3].get("from_id", -1)), 2, "bushido_passed.from_id")
	eq(int(r["events"][3].get("to_id", -1)), 3, "bushido_passed.to_id")


func test_bushido_flip_reshuffles() -> void:
	begin("bushido: flipping with an empty deck reshuffles the discard (all players lose Honor)")
	# --- A: reshuffle on flip (non-Weapon) and again during the draw ---
	var st = _state(4)
	var bush_uid: int = H.give_in_play(st, 2, "bushido")
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	var parry_uid: int = H.discard_card(st, "parry")
	st.deck.cards.clear()
	var r: Dictionary = H.prepare_turn_start(st, 2)
	ok(r, "turn starts; flip and draw both reshuffle")
	eq(st.status, Enums.STATUS_IN_PROGRESS, "game continues")
	eq(st.turn.phase, Enums.PHASE_PLAY, "reaches Play phase")
	# p1 is the Shogun (starting Honor 5); the other three start at 3
	eq(st.players[1].honor, 3, "Shogun lost 1 Honor on each of 2 reshuffles (5 -> 3)")
	for pid in [2, 3, 4]:
		eq(st.players[pid].honor, 1, "player %d lost 1 Honor on each of 2 reshuffles (3 -> 1)" % pid)
	eq(H.count_events(r["events"], Events.DECK_RESHUFFLED), 2, "two reshuffles")
	eq(H.count_events(r["events"], Events.HONOR_LOST), 8, "4 players x 2 reshuffles honor_lost events")
	var all_deck_reason := true
	for ev in r["events"]:
		if str(ev.get("type", "")) == Events.HONOR_LOST and str(ev.get("reason", "")) != Events.HONOR_REASON_DECK:
			all_deck_reason = false
	check(all_deck_reason, "every honor_lost has reason deck_reshuffle")
	eq(int(H.find_event(r["events"], Events.DECK_RESHUFFLED, {}).get("deck_count", 0)), 1, "first reshuffle had 1 card")
	check(st.discard.is_empty(), "discard empty at the end (single card cycled into hand)")
	check(st.players[2].hand.has(parry_uid), "player 2 drew the cycled Parry card")
	eq(st.players[2].hand.size(), 2, "player 2 has Bō + Parry")
	eq(st.players[3].in_play, [bush_uid], "Bushido passed to player 3")
	eq(_events_types(r["events"]), [
		Events.TURN_ENDED, Events.TURN_STARTED, Events.PHASE_CHANGED,
		Events.DECK_RESHUFFLED, Events.HONOR_LOST, Events.HONOR_LOST, Events.HONOR_LOST, Events.HONOR_LOST,
		Events.BUSHIDO_FLIPPED, Events.BUSHIDO_PASSED,
		Events.PHASE_CHANGED,
		Events.DECK_RESHUFFLED, Events.HONOR_LOST, Events.HONOR_LOST, Events.HONOR_LOST, Events.HONOR_LOST,
		Events.CARD_DRAWN, Events.PHASE_CHANGED,
	], "full event sequence for two reshuffles")
	eq(int(H.find_event(r["events"], Events.CARD_DRAWN, {"player_id": 2}).get("count", 0)), 1, "only 1 card drawn after second reshuffle")

	# --- B: reshuffle on flip reveals a Weapon -> pending Bushido ---
	var st2 = _state(4)
	bush_uid = H.give_in_play(st2, 2, "bushido")
	H.set_hand(st2, 2, ["bo", "parry"])
	H.set_hand(st2, 1, ["bo"])
	H.set_hand(st2, 3, ["bo"])
	H.set_hand(st2, 4, ["bo"])
	var flipped_bo: int = H.discard_card(st2, "bo")
	st2.deck.cards.clear()
	r = H.prepare_turn_start(st2, 2)
	ok(r, "turn starts; reshuffle reveals a Weapon")
	eq(st2.pending.get("type", ""), Enums.PENDING_BUSHIDO, "pending bushido after reshuffle")
	eq(int(st2.pending.get("ctx", {}).get("flipped_uid", -1)), flipped_bo, "flipped card came from the reshuffled discard")
	eq(str(st2.pending.get("ctx", {}).get("flipped_def", "")), "bo", "flipped Weapon def")
	eq(st2.players[1].honor, 4, "Shogun Honor 5 -> 4 from the reshuffle")
	for pid in [2, 3, 4]:
		eq(st2.players[pid].honor, 2, "player %d Honor 3 -> 2 from the reshuffle" % pid)
	eq(H.count_events(r["events"], Events.DECK_RESHUFFLED), 1, "one reshuffle so far")
	var resp: Dictionary = H.act(st2, 2, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": H.hand_uid(st2, 2, "bo")})
	ok(resp, "discard Bō and pass Bushido")
	eq(st2.status, Enums.STATUS_IN_PROGRESS, "game continues")
	eq(st2.pending, {}, "pending cleared")
	eq(st2.players[1].honor, 3, "Shogun Honor 4 -> 3 from the reshuffle in Draw")
	for pid in [2, 3, 4]:
		eq(st2.players[pid].honor, 1, "player %d Honor 2 -> 1 from the reshuffle in Draw" % pid)
	eq(H.count_events(resp["events"], Events.DECK_RESHUFFLED), 1, "draw reshuffled the 2 discarded cards")
	eq(H.count_events(resp["events"], Events.CARD_DRAWN), 1, "drew both cards in one batch")
	eq(int(H.find_event(resp["events"], Events.CARD_DRAWN).get("count", 0)), 2, "2 cards drawn from the reshuffled discard")
	eq(st2.players[2].hand.size(), 3, "kept Parry + 2 drawn")
	eq(st2.deck.size(), 0, "deck empty after drawing both")
	eq(st2.players[3].in_play, [bush_uid], "Bushido passed to player 3")

	# --- C: reshuffle during the flip drops a player to 0 Honor -> Victory of Honor, nothing flipped ---
	var st3 = _state(4)
	bush_uid = H.give_in_play(st3, 2, "bushido")
	H.set_hand(st3, 2, ["bo"])
	H.set_hand(st3, 1, ["bo"])
	H.set_hand(st3, 3, ["bo"])
	H.set_hand(st3, 4, ["bo"])
	var pdiscard: int = H.discard_card(st3, "parry")
	st3.deck.cards.clear()
	st3.players[3].honor = 1
	r = H.prepare_turn_start(st3, 2)
	ok(r, "turn starts and the reshuffle ends the game")
	eq(st3.status, Enums.STATUS_FINISHED, "game finished")
	eq(st3.pending, {}, "no pending")
	eq(st3.turn.phase, Enums.PHASE_RECOVER, "stopped in Recover (no Draw phase)")
	eq(st3.players[1].honor, 4, "p1 (Shogun) 5 -> 4")
	eq(st3.players[2].honor, 2, "p2 3 -> 2")
	eq(st3.players[3].honor, 0, "p3 1 -> 0")
	eq(st3.players[4].honor, 2, "p4 3 -> 2")
	eq(st3.players[2].hand.size(), 1, "no cards drawn")
	eq(st3.deck.cards, [pdiscard], "the reshuffled card stays on the deck (not flipped)")
	eq(st3.players[3].in_play, [], "Bushido was not passed")
	eq(st3.players[2].in_play, [bush_uid], "Bushido stays where it was")
	eq(_events_types(r["events"]), [
		Events.TURN_ENDED, Events.TURN_STARTED, Events.PHASE_CHANGED,
		Events.DECK_RESHUFFLED, Events.HONOR_LOST, Events.HONOR_LOST, Events.HONOR_LOST, Events.HONOR_LOST,
		Events.GAME_FINISHED,
	], "no flip, pass or draw after the game ended")
	check(H.find_event(r["events"], Events.BUSHIDO_FLIPPED).is_empty(), "no bushido_flipped")
	check(H.find_event(r["events"], Events.BUSHIDO_PASSED).is_empty(), "no bushido_passed")
	eq(st3.final_defeat, {}, "reshuffle ending has no final defeat")
	eq(str(st3.result.get("reason", "")), Enums.REASON_VICTORY_OF_HONOR, "reason victory_of_honor")
	eq(st3.result.get("deadly_strike", {}).get("applied", true), false, "no Deadly Strike")
	eq(str(st3.result.get("winner_team", "")), Enums.TEAM_SHOGUN_SAMURAI, "SS 4+2x2=8 vs Ninja 0+2=2 -> SS wins")


func test_bushido_only_on_owners_turn() -> void:
	begin("bushido: triggers only at the start of the turn of the player it is in front of")
	var st = _state(4)
	var bush_uid: int = H.give_in_play(st, 4, "bushido")
	H.set_hand(st, 4, ["bo"])
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.deck_top(st, "parry")
	var top_uid: int = int(st.deck.cards[st.deck.size() - 1])
	var deck_before: int = st.deck.size()
	H.make_active(st, 1)
	var r: Dictionary = H.act(st, 1, {"type": "end_turn"})
	ok(r, "turn passes from player 1 to player 2")
	eq(st.turn.active_player_id, 2, "player 2 active")
	eq(st.turn.phase, Enums.PHASE_PLAY, "player 2 reached Play")
	eq(st.players[4].in_play, [bush_uid], "Bushido still in front of player 4")
	eq(st.players[2].in_play, [], "Bushido not moved")
	eq(st.deck.size(), deck_before - 2, "player 2 drew exactly 2 cards from the deck")
	check(st.players[2].hand.has(top_uid), "top card was drawn normally (not flipped)")
	check(H.find_event(r["events"], Events.BUSHIDO_FLIPPED).is_empty(), "no bushido_flipped on another player's turn")
	check(H.find_event(r["events"], Events.BUSHIDO_PASSED).is_empty(), "no bushido_passed on another player's turn")
	eq(st.players[2].hand.size(), 3, "player 2 drew normally")


func test_bushido_pending_validation() -> void:
	begin("bushido: pending blocks every other action and is reported in get_pending_options")
	var st = _state(4)
	H.give_in_play(st, 2, "bushido")
	H.set_hand(st, 2, ["parry"])
	H.set_hand(st, 1, ["battle_cry"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.deck_top(st, "bo")
	H.make_active(st, 1)
	# Player 1 ends the turn; player 2's turn starts and pauses on Bushido. Prev turn hand <= 7.
	var r: Dictionary = H.act(st, 1, {"type": "end_turn"})
	ok(r, "end_turn -> player 2 Bushido pending")
	eq(st.pending.get("type", ""), Enums.PENDING_BUSHIDO, "pending bushido")
	eq(int(st.pending.get("actor_id", -1)), 2, "actor 2")
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	fail(H.act(st, 2, {"type": "play_card", "card_uid": 999999}), NP.ERR_PENDING_RESPONSE, "play_card blocked while pending")
	fail(H.act(st, 2, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW}), NP.ERR_PENDING_RESPONSE, "ability blocked while pending")
	fail(H.act(st, 2, {"type": "discard_card", "card_uid": 999999}), NP.ERR_PENDING_RESPONSE, "discard_card blocked while pending")
	fail(H.act(st, 2, {"type": "respond", "decision": "drop_all"}), NP.ERR_INVALID_DECISION, "unknown decision")
	fail(H.act(st, 2, {"type": "respond"}), NP.ERR_INVALID_DECISION, "missing decision")
	eq(H.fingerprint(st), fp, "blocked actions during Bushido pending do not mutate")
	eq(st.revision, rev, "blocked actions during Bushido pending do not bump revision")
	# Hanzō/discard_weapon rule is about Weapons only; test with a Weapon in hand but wrong player first
	eq(GameEngine.get_pending_options(st, 1), [], "previous active player has no options")
	eq(GameEngine.get_pending_options(st, 3), [], "uninvolved player has no options")
	eq(GameEngine.get_pending_options(st, 2), [Enums.DECISION_LOSE_HONOR], "actor with only Parry has lose_honor")
