extends "res://tests/unit/test_framework.gd"

const H = preload("res://tests/unit/test_helpers.gd")
const GameEngine = preload("res://scripts/game/rules/game_engine.gd")
const GameRules = preload("res://scripts/game/rules/game_rules.gd")
const CardCatalog = preload("res://scripts/game/core/card_catalog.gd")
const Enums = preload("res://scripts/shared/enums/game_enums.gd")
const Events = preload("res://scripts/shared/events/game_events.gd")
const NP = preload("res://scripts/network/network_protocol.gd")

const ROLES_3 := [Enums.ROLE_SHOGUN, [Enums.ROLE_NINJA, 3], [Enums.ROLE_NINJA, 1]]
const ROLES_4 := [Enums.ROLE_SHOGUN, Enums.ROLE_SAMURAI, [Enums.ROLE_NINJA, 3], [Enums.ROLE_NINJA, 1]]


func run_all() -> void:
	test_start_game_validation()
	test_start_game_setup_and_determinism()
	test_parser_robustness()
	test_dispatch_and_turn_errors()
	test_pending_response_errors()
	test_discard_phase_errors()
	test_result_copies()


func _players(n: int) -> Array:
	var out: Array = []
	for i in n:
		out.append({"player_id": i + 1, "name": "P%d" % (i + 1)})
	return out


## Deterministic 4p state with fixed roles, cleared hands, no pending, p1 in Play phase.
func _fresh_4(honors: Array = [5, 3, 3, 3]):
	var st = H.start_state(4, 77)
	H.set_roles(st, ROLES_4)
	for i in 4:
		st.players[i + 1].honor = int(honors[i])
	H.set_all_characters(st, Enums.CHAR_MUSASHI)
	for pid in st.seat_order:
		H.set_hand(st, int(pid), [])
	st.discard.clear()
	H.make_active(st, 1)
	return st


func _expect_fail(st, pid: int, action: Variant, code: String, label: String, rng: RandomNumberGenerator = null) -> Dictionary:
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var finished_before: bool = st.status == Enums.STATUS_FINISHED
	var res: Dictionary = H.act(st, pid, action, rng)
	eq(bool(res.get("success", true)), false, "success=false: %s" % label)
	eq(str(res.get("code", "")), code, "code %s: %s" % [code, label])
	check(str(res.get("message", "")) != "", "message non-empty: %s" % label)
	eq(res.get("events", [1]), [], "events empty: %s" % label)
	eq(int(res.get("revision", -1)), rev, "result revision unchanged: %s" % label)
	eq(bool(res.get("finished", not finished_before)), finished_before, "result.finished: %s" % label)
	eq(H.fingerprint(st), fp, "state fingerprint unchanged: %s" % label)
	eq(st.revision, rev, "state revision unchanged: %s" % label)
	return res


func _expect_ok(st, pid: int, action: Variant, label: String, rng: RandomNumberGenerator = null) -> Dictionary:
	var rev: int = st.revision
	var res: Dictionary = H.act(st, pid, action, rng)
	eq(bool(res.get("success", false)), true, "success=true: %s (code=%s)" % [label, str(res.get("code", ""))])
	eq(str(res.get("code", "x")), "", "code empty: %s" % label)
	eq(str(res.get("message", "x")), "", "message empty: %s" % label)
	check(typeof(res.get("events", null)) == TYPE_ARRAY, "events is Array: %s" % label)
	check((res.get("events", []) as Array).size() > 0, "events non-empty: %s" % label)
	eq(int(res.get("revision", -1)), rev + 1, "result revision = old + 1: %s" % label)
	eq(st.revision, rev + 1, "state revision bumped: %s" % label)
	eq(bool(res.get("finished", true)), st.status == Enums.STATUS_FINISHED, "result.finished mirrors status: %s" % label)
	eq(JSON.stringify(res.get("result", {})), JSON.stringify(st.result), "result mirrors state.result: %s" % label)
	return res


# =====================================================================================
# start_game VALIDATION
# =====================================================================================

func _start_fail(players: Array, label: String) -> void:
	var res: Dictionary = GameEngine.start_game(players, H.new_rng(1))
	eq(bool(res.get("ok", true)), false, "ok=false: %s" % label)
	eq(str(res.get("code", "")), NP.ERR_INVALID_PAYLOAD, "code INVALID_PAYLOAD: %s" % label)
	eq(res.get("state", "not-null"), null, "state=null: %s" % label)
	eq(res.get("events", [1]), [], "events=[]: %s" % label)
	check(str(res.get("message", "")) != "", "message non-empty: %s" % label)


func test_start_game_validation() -> void:
	begin("robustness: start_game rejects invalid player lists and missing RNG")
	_start_fail([], "0 players")
	_start_fail([{"player_id": 1, "name": "A"}, {"player_id": 2, "name": "B"}], "2 players")
	_start_fail(_players(8), "8 players")
	_start_fail([{"player_id": 1, "name": "A"}, {"player_id": 1, "name": "B"}, {"player_id": 2, "name": "C"}], "duplicate ids")
	_start_fail([{"player_id": 1, "name": "A"}, {"player_id": 2, "name": "B"}, {"player_id": 1, "name": "C"}], "duplicate id at the end")
	_start_fail([{"player_id": 0, "name": "A"}, {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}], "id 0")
	_start_fail([{"player_id": -1, "name": "A"}, {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}], "negative id")
	_start_fail([{"player_id": "1", "name": "A"}, {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}], "string id")
	_start_fail([{"player_id": 1.0, "name": "A"}, {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}], "float id")
	_start_fail([{"player_id": 1, "name": 123}, {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}], "non-string name")
	_start_fail([{"player_id": 1, "name": null}, {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}], "null name")
	_start_fail([{"player_id": 1}, {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}], "missing name")
	_start_fail([{"name": "A"}, {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}], "missing id")
	_start_fail(["P1", {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}], "entry is a String")
	_start_fail([null, {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}], "entry is null")
	_start_fail([42, {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}], "entry is int")

	# Missing RNG
	var players: Array = _players(3)
	var no_rng: Dictionary = GameEngine.start_game(players, null)
	eq(bool(no_rng.get("ok", true)), false, "rng=null -> ok=false")
	eq(str(no_rng.get("code", "")), NP.ERR_INVALID_PAYLOAD, "rng=null -> INVALID_PAYLOAD")
	eq(no_rng.get("state", "not-null"), null, "rng=null -> state=null")
	eq(no_rng.get("events", [1]), [], "rng=null -> events=[]")

	# Valid minimal call
	var ok_res: Dictionary = GameEngine.start_game(players, H.new_rng(5))
	eq(bool(ok_res.get("ok", false)), true, "valid 3-player call ok=true")
	eq(str(ok_res.get("code", "x")), "", "valid call code empty")
	eq(str(ok_res.get("message", "x")), "", "valid call message empty")
	check(ok_res.get("state", null) != null, "valid call returns state")


func test_start_game_setup_and_determinism() -> void:
	begin("robustness: start_game deck/hand/role invariants and seed determinism")
	for n in range(3, 8):
		var res: Dictionary = GameEngine.start_game(_players(n), H.new_rng(700 + n))
		eq(bool(res.get("ok", false)), true, "%dp start ok" % n)
		var st = res["state"]
		var events: Array = res["events"]
		eq(st.player_count, n, "%dp player_count" % n)
		eq(st.seat_order, _ids(n), "%dp seat_order = input order" % n)
		eq(st.status, Enums.STATUS_IN_PROGRESS, "%dp status in_progress" % n)
		eq(st.revision, 1, "%dp revision 1" % n)
		eq(st.result, {}, "%dp result {}" % n)
		eq(st.final_defeat, {}, "%dp final_defeat {}" % n)
		eq(st.pending, {}, "%dp pending {}" % n)
		eq(st.turn.turn_number, 1, "%dp turn_number 1" % n)
		eq(st.turn.phase, Enums.PHASE_PLAY, "%dp opening turn reached Play phase" % n)
		eq(st.turn.active_player_id, st.shogun_id, "%dp Shogun is the active player" % n)
		check(st.has_player(st.shogun_id), "%dp shogun_id is a real player" % n)
		eq(st.discard, [], "%dp discard empty" % n)

		# events
		eq(str(events[0].get("type", "")), Events.GAME_STARTED, "%dp first event game_started" % n)
		eq(int(events[0].get("player_count", -1)), n, "%dp game_started.player_count" % n)
		eq(int(events[0].get("shogun_id", -1)), st.shogun_id, "%dp game_started.shogun_id" % n)
		eq(str(events[events.size() - 1].get("type", "")), Events.PHASE_CHANGED, "%dp last event is phase_changed" % n)
		eq(str(events[events.size() - 1].get("phase", "")), Enums.PHASE_PLAY, "%dp last phase is play" % n)

		# roles and characters
		var roles: Dictionary = {}
		var shoguns := 0
		var chars: Dictionary = {}
		var ninja_stars: Array = []
		for pid in st.seat_order:
			var p = st.players[pid]
			eq(str(p.name), "P%d" % int(pid), "%dp p%d name" % [n, pid])
			eq(int(p.seat), st.seat_order.find(pid), "%dp p%d seat" % [n, pid])
			eq(str(p.team), CardCatalog.team_of_role(p.role), "%dp p%d team matches role" % [n, pid])
			check(p.max_resilience == 4 or p.max_resilience == 5, "%dp p%d max_resilience 4 or 5" % [n, pid])
			eq(int(p.resilience), int(p.max_resilience), "%dp p%d starts at full Resilience" % [n, pid])
			var cdef: Dictionary = CardCatalog.get_character(p.character)
			check(not cdef.is_empty(), "%dp p%d known character" % [n, pid])
			eq(int(p.max_resilience), int(cdef.get("resilience", 0)), "%dp p%d Resilience matches character" % [n, pid])
			eq(int(p.honor), CardCatalog.starting_honor(n, p.role == Enums.ROLE_SHOGUN), "%dp p%d starting Honor" % [n, pid])
			eq(p.in_play, [], "%dp p%d in_play empty" % [n, pid])
			eq(int(p.weapons_played), 0, "%dp p%d weapons_played 0" % [n, pid])
			check(not chars.has(p.character), "%dp character %s unique" % [n, str(p.character)])
			chars[p.character] = true
			roles[p.role] = int(roles.get(p.role, 0)) + 1
			if p.role == Enums.ROLE_SHOGUN:
				shoguns += 1
			if p.role == Enums.ROLE_NINJA:
				check(p.ninja_stars >= 1 and p.ninja_stars <= 3, "%dp p%d ninja stars 1..3" % [n, pid])
				check(not ninja_stars.has(p.ninja_stars), "%dp p%d ninja stars unique among ninjas" % [n, pid])
				ninja_stars.append(p.ninja_stars)
			else:
				eq(int(p.ninja_stars), 0, "%dp p%d non-ninja has 0 stars" % [n, pid])
		eq(shoguns, 1, "%dp exactly one Shogun" % n)
		var expected: Dictionary = CardCatalog.ROLE_SETS[n]
		eq(int(roles.get(Enums.ROLE_SHOGUN, 0)), int(expected["shogun"]), "%dp Shogun count" % n)
		eq(int(roles.get(Enums.ROLE_SAMURAI, 0)), int(expected["samurai"]), "%dp Samurai count" % n)
		eq(int(roles.get(Enums.ROLE_NINJA, 0)), int(expected["ninja"]), "%dp Ninja count" % n)
		eq(int(roles.get(Enums.ROLE_RONIN, 0)), int(expected["ronin"]), "%dp Ronin count" % n)
		eq(ninja_stars.size(), int(expected["ninja"]), "%dp ninja stars assigned to every Ninja" % n)

		# cards: 90 unique uids, every zone accounted for
		eq(st.cards.size(), 90, "%dp 90 card objects" % n)
		var seen: Dictionary = {}
		var total_in_hands := 0
		var shogun_idx: int = st.seat_order.find(st.shogun_id)
		var shogun = st.players[st.shogun_id]
		var shogun_draws: int = GameRules.draw_count(st, shogun)
		for uid in st.deck.cards:
			check(not seen.has(uid), "%dp deck uid %d unique" % [n, int(uid)])
			seen[uid] = true
		for uid in st.discard:
			check(not seen.has(uid), "%dp discard uid unique" % [n, int(uid)])
			seen[uid] = true
		for pid in st.seat_order:
			var p = st.players[pid]
			for uid in p.hand:
				check(not seen.has(uid), "%dp hand uid unique" % n)
				seen[uid] = true
				total_in_hands += 1
			for uid in p.in_play:
				check(not seen.has(uid), "%dp in_play uid unique" % n)
				seen[uid] = true
		eq(seen.size(), 90, "%dp all 90 cards are in exactly one zone" % n)
		eq(st.deck.size() + st.discard.size() + total_in_hands, 90, "%dp deck + discard + hands = 90" % n)
		for uid in seen.keys():
			check(int(uid) >= 1 and int(uid) <= 90, "%dp uid in 1..90" % n)
			check(not st.card_def(int(uid)).is_empty(), "%dp card def exists" % n)

		# initial hand sizes by seat offset from the Shogun + Shogun's opening draws
		var expected_hands_total := 0
		for offset in n:
			var pid: int = int(st.seat_order[(shogun_idx + offset) % n])
			var p2 = st.players[pid]
			var base: int = CardCatalog.initial_hand_size(n, offset)
			expected_hands_total += base
			if pid == st.shogun_id:
				eq(p2.hand.size(), base + shogun_draws, "%dp Shogun hand = %d + %d opening draws" % [n, base, shogun_draws])
			else:
				eq(p2.hand.size(), base, "%dp seat +%d hand = %d" % [n, offset, base])
		eq(st.deck.size(), 90 - expected_hands_total - shogun_draws, "%dp deck = 90 - dealt - opening draws" % n)
		var drawn_ev: Dictionary = H.find_event(events, Events.CARD_DRAWN, {"player_id": st.shogun_id, "count": shogun_draws})
		check(not drawn_ev.is_empty(), "%dp opening card_drawn count = %d" % [n, shogun_draws])

	# Determinism with equal seeds
	var a: Dictionary = GameEngine.start_game(_players(5), H.new_rng(4242))
	var b: Dictionary = GameEngine.start_game(_players(5), H.new_rng(4242))
	eq(H.fingerprint(a["state"]), H.fingerprint(b["state"]), "same seed -> identical state fingerprint")
	eq(JSON.stringify(a["events"]), JSON.stringify(b["events"]), "same seed -> identical events")
	# Different seed -> different state
	var c: Dictionary = GameEngine.start_game(_players(5), H.new_rng(4243))
	check(H.fingerprint(a["state"]) != H.fingerprint(c["state"]), "different seed -> different state")


func _ids(n: int) -> Array:
	var out: Array = []
	for i in n:
		out.append(i + 1)
	return out


# =====================================================================================
# ACTION PARSER
# =====================================================================================

func test_parser_robustness() -> void:
	begin("robustness: ActionParser rejects malformed actions without mutating the state")
	var st = _fresh_4()
	# p1 must not be Nobunaga for the use_ability tests; give p1 a couple of cards
	H.set_character(st, 1, Enums.CHAR_MUSASHI)
	H.set_hand(st, 1, ["armor", "parry"])
	var armor_uid: int = H.hand_uid(st, 1, "armor")

	_expect_fail(st, 1, "end_turn", NP.ERR_INVALID_PAYLOAD, "action is a String")
	_expect_fail(st, 1, 123, NP.ERR_INVALID_PAYLOAD, "action is an int")
	_expect_fail(st, 1, null, NP.ERR_INVALID_PAYLOAD, "action is null")
	_expect_fail(st, 1, [], NP.ERR_INVALID_PAYLOAD, "action is an Array")
	_expect_fail(st, 1, {}, NP.ERR_INVALID_PAYLOAD, "action has no type")
	_expect_fail(st, 1, {"type": 5}, NP.ERR_INVALID_PAYLOAD, "type is int")
	_expect_fail(st, 1, {"type": null}, NP.ERR_INVALID_PAYLOAD, "type is null")
	_expect_fail(st, 1, {"type": ["end_turn"]}, NP.ERR_INVALID_PAYLOAD, "type is Array")
	_expect_fail(st, 1, {"type": "teleport"}, NP.ERR_UNKNOWN_ACTION, "unknown type teleport")
	_expect_fail(st, 1, {"type": ""}, NP.ERR_UNKNOWN_ACTION, "empty type")
	_expect_fail(st, 1, {"type": "END_TURN"}, NP.ERR_UNKNOWN_ACTION, "type is case-sensitive")
	_expect_fail(st, 1, {"type": "play_card"}, NP.ERR_INVALID_PAYLOAD, "play_card without card_uid")
	_expect_fail(st, 1, {"type": "play_card", "card_uid": "5"}, NP.ERR_INVALID_PAYLOAD, "play_card string card_uid")
	_expect_fail(st, 1, {"type": "play_card", "card_uid": 1.5}, NP.ERR_INVALID_PAYLOAD, "play_card float card_uid")
	_expect_fail(st, 1, {"type": "play_card", "card_uid": null}, NP.ERR_INVALID_PAYLOAD, "play_card null card_uid")
	_expect_fail(st, 1, {"type": "play_card", "card_uid": armor_uid, "target_id": "2"}, NP.ERR_INVALID_PAYLOAD, "play_card string target_id")
	_expect_fail(st, 1, {"type": "play_card", "card_uid": armor_uid, "target_id": null}, NP.ERR_INVALID_PAYLOAD, "play_card null target_id")
	_expect_fail(st, 1, {"type": "play_card", "card_uid": armor_uid, "mode": 5}, NP.ERR_INVALID_PAYLOAD, "play_card int mode")
	_expect_fail(st, 1, {"type": "play_card", "card_uid": armor_uid, "mode": "bogus"}, NP.ERR_INVALID_PAYLOAD, "play_card unknown mode")
	_expect_fail(st, 1, {"type": "play_card", "card_uid": armor_uid, "property_uid": "x"}, NP.ERR_INVALID_PAYLOAD, "play_card string property_uid")
	_expect_fail(st, 1, {"type": "play_card", "card_uid": 999999, "mode": "hand"}, NP.ERR_CARD_NOT_IN_HAND, "valid parse, unknown card")
	_expect_fail(st, 1, {"type": "use_ability"}, NP.ERR_INVALID_PAYLOAD, "use_ability without ability")
	_expect_fail(st, 1, {"type": "use_ability", "ability": 5}, NP.ERR_INVALID_PAYLOAD, "use_ability int ability")
	_expect_fail(st, 1, {"type": "use_ability", "ability": "teleport"}, NP.ERR_ABILITY_UNAVAILABLE, "use_ability unknown name")
	_expect_fail(st, 1, {"type": "discard_card"}, NP.ERR_INVALID_PAYLOAD, "discard_card without card_uid")
	_expect_fail(st, 1, {"type": "discard_card", "card_uid": "x"}, NP.ERR_INVALID_PAYLOAD, "discard_card string card_uid")
	_expect_fail(st, 1, {"type": "discard_card", "card_uid": null}, NP.ERR_INVALID_PAYLOAD, "discard_card null card_uid")
	_expect_fail(st, 1, {"type": "respond"}, NP.ERR_INVALID_DECISION, "respond without decision")
	_expect_fail(st, 1, {"type": "respond", "decision": 5}, NP.ERR_INVALID_DECISION, "respond int decision")
	_expect_fail(st, 1, {"type": "respond", "decision": null}, NP.ERR_INVALID_DECISION, "respond null decision")
	_expect_fail(st, 1, {"type": "respond", "decision": "take_wound", "card_uid": "x"}, NP.ERR_INVALID_PAYLOAD, "respond string card_uid")
	_expect_fail(st, 1, {"type": "respond", "decision": "take_wound", "card_uid": 1.5}, NP.ERR_INVALID_PAYLOAD, "respond float card_uid")
	_expect_fail(st, 1, {"type": "respond", "decision": "take_wound"}, NP.ERR_NOT_APPLICABLE, "respond with no pending")
	_expect_fail(st, 1, {"type": "respond", "decision": "take_wound", "card_uid": null}, NP.ERR_NOT_APPLICABLE, "respond null card_uid accepted as -1")
	# Null player / null state checks
	var null_state: Dictionary = GameEngine.apply_action(null, 1, {"type": "end_turn"}, H.new_rng(1))
	eq(bool(null_state.get("success", true)), false, "null state: success=false")
	eq(str(null_state.get("code", "")), NP.ERR_INVALID_PAYLOAD, "null state: INVALID_PAYLOAD")
	eq(null_state.get("events", [1]), [], "null state: events []")
	eq(int(null_state.get("revision", -1)), 0, "null state: revision 0")
	eq(null_state.get("result", {"x": 1}), {}, "null state: result {}")
	_expect_fail(st, 99, {"type": "end_turn"}, NP.ERR_INVALID_TARGET, "unknown player id")
	_expect_fail(st, 0, {"type": "end_turn"}, NP.ERR_INVALID_TARGET, "player id 0")
	_expect_fail(st, 99, {"type": "bogus"}, NP.ERR_INVALID_TARGET, "unknown player checked before parsing")


# =====================================================================================
# DISPATCH / TURN ERRORS
# =====================================================================================

func test_dispatch_and_turn_errors() -> void:
	begin("robustness: dispatch and turn-order validation")
	var st = _fresh_4()
	H.set_character(st, 1, Enums.CHAR_MUSASHI)
	H.set_hand(st, 1, ["armor", "parry"])
	H.set_hand(st, 2, ["armor"])
	H.set_hand(st, 3, [])
	H.set_hand(st, 4, [])
	var p1_armor: int = H.hand_uid(st, 1, "armor")
	var p1_parry: int = H.hand_uid(st, 1, "parry")
	var p2_armor: int = H.hand_uid(st, 2, "armor")
	H.make_active(st, 1)

	# Wrong turn: checked before the card hand / Parry checks
	_expect_fail(st, 2, {"type": "play_card", "card_uid": p2_armor}, NP.ERR_NOT_YOUR_TURN, "non-active play_card (own card)")
	_expect_fail(st, 2, {"type": "play_card", "card_uid": 999999}, NP.ERR_NOT_YOUR_TURN, "non-active play_card unknown card")
	_expect_fail(st, 2, {"type": "play_card", "card_uid": p1_parry}, NP.ERR_NOT_YOUR_TURN, "non-active play_card of a Parry")
	_expect_fail(st, 2, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW}, NP.ERR_NOT_YOUR_TURN, "non-active use_ability")
	_expect_fail(st, 2, {"type": "end_turn"}, NP.ERR_NOT_YOUR_TURN, "non-active end_turn")
	_expect_fail(st, 2, {"type": "discard_card", "card_uid": p2_armor}, NP.ERR_NOT_YOUR_TURN, "non-active discard_card")
	_expect_fail(st, 99, {"type": "end_turn"}, NP.ERR_INVALID_TARGET, "unknown player")

	# Active player, but before the card lookup
	_expect_fail(st, 1, {"type": "play_card", "card_uid": p2_armor}, NP.ERR_CARD_NOT_IN_HAND, "card in another player's hand")
	_expect_fail(st, 1, {"type": "play_card", "card_uid": 0}, NP.ERR_CARD_NOT_IN_HAND, "card_uid 0")
	_expect_fail(st, 1, {"type": "play_card", "card_uid": -7}, NP.ERR_CARD_NOT_IN_HAND, "negative card_uid")
	_expect_fail(st, 1, {"type": "play_card", "card_uid": 999999}, NP.ERR_CARD_NOT_IN_HAND, "unknown card_uid")
	_expect_fail(st, 1, {"type": "play_card", "card_uid": p1_parry}, NP.ERR_PARRY_NOT_ACTIVE, "Parry cannot be played actively")
	_expect_fail(st, 1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW}, NP.ERR_ABILITY_UNAVAILABLE, "non-Nobunaga ability")
	_expect_fail(st, 1, {"type": "use_ability", "ability": "whatever"}, NP.ERR_ABILITY_UNAVAILABLE, "unknown ability")
	_expect_fail(st, 1, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND}, NP.ERR_NOT_APPLICABLE, "respond with no pending (active)")
	_expect_fail(st, 2, {"type": "respond", "decision": Enums.DECISION_DECLINE}, NP.ERR_NOT_APPLICABLE, "respond with no pending (other)")
	_expect_fail(st, 1, {"type": "discard_card", "card_uid": p1_armor}, NP.ERR_INVALID_DISCARD, "discard_card in Play phase")
	# Use ability in a non-Play phase is rejected
	st.turn.phase = Enums.PHASE_DISCARD
	_expect_fail(st, 1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW}, NP.ERR_ABILITY_UNAVAILABLE, "ability outside Play phase")
	st.turn.phase = Enums.PHASE_PLAY
	# Play card outside Play phase
	st.turn.phase = Enums.PHASE_DRAW
	_expect_fail(st, 1, {"type": "play_card", "card_uid": p1_armor}, NP.ERR_NOT_APPLICABLE, "play_card outside Play phase")
	st.turn.phase = Enums.PHASE_PLAY

	# Applying a legal end_turn with rng=null uses an internal RNG (no crash)
	var st2 = _fresh_4()
	H.set_hand(st2, 2, ["armor"])
	var deck_before: int = st2.deck.size()
	var res: Dictionary = _expect_ok(st2, 1, {"type": "end_turn"}, "end_turn with rng=null", null)
	eq(st2.turn.active_player_id, 2, "turn passed to p2")
	eq(st2.turn.phase, Enums.PHASE_PLAY, "p2 reached Play")
	eq(st2.players[2].hand.size(), 3, "p2 kept 1 card and drew 2")
	eq(st2.deck.size(), deck_before - 2, "deck -2")
	check(H.find_event(res["events"], Events.TURN_ENDED, {"player_id": 1}).size() > 0 or not H.find_event(res["events"], Events.TURN_ENDED, {"player_id": 1}).is_empty(), "turn_ended emitted")
	check(not H.find_event(res["events"], Events.CARD_DRAWN, {"player_id": 2, "count": 2}).is_empty(), "card_drawn count 2")


# =====================================================================================
# PENDING RESPONSES
# =====================================================================================

func test_pending_response_errors() -> void:
	begin("robustness: pending response validation (parry, weapon parry, Jujutsu, Battle Cry)")
	# --- Parry: decline then invalid responses ---
	var st = _fresh_4()
	H.set_character(st, 1, Enums.CHAR_NOBUNAGA)  # no Musashi +1 damage: Bō hits for exactly 1
	H.set_hand(st, 1, ["bo", "armor"])
	H.set_hand(st, 2, ["parry", "armor"])
	H.set_hand(st, 3, ["armor"])
	H.set_hand(st, 4, ["armor"])
	_expect_ok(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2}, "p1 plays Bō on p2")
	eq(str(st.pending.get("type", "")), Enums.PENDING_PARRY, "pending parry")
	eq(int(st.pending.get("actor_id", -1)), 2, "actor 2")
	eq(GameEngine.get_pending_options(st, 2), [Enums.DECISION_PARRY, Enums.DECISION_DECLINE], "p2 options: parry, decline")
	eq(GameEngine.get_pending_options(st, 1), [], "p1 has no options")
	eq(GameEngine.get_pending_options(st, 3), [], "p3 has no options")
	var p2_parry: int = H.hand_uid(st, 2, "parry")
	var p2_armor: int = H.hand_uid(st, 2, "armor")
	var p1_armor: int = H.hand_uid(st, 1, "armor")
	var p3_armor: int = H.hand_uid(st, 3, "armor")

	# Any non-respond action while pending is blocked
	_expect_fail(st, 1, {"type": "play_card", "card_uid": p1_armor}, NP.ERR_PENDING_RESPONSE, "play_card while pending")
	_expect_fail(st, 1, {"type": "end_turn"}, NP.ERR_PENDING_RESPONSE, "end_turn while pending")
	_expect_fail(st, 1, {"type": "discard_card", "card_uid": p1_armor}, NP.ERR_PENDING_RESPONSE, "discard_card while pending")
	_expect_fail(st, 1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW}, NP.ERR_PENDING_RESPONSE, "use_ability while pending")
	_expect_fail(st, 2, {"type": "play_card", "card_uid": p2_armor}, NP.ERR_PENDING_RESPONSE, "actor tries play_card instead of respond")
	_expect_fail(st, 2, {"type": "end_turn"}, NP.ERR_PENDING_RESPONSE, "actor tries end_turn instead of respond")
	# Only the pending actor may respond
	_expect_fail(st, 1, {"type": "respond", "decision": Enums.DECISION_DECLINE}, NP.ERR_NOT_PENDING_ACTOR, "non-actor respond (attacker)")
	_expect_fail(st, 3, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": p3_armor}, NP.ERR_NOT_PENDING_ACTOR, "non-actor respond (third player)")
	_expect_fail(st, 99, {"type": "respond", "decision": Enums.DECISION_DECLINE}, NP.ERR_INVALID_TARGET, "unknown player respond")
	# Invalid decisions for a parry pending
	_expect_fail(st, 2, {"type": "respond", "decision": "nonsense"}, NP.ERR_INVALID_DECISION, "unknown decision")
	_expect_fail(st, 2, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND}, NP.ERR_INVALID_DECISION, "take_wound on parry pending")
	_expect_fail(st, 2, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": p2_parry}, NP.ERR_INVALID_DECISION, "discard_weapon on parry pending")
	_expect_fail(st, 2, {"type": "respond", "decision": Enums.DECISION_LOSE_HONOR}, NP.ERR_INVALID_DECISION, "lose_honor on parry pending")
	_expect_fail(st, 2, {"type": "respond", "decision": Enums.DECISION_TAKE_DISCARD}, NP.ERR_INVALID_DECISION, "take_discard on parry pending")
	_expect_fail(st, 2, {"type": "respond", "decision": Enums.DECISION_WEAPON_PARRY, "card_uid": p2_armor}, NP.ERR_INVALID_DECISION, "weapon_parry as non-Hanzō")
	_expect_fail(st, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": p2_armor}, NP.ERR_INVALID_DECISION, "parry with a non-Parry card")
	_expect_fail(st, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": p3_armor}, NP.ERR_CARD_NOT_IN_HAND, "parry with a card of another player")
	_expect_fail(st, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": -1}, NP.ERR_CARD_NOT_IN_HAND, "parry with card_uid -1")
	_expect_fail(st, 2, {"type": "respond", "decision": Enums.DECISION_PARRY}, NP.ERR_CARD_NOT_IN_HAND, "parry without card_uid")
	_expect_fail(st, 2, {"type": "respond", "decision": 5}, NP.ERR_INVALID_DECISION, "non-string decision")
	# State is intact after all rejected responses
	check(not st.pending.is_empty(), "pending still active after rejections")
	eq(int(st.pending.get("actor_id", -1)), 2, "pending actor still 2")
	eq(st.players[2].hand.size(), 2, "p2 still holds 2 cards")
	eq(st.players[2].resilience, 5, "p2 not wounded yet")
	# Decline resolves the hit
	var res: Dictionary = _expect_ok(st, 2, {"type": "respond", "decision": Enums.DECISION_DECLINE}, "p2 declines to parry")
	eq(st.pending, {}, "pending cleared")
	eq(st.players[2].resilience, 4, "p2 took 1 wound from Bō")
	eq(st.players[2].hand.size(), 2, "p2 kept both cards")
	check(not H.find_event(res["events"], Events.ATTACK_RESOLVED, {"parried": false, "wounds": 1, "rp_lost": 1, "defeated": false}).is_empty(), "attack_resolved hit")
	# p1 may still play cards this turn: Armor goes in front of the owner
	_expect_ok(st, 1, {"type": "play_card", "card_uid": p1_armor}, "p1 plays Armor after the resolved attack")
	check(st.players[1].in_play.has(p1_armor), "Armor is in play in front of p1")
	eq(st.players[1].hand.size(), 0, "p1 hand is empty after playing Armor")

	# --- Parry with an actual Parry card ---
	var stp = _fresh_4()
	H.set_hand(stp, 1, ["bo", "armor"])
	H.set_hand(stp, 2, ["parry"])
	H.set_hand(stp, 3, [])
	H.set_hand(stp, 4, [])
	H.set_character(stp, 2, Enums.CHAR_MUSASHI)
	_expect_ok(stp, 1, {"type": "play_card", "card_uid": H.hand_uid(stp, 1, "bo"), "target_id": 2}, "p1 attacks p2 who has only Parry")
	eq(GameEngine.get_pending_options(stp, 2), [Enums.DECISION_PARRY, Enums.DECISION_DECLINE], "p2 options with a Parry card")
	var parry_uid: int = H.hand_uid(stp, 2, "parry")
	var res_p: Dictionary = _expect_ok(stp, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": parry_uid}, "p2 parries")
	eq(stp.pending, {}, "pending cleared after parry")
	eq(stp.players[2].resilience, 5, "no wound after parry")
	eq(stp.players[2].hand.size(), 0, "Parry spent")
	check(stp.discard.has(parry_uid), "Parry is in the discard pile")
	eq(H.event_types(res_p["events"]), [Events.PARRY_PLAYED, Events.CARD_DISCARDED, Events.ATTACK_RESOLVED], "parry events")
	eq(bool(H.find_event(res_p["events"], Events.ATTACK_RESOLVED).get("parried", false)), true, "attack_resolved.parried = true")

	# --- Hanzō: weapon_parry validation ---
	# Case A: Hanzō has ["parry", "armor"] (no Weapon) -> no weapon_parry option
	var sth = _fresh_4()
	H.set_character(sth, 2, Enums.CHAR_HANZO)
	H.set_hand(sth, 1, ["wakizashi"])
	H.set_hand(sth, 2, ["parry", "armor"])
	H.set_hand(sth, 3, [])
	H.set_hand(sth, 4, [])
	_expect_ok(sth, 1, {"type": "play_card", "card_uid": H.hand_uid(sth, 1, "wakizashi"), "target_id": 2}, "p1 attacks Hanzō")
	eq(str(sth.pending.get("type", "")), Enums.PENDING_PARRY, "pending parry for Hanzō")
	eq(GameEngine.get_pending_options(sth, 2), [Enums.DECISION_PARRY, Enums.DECISION_DECLINE], "Hanzō without a Weapon: no weapon_parry option")
	var h_armor: int = H.hand_uid(sth, 2, "armor")
	var h_parry: int = H.hand_uid(sth, 2, "parry")
	_expect_fail(sth, 2, {"type": "respond", "decision": Enums.DECISION_WEAPON_PARRY, "card_uid": h_armor}, NP.ERR_INVALID_DECISION, "Hanzō weapon_parry with Armor is invalid")
	_expect_fail(sth, 2, {"type": "respond", "decision": Enums.DECISION_WEAPON_PARRY, "card_uid": 999999}, NP.ERR_CARD_NOT_IN_HAND, "Hanzō weapon_parry with unknown card")
	_expect_fail(sth, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": h_armor}, NP.ERR_INVALID_DECISION, "Hanzō parry with Armor is invalid")
	_expect_ok(sth, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": h_parry}, "Hanzō parries with Parry")
	eq(sth.players[2].resilience, 4, "Hanzō (max 4) not wounded after Parry")
	_expect_fail(sth, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": h_armor}, NP.ERR_NOT_APPLICABLE, "respond after pending resolved")

	# Case B: Hanzō has ["parry", "bo"] + Weapon -> weapon_parry option, parry by Weapon works
	var sth2 = _fresh_4()
	H.set_character(sth2, 2, Enums.CHAR_HANZO)
	H.set_hand(sth2, 1, ["wakizashi"])
	H.set_hand(sth2, 2, ["parry", "bo"])
	H.set_hand(sth2, 3, [])
	H.set_hand(sth2, 4, [])
	_expect_ok(sth2, 1, {"type": "play_card", "card_uid": H.hand_uid(sth2, 1, "wakizashi"), "target_id": 2}, "p1 attacks Hanzō again")
	eq(GameEngine.get_pending_options(sth2, 2), [Enums.DECISION_PARRY, Enums.DECISION_WEAPON_PARRY, Enums.DECISION_DECLINE], "Hanzō with Weapon: weapon_parry option available")
	var h2_parry: int = H.hand_uid(sth2, 2, "parry")
	var h2_bo: int = H.hand_uid(sth2, 2, "bo")
	_expect_fail(sth2, 2, {"type": "respond", "decision": Enums.DECISION_WEAPON_PARRY, "card_uid": h2_parry}, NP.ERR_INVALID_DECISION, "Hanzō weapon_parry with a Parry card")
	var res_h: Dictionary = _expect_ok(sth2, 2, {"type": "respond", "decision": Enums.DECISION_WEAPON_PARRY, "card_uid": h2_bo}, "Hanzō parries with a Weapon")
	eq(sth2.players[2].resilience, 4, "Hanzō (max 4) not wounded by weapon_parry")
	check(sth2.discard.has(h2_bo), "Weapon is in the discard pile")
	check(sth2.players[2].hand.has(h2_parry), "Parry card still in hand")
	var pp: Dictionary = H.find_event(res_h["events"], Events.PARRY_PLAYED)
	eq(bool(pp.get("weapon_parry", false)), true, "parry_played.weapon_parry = true")
	eq(str(H.find_event(res_h["events"], Events.CARD_DISCARDED).get("reason", "")), Events.DISCARD_WEAPON_PARRY, "card_discarded.reason = weapon_parry")
	eq(bool(H.find_event(res_h["events"], Events.ATTACK_RESOLVED).get("parried", false)), true, "attack parried")

	# Case C: Hanzō with only 1 card that is a Weapon (not enough cards) -> no weapon_parry
	var sth3 = _fresh_4()
	H.set_character(sth3, 2, Enums.CHAR_HANZO)
	H.set_hand(sth3, 1, ["wakizashi"])
	H.set_hand(sth3, 2, ["bo"])
	H.set_hand(sth3, 3, [])
	H.set_hand(sth3, 4, [])
	eq(sth3.players[2].resilience, 4, "Hanzō starts at 4 Resilience")
	# No parry option at all -> the attack resolves immediately (no pending, no prompt)
	_expect_ok(sth3, 1, {"type": "play_card", "card_uid": H.hand_uid(sth3, 1, "wakizashi"), "target_id": 2}, "p1 attacks Hanzō with a single Weapon in hand")
	eq(sth3.pending, {}, "single Weapon: no parry prompt, attack resolved immediately")
	# Musashi's Wakizashi: 1 + 1 = 2 wounds
	eq(sth3.players[2].resilience, 2, "Hanzō 4 -> 2 (Wakizashi 1 + Musashi 1)")
	eq(GameEngine.get_pending_options(sth3, 2), [], "no pending options for Hanzō")
	_expect_fail(sth3, 2, {"type": "respond", "decision": Enums.DECISION_WEAPON_PARRY, "card_uid": H.hand_uid(sth3, 2, "bo")}, NP.ERR_NOT_APPLICABLE, "Hanzō cannot weapon-parry with a single card in hand (nothing pending)")

	# --- Jujutsu queue: take_wound / discard_weapon validation ---
	var stj = _fresh_4()
	H.set_hand(stj, 1, ["jujutsu", "armor"])
	H.set_hand(stj, 2, ["armor"])            # no Weapon -> only take_wound
	H.set_hand(stj, 3, ["bo", "armor"])
	H.set_hand(stj, 4, ["parry"])            # no Weapon, only take_wound
	_expect_ok(stj, 1, {"type": "play_card", "card_uid": H.hand_uid(stj, 1, "jujutsu")}, "p1 plays Jujutsu")
	eq(str(stj.pending.get("type", "")), Enums.PENDING_JUJUTSU, "pending jujutsu")
	eq(int(stj.pending.get("actor_id", -1)), 2, "queue starts with p2")
	eq(GameEngine.get_pending_options(stj, 2), [Enums.DECISION_TAKE_WOUND], "p2 without a Weapon: take_wound only")
	eq(GameEngine.get_pending_options(stj, 3), [], "p3 is not the pending actor yet")
	var j_armor2: int = H.hand_uid(stj, 2, "armor")
	var j_armor3: int = H.hand_uid(stj, 3, "armor")
	var j_bo3: int = H.hand_uid(stj, 3, "bo")
	_expect_fail(stj, 2, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": j_armor2}, NP.ERR_INVALID_DECISION, "Jujutsu: Armor is not a Weapon")
	_expect_fail(stj, 2, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": j_bo3}, NP.ERR_CARD_NOT_IN_HAND, "Jujutsu: weapon of another player")
	_expect_fail(stj, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": j_armor2}, NP.ERR_INVALID_DECISION, "Jujutsu: parry decision invalid")
	_expect_fail(stj, 2, {"type": "respond", "decision": Enums.DECISION_DECLINE}, NP.ERR_INVALID_DECISION, "Jujutsu: decline invalid")
	_expect_fail(stj, 2, {"type": "respond", "decision": Enums.DECISION_LOSE_HONOR}, NP.ERR_INVALID_DECISION, "Jujutsu: lose_honor invalid")
	_expect_fail(stj, 3, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND}, NP.ERR_NOT_PENDING_ACTOR, "Jujutsu: p3 cannot answer out of order")
	_expect_ok(stj, 2, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND}, "p2 takes the Jujutsu wound")
	eq(stj.players[2].resilience, 4, "p2 5 -> 4")
	eq(int(stj.pending.get("actor_id", -1)), 3, "queue moves to p3")
	eq(GameEngine.get_pending_options(stj, 3), [Enums.DECISION_DISCARD_WEAPON, Enums.DECISION_TAKE_WOUND], "p3 with a Weapon: both options")
	_expect_fail(stj, 3, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": j_armor3}, NP.ERR_INVALID_DECISION, "p3 discard_weapon with Armor")
	_expect_fail(stj, 3, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": 999999}, NP.ERR_CARD_NOT_IN_HAND, "p3 discard_weapon with unknown card")
	var res_j: Dictionary = _expect_ok(stj, 3, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": j_bo3}, "p3 discards a Weapon for Jujutsu")
	eq(stj.players[3].resilience, 5, "p3 not wounded")
	eq(stj.players[3].hand.size(), 1, "p3 has Armor left")
	check(stj.discard.has(j_bo3), "Bō is in the discard pile")
	eq(str(H.find_event(res_j["events"], Events.CARD_DISCARDED).get("reason", "")), Events.DISCARD_JUJUTSU, "card_discarded.reason = jujutsu")
	eq(int(stj.pending.get("actor_id", -1)), 4, "queue moves to p4")
	eq(GameEngine.get_pending_options(stj, 4), [Enums.DECISION_TAKE_WOUND], "p4 (Parry only): take_wound only")
	_expect_fail(stj, 4, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": H.hand_uid(stj, 4, "parry")}, NP.ERR_INVALID_DECISION, "p4 discard_weapon with Parry card")
	_expect_ok(stj, 4, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND}, "p4 takes the Jujutsu wound")
	eq(stj.pending, {}, "Jujutsu resolved")
	eq(stj.players[4].resilience, 4, "p4 5 -> 4")
	eq(stj.players[1].resilience, 5, "p1 untouched")
	_expect_ok(stj, 1, {"type": "end_turn"}, "turn can end after Jujutsu resolved")

	# --- Battle Cry queue ---
	var stb = _fresh_4()
	H.set_hand(stb, 1, ["battle_cry", "armor"])
	H.set_hand(stb, 2, ["parry", "armor"])
	H.set_hand(stb, 3, ["armor"])
	H.set_hand(stb, 4, ["parry"])
	_expect_ok(stb, 1, {"type": "play_card", "card_uid": H.hand_uid(stb, 1, "battle_cry")}, "p1 plays Battle Cry")
	eq(str(stb.pending.get("type", "")), Enums.PENDING_BATTLE_CRY, "pending battle_cry")
	eq(int(stb.pending.get("actor_id", -1)), 2, "actor 2")
	eq(GameEngine.get_pending_options(stb, 2), [Enums.DECISION_PARRY, Enums.DECISION_TAKE_WOUND], "p2 options")
	var b_parry2: int = H.hand_uid(stb, 2, "parry")
	var b_armor2: int = H.hand_uid(stb, 2, "armor")
	_expect_fail(stb, 2, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": b_armor2}, NP.ERR_INVALID_DECISION, "Battle Cry: discard_weapon invalid")
	_expect_fail(stb, 2, {"type": "respond", "decision": Enums.DECISION_DECLINE}, NP.ERR_INVALID_DECISION, "Battle Cry: decline invalid")
	_expect_fail(stb, 2, {"type": "respond", "decision": Enums.DECISION_LOSE_HONOR}, NP.ERR_INVALID_DECISION, "Battle Cry: lose_honor invalid")
	_expect_fail(stb, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": b_armor2}, NP.ERR_INVALID_DECISION, "Battle Cry: parry with Armor")
	_expect_fail(stb, 2, {"type": "respond", "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": b_armor2}, NP.ERR_INVALID_DECISION, "Battle Cry: discard_weapon invalid again")
	_expect_fail(stb, 2, {"type": "respond", "decision": Enums.DECISION_WEAPON_PARRY, "card_uid": b_parry2}, NP.ERR_INVALID_DECISION, "Battle Cry: weapon_parry as non-Hanzō")
	var res_b: Dictionary = _expect_ok(stb, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": b_parry2}, "p2 parries the Battle Cry")
	eq(stb.players[2].resilience, 5, "p2 not wounded")
	eq(stb.players[2].hand.size(), 1, "p2 spent the Parry")
	eq(int(stb.pending.get("actor_id", -1)), 3, "queue moves to p3")
	eq(H.event_types(res_b["events"]), [Events.PARRY_PLAYED, Events.CARD_DISCARDED], "Battle Cry parry events")
	eq(GameEngine.get_pending_options(stb, 3), [Enums.DECISION_TAKE_WOUND], "p3 without Parry: take_wound only")
	_expect_ok(stb, 3, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND}, "p3 takes the wound")
	eq(stb.players[3].resilience, 4, "p3 5 -> 4")
	eq(int(stb.pending.get("actor_id", -1)), 4, "queue moves to p4")
	eq(GameEngine.get_pending_options(stb, 4), [Enums.DECISION_PARRY, Enums.DECISION_TAKE_WOUND], "p4 has Parry option")
	_expect_fail(stb, 4, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": H.hand_uid(stb, 2, "armor")}, NP.ERR_CARD_NOT_IN_HAND, "p4 parry with p2's card")
	_expect_ok(stb, 4, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND}, "p4 takes the wound")
	eq(stb.pending, {}, "Battle Cry resolved")
	eq(stb.players[4].resilience, 4, "p4 5 -> 4")
	eq(stb.players[1].resilience, 5, "source is unaffected")


# =====================================================================================
# DISCARD PHASE
# =====================================================================================

func test_discard_phase_errors() -> void:
	begin("robustness: Discard phase flow and rejections")
	var st = _fresh_4()
	H.set_hand(st, 1, ["armor", "armor", "armor", "armor", "armor", "parry", "parry", "parry", "parry"])
	H.set_hand(st, 2, [])
	H.set_hand(st, 3, [])
	H.set_hand(st, 4, [])
	H.make_active(st, 1)
	eq(st.players[1].hand.size(), 9, "p1 holds 9 cards")
	_expect_fail(st, 1, {"type": "discard_card", "card_uid": int(st.players[1].hand[0])}, NP.ERR_INVALID_DISCARD, "discard in Play phase")
	_expect_fail(st, 2, {"type": "discard_card", "card_uid": 999999}, NP.ERR_NOT_YOUR_TURN, "non-active discard")
	# end_turn with 9 cards enters Discard phase instead of passing the turn
	var res: Dictionary = _expect_ok(st, 1, {"type": "end_turn"}, "end_turn with 9 cards -> Discard phase")
	eq(st.turn.phase, Enums.PHASE_DISCARD, "phase = discard")
	eq(st.turn.active_player_id, 1, "still p1's turn")
	check(not H.find_event(res["events"], Events.PHASE_CHANGED, {"player_id": 1, "phase": Enums.PHASE_DISCARD}).is_empty(), "phase_changed discard")
	check(H.find_event(res["events"], Events.TURN_ENDED).is_empty(), "turn not ended yet")
	# Cannot end the turn with too many cards
	_expect_fail(st, 1, {"type": "end_turn"}, NP.ERR_HAND_TOO_LARGE, "end_turn in Discard with 9 cards")
	_expect_fail(st, 1, {"type": "discard_card", "card_uid": 999999}, NP.ERR_CARD_NOT_IN_HAND, "discard unknown card")
	_expect_fail(st, 1, {"type": "discard_card", "card_uid": 0}, NP.ERR_CARD_NOT_IN_HAND, "discard card_uid 0")
	_expect_fail(st, 1, {"type": "discard_card", "card_uid": -3}, NP.ERR_CARD_NOT_IN_HAND, "discard negative card_uid")
	_expect_fail(st, 2, {"type": "discard_card", "card_uid": 1}, NP.ERR_NOT_YOUR_TURN, "non-active discard in Discard phase")
	_expect_fail(st, 1, {"type": "play_card", "card_uid": int(st.players[1].hand[0])}, NP.ERR_NOT_APPLICABLE, "play_card in Discard phase")
	# Discard one by one
	var uid1: int = int(st.players[1].hand[0])
	var res1: Dictionary = _expect_ok(st, 1, {"type": "discard_card", "card_uid": uid1}, "discard 1st excess card")
	eq(st.players[1].hand.size(), 8, "hand 8")
	eq(st.turn.phase, Enums.PHASE_DISCARD, "still Discard (8 > 7)")
	check(st.discard.has(uid1), "card moved to discard")
	eq(str(H.find_event(res1["events"], Events.CARD_DISCARDED).get("reason", "")), Events.DISCARD_EXCESS, "reason excess")
	check(H.find_event(res1["events"], Events.TURN_ENDED).is_empty(), "turn continues while hand > 7")
	var uid2: int = int(st.players[1].hand[0])
	var res2: Dictionary = _expect_ok(st, 1, {"type": "discard_card", "card_uid": uid2}, "discard 2nd excess card -> passes turn")
	eq(st.players[1].hand.size(), 7, "hand 7")
	check(st.discard.has(uid2), "2nd card in discard")
	eq(st.turn.active_player_id, 2, "turn passed to p2")
	eq(st.turn.phase, Enums.PHASE_PLAY, "p2 in Play phase")
	eq(st.players[2].hand.size(), 2, "p2 drew 2 during their Draw phase")
	check(not H.find_event(res2["events"], Events.TURN_ENDED, {"player_id": 1}).is_empty(), "turn_ended for p1")
	check(H.count_events(res2["events"], Events.GAME_FINISHED) == 0, "no game_finished")
	eq(GameEngine.get_pending_options(st, 1), [], "p1 has no pending options")

	# In Play phase with <= 7 cards end_turn passes directly to the next player (no Discard phase)
	var st2 = _fresh_4()
	H.set_hand(st2, 1, ["armor"])
	H.set_hand(st2, 2, [])
	H.set_hand(st2, 3, [])
	H.set_hand(st2, 4, [])
	var res3: Dictionary = _expect_ok(st2, 1, {"type": "end_turn"}, "end_turn with 1 card")
	eq(st2.turn.active_player_id, 2, "turn passed to p2")
	eq(st2.turn.phase, Enums.PHASE_PLAY, "p2 in Play phase")
	check(H.find_event(res3["events"], Events.PHASE_CHANGED, {"phase": Enums.PHASE_DISCARD}).is_empty(), "no discard phase for p1")
	# If somehow in Discard phase with <= 7 cards: discard is rejected, end_turn passes
	var st3 = _fresh_4()
	H.set_hand(st3, 1, ["armor"])
	H.set_hand(st3, 2, [])
	H.set_hand(st3, 3, [])
	H.set_hand(st3, 4, [])
	st3.turn.phase = Enums.PHASE_DISCARD
	_expect_fail(st3, 1, {"type": "discard_card", "card_uid": H.hand_uid(st3, 1, "armor")}, NP.ERR_INVALID_DISCARD, "nothing to discard at 1 card")
	_expect_ok(st3, 1, {"type": "end_turn"}, "end_turn from Discard phase with <= 7 cards")
	eq(st3.turn.active_player_id, 2, "turn passed to p2")
	eq(st3.turn.phase, Enums.PHASE_PLAY, "p2 in Play phase")


# =====================================================================================
# RESULT / EVENT COPIES
# =====================================================================================

func test_result_copies() -> void:
	begin("robustness: ActionResult events/result are copies, not references to the state")
	var st = _fresh_4([1, 3, 3, 3])
	H.set_hand(st, 1, ["armor"])
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 3, [])
	H.set_hand(st, 4, [])
	st.players[1].resilience = 1
	H.make_active(st, 2)
	var log_before: int = st.event_log.size()
	var res: Dictionary = H.act(st, 2, {"type": "play_card", "card_uid": H.hand_uid(st, 2, "bo"), "target_id": 1})
	eq(bool(res.get("success", false)), true, "p2 defeats p1 at 1 Honor")
	eq(st.status, Enums.STATUS_FINISHED, "game finished")
	eq(bool(res.get("finished", false)), true, "result.finished = true")
	check(not (res.get("result", {}) as Dictionary).is_empty(), "result payload present")
	eq(H.count_events(res["events"], Events.GAME_FINISHED), 1, "event payload has game_finished")
	# Mutating the returned payloads must not touch the authoritative state
	var event_count: int = (res["events"] as Array).size()
	(res["events"] as Array).clear()
	eq(st.event_log.size(), log_before + event_count, "state.event_log unaffected by clearing result events")
	eq(H.count_events(st.event_log, Events.GAME_FINISHED), 1, "state still logged game_finished once")
	(res["result"] as Dictionary)["winner_team"] = "hacked"
	(res["result"] as Dictionary)["players"] = []
	check(str(st.result.get("winner_team", "")) != "hacked", "state.result unaffected by mutating the returned result")
	check(not (st.result.get("players", []) as Array).is_empty(), "state.result.players intact")
	eq(JSON.stringify(res.get("result", {})), JSON.stringify(res.get("result", {})), "sanity")
	# Failed action on a finished state returns a deep copy of the result too
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var fail_res: Dictionary = H.act(st, 2, {"type": "end_turn"})
	eq(str(fail_res.get("code", "")), NP.ERR_GAME_OVER, "rejected after finish with GAME_OVER")
	eq(bool(fail_res.get("finished", false)), true, "failure payload finished = true")
	check(not (fail_res.get("result", {}) as Dictionary).is_empty(), "failure payload carries the final result")
	(fail_res.get("result", {}) as Dictionary)["winner_team"] = "hacked2"
	check(str(st.result.get("winner_team", "")) != "hacked2", "failure payload result is a copy")
	eq(H.fingerprint(st), fp, "rejected action did not mutate the finished state")
	eq(st.revision, rev, "rejected action did not bump revision")
