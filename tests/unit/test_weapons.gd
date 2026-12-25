extends "res://tests/unit/test_framework.gd"

const H = preload("res://tests/unit/test_helpers.gd")
const GameEngine = preload("res://scripts/game/rules/game_engine.gd")
const GameRules = preload("res://scripts/game/rules/game_rules.gd")
const Enums = preload("res://scripts/shared/enums/game_enums.gd")
const Events = preload("res://scripts/shared/events/game_events.gd")
const NP = preload("res://scripts/network/network_protocol.gd")

const ROLES_3 := [Enums.ROLE_SHOGUN, [Enums.ROLE_NINJA, 3], [Enums.ROLE_NINJA, 1]]
const ROLES_4 := [Enums.ROLE_SHOGUN, Enums.ROLE_SAMURAI, [Enums.ROLE_NINJA, 3], [Enums.ROLE_NINJA, 1]]
const ROLES_5 := [Enums.ROLE_SHOGUN, Enums.ROLE_SAMURAI, [Enums.ROLE_NINJA, 3], [Enums.ROLE_NINJA, 1], Enums.ROLE_RONIN]
const ROLES_6 := [Enums.ROLE_SHOGUN, Enums.ROLE_SAMURAI, [Enums.ROLE_NINJA, 3], [Enums.ROLE_NINJA, 2], [Enums.ROLE_NINJA, 1], Enums.ROLE_RONIN]


func run_all() -> void:
	test_attack_difficulty()
	test_weapon_play_basic_and_immediate_hit()
	test_weapon_target_validation()
	test_parry_flow()
	test_hanzo_weapon_parry()
	test_weapon_limit_and_modifiers()
	test_damage_modifiers()
	test_overkill_and_defeat()


func _combat_state(n: int = 4):
	var st = H.start_state(n, 23)
	match n:
		3:
			H.set_roles(st, ROLES_3)
		4:
			H.set_roles(st, ROLES_4)
		5:
			H.set_roles(st, ROLES_5)
		6:
			H.set_roles(st, ROLES_6)
	H.set_all_characters(st, Enums.CHAR_NOBUNAGA)
	return st


func _fill_hands(st, def_id: String = "bo") -> void:
	for pid in st.seat_order:
		H.set_hand(st, int(pid), [def_id])


func _types(events: Array) -> Array:
	return H.event_types(events)


func test_attack_difficulty() -> void:
	begin("weapons: attack difficulty (clockwise/counterclockwise, harmless, Armor, Benkei)")
	var st = _combat_state(4)
	_fill_hands(st)
	eq(GameRules.attack_difficulty(st, 1, 2), 1, "adjacent clockwise = 1")
	eq(GameRules.attack_difficulty(st, 1, 3), 2, "4p opposite seat = 2")
	eq(GameRules.attack_difficulty(st, 1, 4), 1, "adjacent counterclockwise = 1")
	eq(GameRules.attack_difficulty(st, 2, 4), 2, "4p opposite from seat 2")
	eq(GameRules.attack_difficulty(st, 2, 1), 1, "counterclockwise neighbour = 1")
	eq(GameRules.attack_difficulty(st, 1, 1), 0, "self distance = 0")
	eq(GameRules.attack_difficulty(st, 1, 99), 0, "unknown target = 0")
	eq(GameRules.player_to_left(st, 1), 2, "player_to_left(1) = 2")
	eq(GameRules.player_to_left(st, 4), 1, "player_to_left(4) = 1 (wrap)")
	eq(GameRules.players_clockwise_from(st, 1), [2, 3, 4], "clockwise from 1")
	eq(GameRules.players_clockwise_from(st, 3), [4, 1, 2], "clockwise from 3 wraps")

	# 5 players: distance = min over both directions
	st = _combat_state(5)
	_fill_hands(st)
	eq(GameRules.attack_difficulty(st, 1, 2), 1, "5p neighbour")
	eq(GameRules.attack_difficulty(st, 1, 3), 2, "5p distance 2 clockwise")
	eq(GameRules.attack_difficulty(st, 1, 4), 2, "5p distance 2 counterclockwise")
	eq(GameRules.attack_difficulty(st, 1, 5), 1, "5p other neighbour")
	eq(GameRules.attack_difficulty(st, 2, 5), 2, "5p wrap distance 2")
	eq(GameRules.attack_difficulty(st, 3, 5), 2, "5p seat 3 to 5 = 2")

	# Harmless by empty hand is skipped in BOTH directions
	st = _combat_state(4)
	_fill_hands(st)
	check(not GameRules.is_harmless(st.players[2]), "player with cards is not harmless")
	H.set_hand(st, 2, [])
	check(GameRules.is_harmless(st.players[2]), "empty hand is harmless")
	eq(GameRules.attack_difficulty(st, 1, 3), 1, "harmless player skipped: 1 -> 3 = 1 (other way 2)")
	eq(GameRules.attack_difficulty(st, 1, 4), 1, "harmless player not counted on 1 -> 4 counterclockwise")
	eq(GameRules.attack_difficulty(st, 3, 4), 1, "adjacent unaffected")
	# Example from the rules: A has 2 Armor, difficulty to neighbour is 3
	H.give_in_play(st, 1, "armor")
	H.give_in_play(st, 1, "armor")
	eq(GameRules.attack_difficulty(st, 3, 1), 3, "neighbour attacking 2 Armor = 1 + 2 = 3")
	eq(GameRules.attack_difficulty(st, 4, 1), 3, "other neighbour attacking 2 Armor = 3")

	# Harmless by zero resilience
	H.set_hand(st, 2, ["bo"])
	st.players[2].resilience = 0
	check(GameRules.is_harmless(st.players[2]), "0 resilience is harmless regardless of hand")
	eq(GameRules.attack_difficulty(st, 1, 3), 1, "0-resilience player skipped in distance")
	st.players[2].resilience = 5

	# Armor on the target and on the attacker
	st = _combat_state(4)
	_fill_hands(st)
	H.give_in_play(st, 3, "armor")
	eq(GameRules.attack_difficulty(st, 1, 3), 3, "1 Armor on target: 2 + 1 = 3")
	H.give_in_play(st, 3, "armor")
	eq(GameRules.attack_difficulty(st, 1, 3), 4, "2 Armor on target: 2 + 2 = 4")
	eq(GameRules.attack_difficulty(st, 2, 3), 3, "adjacent to 2 Armor = 1 + 2 = 3")
	H.give_in_play(st, 1, "armor")
	eq(GameRules.attack_difficulty(st, 1, 3), 4, "attacker's own Armor does not change difficulty")

	# Benkei: +1 difficulty to attack him
	st = _combat_state(4)
	_fill_hands(st)
	H.set_character(st, 3, Enums.CHAR_BENKEI)
	eq(GameRules.attack_difficulty(st, 1, 3), 3, "Benkei target: 2 + 1 = 3")
	eq(GameRules.attack_difficulty(st, 2, 3), 2, "adjacent to Benkei: 1 + 1 = 2")
	H.give_in_play(st, 3, "armor")
	eq(GameRules.attack_difficulty(st, 1, 3), 4, "Benkei + Armor: 2 + 1 + 1 = 4")
	eq(GameRules.attack_difficulty(st, 3, 2), 1, "Benkei attacking a neighbour has no penalty")


func test_weapon_play_basic_and_immediate_hit() -> void:
	begin("weapons: play a weapon, discard it, target with no parry option is hit immediately")
	var st = _combat_state(4)
	H.set_hand(st, 1, ["wakizashi"])
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.make_active(st, 1)
	var w_uid: int = H.hand_uid(st, 1, "wakizashi")
	var rev: int = st.revision
	var rng: RandomNumberGenerator = H.new_rng(77)
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": w_uid, "target_id": 2}, rng)
	ok(res, "play Wakizashi at adjacent target without Parry")
	eq(st.revision, rev + 1, "revision +1")
	eq(int(res.get("revision", 0)), st.revision, "result revision")
	eq(res["events"].size(), 3, "three events: card_played, attack_resolved, wounds_dealt")
	eq(_types(res["events"]), [Events.CARD_PLAYED, Events.ATTACK_RESOLVED, Events.WOUNDS_DEALT], "event order")
	eq(st.pending, {}, "no pending: target had no parry option")
	eq(st.players[1].weapons_played, 1, "weapon play counted")
	check(not st.players[1].hand.has(w_uid), "weapon left the hand")
	check(st.discard.has(w_uid), "weapon is in the discard pile")
	eq(st.discard.size(), 1, "one card discarded")
	eq(st.players[2].resilience, 4, "target lost 1 resilience")
	eq(st.players[2].hand.size(), 1, "target hand untouched")
	check(st.players[2].has_card_in_hand(H.hand_uid(st, 2, "bo")), "target kept its card (no Parry was needed)")

	var played: Dictionary = res["events"][0]
	eq(int(played.get("player_id", 0)), 1, "card_played.player_id")
	eq(int(played.get("target_id", 0)), 2, "card_played.target_id")
	eq(str(played.get("card", {}).get("def", "")), "wakizashi", "card_played.card.def")
	eq(int(played.get("card", {}).get("uid", 0)), w_uid, "card_played.card.uid")
	var ar: Dictionary = res["events"][1]
	eq(int(ar.get("attacker_id", 0)), 1, "attack_resolved.attacker_id")
	eq(int(ar.get("target_id", 0)), 2, "attack_resolved.target_id")
	eq(bool(ar.get("parried", true)), false, "attack_resolved.parried")
	eq(int(ar.get("wounds", 0)), 1, "attack_resolved.wounds")
	eq(int(ar.get("rp_lost", 0)), 1, "attack_resolved.rp_lost")
	eq(bool(ar.get("defeated", true)), false, "attack_resolved.defeated")
	var wd: Dictionary = res["events"][2]
	eq(int(wd.get("source_id", 0)), 1, "wounds_dealt.source_id")
	eq(int(wd.get("target_id", 0)), 2, "wounds_dealt.target_id")
	eq(str(wd.get("source_type", "")), Events.SOURCE_WEAPON, "wounds_dealt.source_type")
	eq(int(wd.get("wounds", 0)), 1, "wounds_dealt.wounds")
	eq(int(wd.get("rp_lost", 0)), 1, "wounds_dealt.rp_lost")
	eq(int(wd.get("rp_left", -1)), 4, "wounds_dealt.rp_left")
	check(H.find_event(res["events"], Events.PLAYER_DEFEATED).is_empty(), "no defeat")
	check(H.find_event(res["events"], Events.HONOR_TRANSFERRED).is_empty(), "no honor transfer")

	# The resolved attack is also recorded in state.event_log
	check(st.event_log[st.event_log.size() - 1] == wd, "last event stored in event_log")


func test_weapon_target_validation() -> void:
	begin("weapons: validation failures leave state unchanged")
	var st = _combat_state(4)
	H.set_hand(st, 1, ["bo", "wakizashi", "parry"])
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.make_active(st, 1)
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var bo_uid: int = H.hand_uid(st, 1, "bo")
	var parry_uid: int = H.hand_uid(st, 1, "parry")
	var other_bo: int = H.hand_uid(st, 2, "bo")

	var r: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": bo_uid, "target_id": 1})
	fail(r, NP.ERR_INVALID_TARGET, "cannot attack self")
	r = H.act(st, 1, {"type": "play_card", "card_uid": bo_uid, "target_id": 99})
	fail(r, NP.ERR_INVALID_TARGET, "unknown target")
	r = H.act(st, 1, {"type": "play_card", "card_uid": bo_uid, "target_id": -1})
	fail(r, NP.ERR_INVALID_TARGET, "missing target")
	r = H.act(st, 1, {"type": "play_card", "card_uid": 999999, "target_id": 2})
	fail(r, NP.ERR_CARD_NOT_IN_HAND, "unknown card uid")
	r = H.act(st, 1, {"type": "play_card", "card_uid": other_bo, "target_id": 2})
	fail(r, NP.ERR_CARD_NOT_IN_HAND, "card from another player's hand")
	r = H.act(st, 1, {"type": "play_card", "card_uid": parry_uid, "target_id": 2})
	fail(r, NP.ERR_PARRY_NOT_ACTIVE, "Parry cannot be played actively")
	# Target 3 is at distance 2 (difficulty 2), Bō has max difficulty 1
	r = H.act(st, 1, {"type": "play_card", "card_uid": bo_uid, "target_id": 3})
	fail(r, NP.ERR_TARGET_TOO_FAR, "Bō cannot reach distance 2")
	eq(H.fingerprint(st), fp, "state unchanged after failures")
	eq(st.revision, rev, "revision unchanged after failures")

	# Harmless target: empty hand
	H.set_hand(st, 2, [])
	check(GameRules.is_harmless(st.players[2]), "player 2 is harmless with empty hand")
	fp = H.fingerprint(st)
	r = H.act(st, 1, {"type": "play_card", "card_uid": bo_uid, "target_id": 2})
	fail(r, NP.ERR_TARGET_HARMLESS, "cannot attack an empty-handed player")
	eq(H.fingerprint(st), fp, "state unchanged after harmless failure")

	# Harmless target: 0 resilience
	H.set_hand(st, 2, ["bo"])
	st.players[2].resilience = 0
	fp = H.fingerprint(st)
	r = H.act(st, 1, {"type": "play_card", "card_uid": bo_uid, "target_id": 2})
	fail(r, NP.ERR_TARGET_HARMLESS, "cannot attack a defeated (0 resilience) player")
	eq(H.fingerprint(st), fp, "state unchanged after 0-resilience failure")

	# A valid hit still works from the same position (target 4 is adjacent)
	st.players[2].resilience = 5
	H.set_hand(st, 2, ["bo", "parry"])
	st.players[2].resilience = 5
	r = H.act(st, 1, {"type": "play_card", "card_uid": bo_uid, "target_id": 4})
	ok(r, "attack adjacent target 4")
	eq(st.players[4].resilience, 4, "target 4 took 1 wound")


func test_parry_flow() -> void:
	begin("weapons: Parry response flow (parry, decline, validation)")
	var st = _combat_state(4)
	H.set_hand(st, 1, ["bo", "wakizashi"])
	H.set_hand(st, 2, ["parry", "bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.make_active(st, 1)
	var bo_uid: int = H.hand_uid(st, 1, "bo")
	var parry_uid: int = H.hand_uid(st, 2, "parry")
	var rev0: int = st.revision
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": bo_uid, "target_id": 2})
	ok(res, "attack a target holding Parry")
	eq(st.revision, rev0 + 1, "attack action bumps revision once")
	eq(_types(res["events"]), [Events.CARD_PLAYED], "only card_played emitted before the response")
	check(st.discard.has(bo_uid), "attacking weapon is already discarded")
	eq(st.players[1].weapons_played, 1, "weapon play already counted")
	eq(st.players[2].resilience, 5, "no damage before the response")
	eq(st.pending.get("type", ""), Enums.PENDING_PARRY, "pending parry")
	eq(int(st.pending.get("actor_id", -1)), 2, "target must respond")
	var ctx: Dictionary = st.pending.get("ctx", {})
	eq(int(ctx.get("attacker_id", -1)), 1, "ctx.attacker_id")
	eq(int(ctx.get("target_id", -1)), 2, "ctx.target_id")
	eq(int(ctx.get("card_uid", -1)), bo_uid, "ctx.card_uid")
	eq(int(ctx.get("damage", -1)), 1, "ctx.damage")

	eq(GameEngine.get_pending_options(st, 2), [Enums.DECISION_PARRY, Enums.DECISION_DECLINE], "options for target: parry, decline")
	eq(GameEngine.get_pending_options(st, 1), [], "no options for the attacker")
	eq(GameEngine.get_pending_options(st, 3), [], "no options for uninvolved player")

	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var r: Dictionary = H.act(st, 3, {"type": "respond", "decision": Enums.DECISION_DECLINE})
	fail(r, NP.ERR_NOT_PENDING_ACTOR, "another player cannot respond")
	r = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND})
	fail(r, NP.ERR_INVALID_DECISION, "take_wound is not a parry decision")
	r = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": H.hand_uid(st, 2, "bo")})
	fail(r, NP.ERR_INVALID_DECISION, "Parry requires a Parry card")
	r = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": 999999})
	fail(r, NP.ERR_CARD_NOT_IN_HAND, "unknown card for Parry")
	r = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": bo_uid})
	fail(r, NP.ERR_CARD_NOT_IN_HAND, "attacker's discarded card is not in target's hand")
	r = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_WEAPON_PARRY, "card_uid": parry_uid})
	fail(r, NP.ERR_INVALID_DECISION, "non-Hanzō cannot parry with a Weapon")
	eq(H.fingerprint(st), fp, "failed responses left the pending state unchanged")
	eq(st.revision, rev, "failed responses did not bump revision")

	var res2: Dictionary = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": parry_uid})
	ok(res2, "Parry the attack")
	eq(st.revision, rev + 1, "response bumps revision")
	eq(st.pending, {}, "pending cleared")
	check(not st.players[2].hand.has(parry_uid), "Parry card left the hand")
	check(st.discard.has(parry_uid), "Parry card is in the discard pile")
	check(st.discard.has(bo_uid), "attacking weapon stays discarded")
	check(st.players[2].has_card_in_hand(H.hand_uid(st, 2, "bo")), "other card kept")
	eq(st.players[2].resilience, 5, "no wound after Parry")
	eq(_types(res2["events"]), [Events.PARRY_PLAYED, Events.CARD_DISCARDED, Events.ATTACK_RESOLVED], "parry events")
	var pp: Dictionary = res2["events"][0]
	eq(int(pp.get("player_id", 0)), 2, "parry_played.player_id")
	eq(bool(pp.get("weapon_parry", true)), false, "parry_played.weapon_parry = false")
	eq(str(pp.get("card", {}).get("def", "")), "parry", "parry_played.card.def")
	var cd: Dictionary = res2["events"][1]
	eq(int(cd.get("player_id", 0)), 2, "card_discarded.player_id")
	eq(str(cd.get("reason", "")), Events.DISCARD_PARRY, "card_discarded.reason = parry")
	var ar: Dictionary = res2["events"][2]
	eq(bool(ar.get("parried", false)), true, "attack_resolved.parried = true")
	eq(int(ar.get("wounds", -1)), 0, "parried attack wounds = 0")
	eq(int(ar.get("rp_lost", -1)), 0, "parried attack rp_lost = 0")
	eq(bool(ar.get("defeated", true)), false, "parried attack defeated = false")
	check(H.find_event(res2["events"], Events.WOUNDS_DEALT).is_empty(), "no wounds_dealt on a parried attack")

	# Decline: the attack hits, the Parry card stays in hand
	st = _combat_state(4)
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 2, ["parry"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.make_active(st, 1)
	bo_uid = H.hand_uid(st, 1, "bo")
	parry_uid = H.hand_uid(st, 2, "parry")
	res = H.act(st, 1, {"type": "play_card", "card_uid": bo_uid, "target_id": 2})
	ok(res, "attack target with Parry")
	eq(st.pending.get("type", ""), Enums.PENDING_PARRY, "pending parry before decline")
	var res3: Dictionary = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_DECLINE})
	ok(res3, "decline to Parry")
	eq(st.pending, {}, "pending cleared after decline")
	eq(_types(res3["events"]), [Events.ATTACK_RESOLVED, Events.WOUNDS_DEALT], "decline resolves the hit")
	eq(bool(res3["events"][0].get("parried", true)), false, "attack_resolved.parried = false")
	eq(st.players[2].resilience, 4, "target took 1 wound")
	check(st.players[2].hand.has(parry_uid), "Parry card was not discarded")
	check(not st.discard.has(parry_uid), "Parry card absent from discard")


func test_hanzo_weapon_parry() -> void:
	begin("weapons: Hanzō can parry with a Weapon from hand (if not the only card)")
	# Single card in hand: no parry option -> immediate hit
	var st = _combat_state(4)
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.set_character(st, 2, Enums.CHAR_HANZO)
	eq(st.players[2].max_resilience, 4, "Hanzō resilience 4")
	H.make_active(st, 1)
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	ok(res, "attack Hanzō holding a single Weapon")
	eq(st.pending, {}, "no pending: Hanzō cannot weapon-parry with his only card")
	eq(st.players[2].resilience, 3, "Hanzō took 1 wound")
	check(not H.find_event(res["events"], Events.ATTACK_RESOLVED, {"parried": false}).is_empty(), "immediate hit")

	# Weapon + Parry in hand: 3 options; weapon parry discards the Weapon
	st = _combat_state(4)
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 2, ["bo", "parry"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.set_character(st, 2, Enums.CHAR_HANZO)
	H.make_active(st, 1)
	H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	eq(st.pending.get("type", ""), Enums.PENDING_PARRY, "pending parry for Hanzō")
	eq(GameEngine.get_pending_options(st, 2), [Enums.DECISION_PARRY, Enums.DECISION_WEAPON_PARRY, Enums.DECISION_DECLINE], "Hanzō options: parry, weapon_parry, decline")
	var h_weapon: int = H.hand_uid(st, 2, "bo")
	var h_parry: int = H.hand_uid(st, 2, "parry")
	var fp: String = H.fingerprint(st)
	var r: Dictionary = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_WEAPON_PARRY, "card_uid": h_parry})
	fail(r, NP.ERR_INVALID_DECISION, "weapon_parry requires a Weapon card")
	r = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_WEAPON_PARRY, "card_uid": 999999})
	fail(r, NP.ERR_CARD_NOT_IN_HAND, "unknown card for weapon parry")
	r = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_WEAPON_PARRY, "card_uid": H.hand_uid(st, 1, "bo")})
	fail(r, NP.ERR_CARD_NOT_IN_HAND, "card not in Hanzō's hand")
	eq(H.fingerprint(st), fp, "failed weapon parry attempts do not mutate")
	var res2: Dictionary = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_WEAPON_PARRY, "card_uid": h_weapon})
	ok(res2, "weapon parry")
	eq(st.pending, {}, "pending cleared")
	check(not st.players[2].hand.has(h_weapon), "weapon left Hanzō's hand")
	check(st.players[2].hand.has(h_parry), "Parry card kept")
	check(st.discard.has(h_weapon), "weapon is in discard")
	eq(_types(res2["events"]), [Events.PARRY_PLAYED, Events.CARD_DISCARDED, Events.ATTACK_RESOLVED], "weapon parry events")
	eq(bool(res2["events"][0].get("weapon_parry", false)), true, "parry_played.weapon_parry = true")
	eq(str(res2["events"][0].get("card", {}).get("def", "")), "bo", "parry_played.card is the weapon")
	eq(str(res2["events"][1].get("reason", "")), Events.DISCARD_WEAPON_PARRY, "card_discarded.reason = weapon_parry")
	eq(bool(res2["events"][2].get("parried", false)), true, "attack parried")
	eq(st.players[2].resilience, 4, "full resilience preserved")

	# If the second card disappears before the response, weapon parry is no longer legal
	st = _combat_state(4)
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 2, ["bo", "wakizashi"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.set_character(st, 2, Enums.CHAR_HANZO)
	H.make_active(st, 1)
	H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	eq(st.pending.get("type", ""), Enums.PENDING_PARRY, "pending for Hanzō with 2 weapons")
	# white-box: remove the second card from hand and put it in the discard pile
	var w1: int = H.hand_uid(st, 2, "bo")
	var w2: int = H.hand_uid(st, 2, "wakizashi")
	st.players[2].remove_from_hand(w2)
	st.discard.append(w2)
	fp = H.fingerprint(st)
	check(not GameRules.can_weapon_parry(st, st.players[2]), "no weapon parry with a single-card hand")
	r = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_WEAPON_PARRY, "card_uid": w1})
	fail(r, NP.ERR_INVALID_DECISION, "weapon parry rejected when it is the last card")
	eq(H.fingerprint(st), fp, "state unchanged after rejected weapon parry")
	res = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_DECLINE})
	ok(res, "decline still works")
	eq(st.players[2].resilience, 3, "Hanzō took the hit")

	# Hanzō may also use a normal Parry when both options exist
	st = _combat_state(4)
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 2, ["bo", "parry"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.set_character(st, 2, Enums.CHAR_HANZO)
	H.make_active(st, 1)
	H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	h_parry = H.hand_uid(st, 2, "parry")
	h_weapon = H.hand_uid(st, 2, "bo")
	res = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": h_parry})
	ok(res, "Hanzō uses a Parry card")
	eq(bool(res["events"][0].get("weapon_parry", true)), false, "weapon_parry = false")
	check(st.players[2].hand.has(h_weapon), "weapon kept in hand")
	eq(str(res["events"][1].get("reason", "")), Events.DISCARD_PARRY, "reason parry")


func test_weapon_limit_and_modifiers() -> void:
	begin("weapons: one Weapon per turn + Focus / Goemon / 3-player Shogun modifiers")
	var st = _combat_state(4)
	H.set_hand(st, 1, ["bo", "bo", "bo", "wakizashi"])
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.make_active(st, 1)
	eq(GameRules.weapons_limit(st, st.players[1]), 1, "base limit 1")
	var r: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	ok(r, "first weapon of the turn")
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var second: int = H.hand_uid(st, 1, "bo")
	var r2: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": second, "target_id": 4})
	fail(r2, NP.ERR_WEAPON_LIMIT_REACHED, "second weapon in the same turn is rejected")
	eq(H.fingerprint(st), fp, "rejected attack did not mutate state")
	eq(st.revision, rev, "rejected attack did not bump revision")

	# Focus: +1 each
	H.give_in_play(st, 1, "focus")
	eq(GameRules.weapons_limit(st, st.players[1]), 2, "1 Focus -> limit 2")
	r = H.act(st, 1, {"type": "play_card", "card_uid": second, "target_id": 4})
	ok(r, "second weapon allowed with Focus")
	eq(st.players[1].weapons_played, 2, "two weapons played")
	var third: int = H.hand_uid(st, 1, "bo")
	r2 = H.act(st, 1, {"type": "play_card", "card_uid": third, "target_id": 2})
	fail(r2, NP.ERR_WEAPON_LIMIT_REACHED, "third weapon rejected with 1 Focus")
	H.give_in_play(st, 1, "focus")
	eq(GameRules.weapons_limit(st, st.players[1]), 3, "2 Focus -> limit 3")
	r = H.act(st, 1, {"type": "play_card", "card_uid": third, "target_id": 2})
	ok(r, "third weapon allowed with 2 Focus")
	eq(st.players[1].weapons_played, 3, "three weapons played")
	# target 4 got hit twice (bo 1 each): 5 -> 3; target 2 hit twice: 5 -> 3
	eq(st.players[2].resilience, 3, "target 2 wounded twice")
	eq(st.players[4].resilience, 4, "target 4 wounded once")

	# Goemon: +1
	st = _combat_state(4)
	# Armor keeps a legal action in hand so auto-pass does not end Goemon's turn early.
	H.set_hand(st, 1, ["bo", "bo", "bo", "armor"])
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.set_character(st, 1, Enums.CHAR_GOEMON)
	H.make_active(st, 1)
	eq(GameRules.weapons_limit(st, st.players[1]), 2, "Goemon -> limit 2")
	ok(H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2}), "Goemon weapon 1")
	ok(H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2}), "Goemon weapon 2")
	fail(H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2}), NP.ERR_WEAPON_LIMIT_REACHED, "Goemon weapon 3 rejected")
	H.give_in_play(st, 1, "focus")
	eq(GameRules.weapons_limit(st, st.players[1]), 3, "Goemon + Focus -> limit 3")

	# 3-player game: Shogun +1, Ninja normal
	st = _combat_state(3)
	H.set_hand(st, 1, ["bo", "bo", "bo"])
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.make_active(st, 1)
	eq(GameRules.weapons_limit(st, st.players[1]), 2, "3p Shogun -> limit 2")
	eq(GameRules.weapons_limit(st, st.players[2]), 1, "3p Ninja -> limit 1")
	ok(H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2}), "3p Shogun weapon 1")
	ok(H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 3}), "3p Shogun weapon 2")
	fail(H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2}), NP.ERR_WEAPON_LIMIT_REACHED, "3p Shogun weapon 3 rejected")
	H.give_in_play(st, 1, "focus")
	eq(GameRules.weapons_limit(st, st.players[1]), 3, "3p Shogun + Focus -> limit 3")
	H.set_character(st, 1, Enums.CHAR_GOEMON)
	eq(GameRules.weapons_limit(st, st.players[1]), 4, "3p Shogun Goemon + Focus -> limit 4")


func test_damage_modifiers() -> void:
	begin("weapons: damage modifiers (Fast Draw, Musashi, Ginchiyo, minimum 1)")
	# Fast Draw: +1 per card in play
	var st = _combat_state(4)
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.give_in_play(st, 1, "fast_draw")
	H.give_in_play(st, 1, "fast_draw")
	H.make_active(st, 1)
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	ok(res, "attack with 2 Fast Draw")
	eq(st.players[2].resilience, 2, "5 - (1 + 2) = 2")
	var ar: Dictionary = H.find_event(res["events"], Events.ATTACK_RESOLVED)
	eq(int(ar.get("wounds", 0)), 3, "attack_resolved.wounds = 3")
	eq(int(ar.get("rp_lost", 0)), 3, "attack_resolved.rp_lost = 3")
	var wd: Dictionary = H.find_event(res["events"], Events.WOUNDS_DEALT)
	eq(int(wd.get("wounds", 0)), 3, "wounds_dealt.wounds = 3")
	eq(int(wd.get("rp_lost", 0)), 3, "wounds_dealt.rp_lost = 3")
	# Fast Draw on the target does not increase damage taken
	st = _combat_state(4)
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.give_in_play(st, 2, "fast_draw")
	H.give_in_play(st, 2, "fast_draw")
	H.make_active(st, 1)
	H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	eq(st.players[2].resilience, 4, "Fast Draw on the target is irrelevant to damage taken")

	# Musashi: +1 on Weapon attacks
	st = _combat_state(4)
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.set_character(st, 1, Enums.CHAR_MUSASHI)
	H.make_active(st, 1)
	H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	eq(st.players[2].resilience, 3, "Musashi Bō deals 2")
	# Musashi + 1 Fast Draw
	st = _combat_state(4)
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.set_character(st, 1, Enums.CHAR_MUSASHI)
	H.give_in_play(st, 1, "fast_draw")
	H.make_active(st, 1)
	H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	eq(st.players[2].resilience, 2, "Musashi Bō + Fast Draw = 3")

	# Ginchiyo: -1 wound (minimum 1)
	var expected := [["bo", 1, 3], ["wakizashi", 1, 3], ["kusarigama", 1, 3], ["naginata", 1, 3], ["nodachi", 2, 2]]
	for entry in expected:
		st = _combat_state(4)
		H.set_hand(st, 1, [str(entry[0])])
		H.set_hand(st, 2, ["bo"])
		H.set_hand(st, 3, ["bo"])
		H.set_hand(st, 4, ["bo"])
		H.set_character(st, 2, Enums.CHAR_GINCHIYO)
		H.make_active(st, 1)
		var r: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, str(entry[0])), "target_id": 2})
		ok(r, "attack Ginchiyo with %s" % str(entry[0]))
		eq(st.players[2].max_resilience, 4, "Ginchiyo resilience 4")
		eq(st.players[2].resilience, int(entry[2]), "%s damage vs Ginchiyo" % str(entry[0]))
	# Musashi + Nodachi (3 + 1 = 4) vs Ginchiyo -> 3
	st = _combat_state(4)
	H.set_hand(st, 1, ["nodachi", "bo"])
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	H.set_character(st, 1, Enums.CHAR_MUSASHI)
	H.set_character(st, 2, Enums.CHAR_GINCHIYO)
	eq(GameRules.weapon_damage(st, 1, 2, st.cards[H.hand_uid(st, 1, "nodachi")]), 3, "Musashi Nodachi vs Ginchiyo = 3")
	eq(GameRules.weapon_damage(st, 1, 2, st.cards[H.hand_uid(st, 1, "bo")]), 1, "Musashi Bō vs Ginchiyo = max(1, 1+1-1) = 1")
	H.give_in_play(st, 1, "fast_draw")
	eq(GameRules.weapon_damage(st, 1, 2, st.cards[H.hand_uid(st, 1, "bo")]), 2, "Musashi + Fast Draw Bō vs Ginchiyo = 2")
	eq(GameRules.weapon_damage(st, 1, 2, st.cards[H.hand_uid(st, 1, "nodachi")]), 4, "Musashi + Fast Draw Nodachi vs Ginchiyo = 4")

	# Non-weapon damage is NOT increased by Musashi
	st = _combat_state(4)
	H.set_hand(st, 1, ["battle_cry"])
	H.set_hand(st, 2, [])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, [])
	H.set_character(st, 1, Enums.CHAR_MUSASHI)
	H.give_in_play(st, 1, "fast_draw")
	H.make_active(st, 1)
	res = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "battle_cry")})
	ok(res, "Musashi plays Battle Cry")
	eq(int(st.pending.get("actor_id", -1)), 3, "only player 3 responds")
	res = H.act(st, 3, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND})
	ok(res, "player 3 takes the Battle Cry wound")
	eq(st.players[3].resilience, 4, "Battle Cry wound is 1 even for Musashi with Fast Draw")


func test_overkill_and_defeat() -> void:
	begin("weapons: overkill ignored, defeat transfers 1 Honor, defeated player is harmless")
	var st = _combat_state(4)
	H.set_hand(st, 1, ["nodachi"])
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 3, ["bo"])
	H.set_hand(st, 4, ["bo"])
	st.players[1].honor = 5
	st.players[2].honor = 3
	st.players[2].resilience = 1
	H.make_active(st, 1)
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "nodachi"), "target_id": 2})
	ok(res, "Nodachi hits a target with 1 resilience")
	eq(st.players[2].resilience, 0, "resilience floored at 0 (not negative)")
	eq(st.players[1].honor, 6, "attacker gained 1 Honor")
	eq(st.players[2].honor, 2, "defeated player lost 1 Honor")
	eq(st.status, Enums.STATUS_IN_PROGRESS, "game continues (defeated honor > 0, 3 survivors)")
	var ar: Dictionary = H.find_event(res["events"], Events.ATTACK_RESOLVED)
	eq(int(ar.get("wounds", 0)), 3, "attack_resolved.wounds = full damage")
	eq(int(ar.get("rp_lost", 0)), 1, "attack_resolved.rp_lost = actual loss (overkill ignored)")
	eq(bool(ar.get("defeated", false)), true, "attack_resolved.defeated = true")
	var wd: Dictionary = H.find_event(res["events"], Events.WOUNDS_DEALT)
	eq(int(wd.get("wounds", 0)), 3, "wounds_dealt.wounds = full damage")
	eq(int(wd.get("rp_lost", 0)), 1, "wounds_dealt.rp_lost = actual loss")
	eq(int(wd.get("rp_left", -1)), 0, "wounds_dealt.rp_left = 0")
	check(not H.find_event(res["events"], Events.PLAYER_DEFEATED, {"player_id": 2, "by_player_id": 1}).is_empty(), "player_defeated event")
	var ht: Dictionary = H.find_event(res["events"], Events.HONOR_TRANSFERRED)
	check(not ht.is_empty(), "honor_transferred event")
	eq(int(ht.get("from_id", 0)), 2, "honor_transferred.from_id")
	eq(int(ht.get("to_id", 0)), 1, "honor_transferred.to_id")
	eq(int(ht.get("amount", 0)), 1, "honor_transferred.amount")
	eq(str(ht.get("reason", "")), Events.HONOR_TRANSFER_DEFEAT, "honor_transferred.reason")
	eq(_types(res["events"]), [Events.CARD_PLAYED, Events.ATTACK_RESOLVED, Events.WOUNDS_DEALT, Events.PLAYER_DEFEATED, Events.HONOR_TRANSFERRED], "defeat event order")
	check(GameRules.is_harmless(st.players[2]), "defeated player is harmless (0 resilience)")
	check(st.players[2].hand.size() == 1, "defeated player keeps their hand")

	# Cannot attack the defeated player again
	H.set_hand(st, 3, ["bo"])
	H.make_active(st, 3)
	var fp: String = H.fingerprint(st)
	var r: Dictionary = H.act(st, 3, {"type": "play_card", "card_uid": H.hand_uid(st, 3, "bo"), "target_id": 2})
	fail(r, NP.ERR_TARGET_HARMLESS, "defeated player cannot be attacked")
	eq(H.fingerprint(st), fp, "state unchanged")

	# Empty-handed player is harmless too
	H.set_hand(st, 4, [])
	H.make_active(st, 3)
	r = H.act(st, 3, {"type": "play_card", "card_uid": H.hand_uid(st, 3, "bo"), "target_id": 4})
	fail(r, NP.ERR_TARGET_HARMLESS, "empty-handed player cannot be attacked")
