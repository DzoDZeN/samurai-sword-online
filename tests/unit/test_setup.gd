extends "res://tests/unit/test_framework.gd"

const H = preload("res://tests/unit/test_helpers.gd")
const GameEngine = preload("res://scripts/game/rules/game_engine.gd")
const CardCatalog = preload("res://scripts/game/core/card_catalog.gd")
const Enums = preload("res://scripts/shared/enums/game_enums.gd")
const Events = preload("res://scripts/shared/events/game_events.gd")
const NP = preload("res://scripts/network/network_protocol.gd")


func run_all() -> void:
	test_start_validation()
	test_admin_test_match_player_counts()
	test_setup_for_every_player_count()
	test_setup_starting_player_and_events()
	test_setup_determinism_and_independence()


func _players(n: int) -> Array:
	var out: Array = []
	for i in n:
		out.append({"player_id": i + 1, "name": "P%d" % (i + 1)})
	return out


func test_start_validation() -> void:
	begin("start_game: validation of arguments")
	var rng: RandomNumberGenerator = H.new_rng(1)
	var r0: Dictionary = GameEngine.start_game(_players(4), null)
	check(not r0["ok"], "null rng rejected")
	eq(r0["code"], NP.ERR_INVALID_PAYLOAD, "null rng error code")
	eq(r0["state"], null, "null rng -> no state")
	eq(r0["events"], [], "null rng -> no events")

	for n in [0, 1, 2, 8, 9]:
		var r: Dictionary = GameEngine.start_game(_players(n), rng)
		check(not r["ok"], "player count %d rejected" % n)
		eq(r["code"], NP.ERR_INVALID_PAYLOAD, "player count %d code" % n)
		eq(str(r["message"]), "Нужно от 3 до 7 игроков.", "player count %d message" % n)
		eq(r["state"], null, "player count %d -> no state" % n)

	var bad_entries: Array = [
		["not a dict"],
		[{"name": "A"}, {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}],
		[{"player_id": 1}, {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}],
		[{"player_id": "1", "name": "A"}, {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}],
		[{"player_id": 1, "name": 5}, {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}],
		[{"player_id": 0, "name": "A"}, {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}],
		[{"player_id": -3, "name": "A"}, {"player_id": 2, "name": "B"}, {"player_id": 3, "name": "C"}],
		[{"player_id": 1, "name": "A"}, {"player_id": 1, "name": "B"}, {"player_id": 3, "name": "C"}],
	]
	for entries in bad_entries:
		var rb: Dictionary = GameEngine.start_game(entries, rng)
		check(not rb["ok"], "bad entry rejected: %s" % str(entries))
		eq(rb["code"], NP.ERR_INVALID_PAYLOAD, "bad entry code: %s" % str(entries))
		eq(rb["state"], null, "bad entry -> no state")


## Admin test matches may start with 1..7 players (docs/game-rules.md §2.1 [И]).
func test_admin_test_match_player_counts() -> void:
	begin("start_game: admin test match allows 1..7 players")
	var rng: RandomNumberGenerator = H.new_rng(7)
	for n in [0, 8, 9]:
		var bad: Dictionary = GameEngine.start_game(_players(n), rng, true)
		check(not bad["ok"], "test match count %d rejected" % n)
		eq(bad["code"], NP.ERR_INVALID_PAYLOAD, "test match count %d code" % n)
		eq(str(bad["message"]), "Для тестовой партии нужно от 1 до 7 игроков.", "test match count %d message" % n)
		eq(bad["state"], null, "test match count %d -> no state" % n)

	# 1 player: the sole player is the Shogun with 6 Honor.
	var r1: Dictionary = GameEngine.start_game(_players(1), H.new_rng(11), true)
	check(bool(r1.get("ok", false)), "1-player test match starts: %s" % str(r1.get("message", "")))
	if bool(r1.get("ok", false)):
		var st1 = r1["state"]
		eq(st1.player_count, 1, "1p player_count")
		eq(st1.seat_order, [1], "1p seat order")
		eq(st1.shogun_id, 1, "1p shogun id")
		eq(st1.status, Enums.STATUS_IN_PROGRESS, "1p in progress")
		var p1 = st1.players[1]
		eq(p1.role, Enums.ROLE_SHOGUN, "1p sole role is shogun")
		eq(p1.team, Enums.TEAM_SHOGUN_SAMURAI, "1p team")
		eq(p1.ninja_stars, 0, "1p no ninja stars")
		eq(p1.honor, CardCatalog.starting_honor(1, true), "1p starting honor")
		eq(p1.honor, 6, "1p shogun honor 6")
		check(p1.hand.size() >= 6, "1p hand holds 4 initial + 2 drawn cards (or more after auto-pass)")
		eq(st1.cards.size(), 90, "1p all 90 card instances exist")
		check(CardCatalog.CHARACTERS.has(p1.character), "1p valid character")

	# 2 players: Shogun (5 Honor) + Ninja (3 Honor, 1..3 stars).
	for seed_value in [21, 22, 23]:
		var r2: Dictionary = GameEngine.start_game(_players(2), H.new_rng(seed_value), true)
		check(bool(r2.get("ok", false)), "2-player test match starts: %s" % str(r2.get("message", "")))
		if not bool(r2.get("ok", false)):
			continue
		var st2 = r2["state"]
		eq(st2.player_count, 2, "2p player_count")
		eq(st2.status, Enums.STATUS_IN_PROGRESS, "2p in progress")
		var roles: Array = []
		for pid in st2.seat_order:
			roles.append(st2.players[int(pid)].role)
		roles.sort()
		eq(roles, [Enums.ROLE_NINJA, Enums.ROLE_SHOGUN], "2p roles: one shogun and one ninja")
		for pid2 in st2.seat_order:
			var pp = st2.players[int(pid2)]
			if pp.role == Enums.ROLE_SHOGUN:
				eq(pp.honor, 5, "2p shogun honor 5")
			else:
				eq(pp.honor, 3, "2p ninja honor 3")
				check(int(pp.ninja_stars) >= 1 and int(pp.ninja_stars) <= 3, "2p ninja stars in 1..3")
		var shogun_p = st2.players[st2.shogun_id]
		check(shogun_p.hand.size() >= 6, "2p shogun hand holds 4 initial + 2 drawn cards (or more after auto-pass)")
		var other_id: int = 2 if st2.shogun_id == 1 else 1
		check(st2.players[other_id].hand.size() >= 5, "2p ninja hand holds 5 cards (or more after auto-pass)")
		eq(st2.cards.size(), 90, "2p all 90 card instances exist")

	# 3..7 players also start with the flag.
	for n3 in range(3, 8):
		var rn: Dictionary = GameEngine.start_game(_players(n3), H.new_rng(40 + n3), true)
		check(bool(rn.get("ok", false)), "test match with %d players starts" % n3)
		if bool(rn.get("ok", false)):
			eq(rn["state"].player_count, n3, "test match %dp player_count" % n3)


func _role_of_set(role_set: Dictionary, role: String) -> int:
	return int(role_set.get(role, 0))


func test_setup_for_every_player_count() -> void:
	begin("start_game: roles, characters, hands, deck for 3..7 players")
	for n in range(3, 8):
		var res: Dictionary = GameEngine.start_game(_players(n), H.new_rng(100 + n))
		check(bool(res.get("ok", false)), "start_game with %d players succeeded: %s" % [n, str(res.get("message", ""))])
		if not bool(res.get("ok", false)):
			continue
		var st = res["state"]
		eq(st.player_count, n, "%dp player_count" % n)
		eq(st.seat_order.size(), n, "%dp seat_order size" % n)
		for i in n:
			eq(int(st.seat_order[i]), i + 1, "%dp seat %d order" % [n, i])
		eq(st.status, Enums.STATUS_IN_PROGRESS, "%dp status in progress" % n)
		eq(st.revision, 1, "%dp revision starts at 1" % n)
		eq(st.result, {}, "%dp no result" % n)
		eq(st.pending, {}, "%dp no pending at start" % n)
		eq(st.final_defeat, {}, "%dp no final defeat" % n)
		eq(st.discard.size(), 0, "%dp empty discard" % n)

		# --- Roles ---
		var role_counts: Dictionary = {Enums.ROLE_SHOGUN: 0, Enums.ROLE_SAMURAI: 0, Enums.ROLE_NINJA: 0, Enums.ROLE_RONIN: 0}
		var ninja_stars_seen: Array = []
		var seen_chars: Dictionary = {}
		var shogun_count := 0
		for pid in st.seat_order:
			var p = st.players[int(pid)]
			check(role_counts.has(p.role), "%dp player %d has valid role" % [n, int(pid)])
			role_counts[p.role] = int(role_counts.get(p.role, 0)) + 1
			eq(p.team, CardCatalog.team_of_role(p.role), "%dp player %d team matches role" % [n, int(pid)])
			if p.role == Enums.ROLE_SHOGUN:
				shogun_count += 1
				eq(st.shogun_id, int(pid), "%dp shogun_id points to the shogun" % n)
			if p.role == Enums.ROLE_NINJA:
				check(int(p.ninja_stars) >= 1 and int(p.ninja_stars) <= 3, "%dp ninja stars in 1..3" % n)
				ninja_stars_seen.append(int(p.ninja_stars))
			else:
				eq(p.ninja_stars, 0, "%dp non-ninja has 0 stars" % n)
			# Character
			check(CardCatalog.CHARACTERS.has(p.character), "%dp player %d has valid character" % [n, int(pid)])
			check(not seen_chars.has(p.character), "%dp characters are unique" % n)
			seen_chars[p.character] = true
			var cdef: Dictionary = CardCatalog.get_character(p.character)
			eq(p.max_resilience, int(cdef["resilience"]), "%dp player %d max resilience from character" % [n, int(pid)])
			eq(p.resilience, p.max_resilience, "%dp player %d starts at full resilience" % [n, int(pid)])
			var expected_honor: int = CardCatalog.starting_honor(n, p.role == Enums.ROLE_SHOGUN)
			eq(p.honor, expected_honor, "%dp player %d starting honor" % [n, int(pid)])
			eq(p.weapons_played, 0, "%dp player %d weapons_played 0" % [n, int(pid)])
			eq(p.in_play.size(), 0, "%dp player %d no cards in play" % [n, int(pid)])
			check(bool(p.connected), "%dp player %d connected" % [n, int(pid)])
			eq(p.player_id, int(pid), "%dp player_id matches key" % n)
			eq(p.name, "P%d" % int(pid), "%dp player name preserved" % n)
		eq(shogun_count, 1, "%dp exactly one shogun" % n)
		var expected_roles: Dictionary = CardCatalog.ROLE_SETS[n]
		for role_id in role_counts.keys():
			eq(int(role_counts[role_id]), _role_of_set(expected_roles, str(role_id)), "%dp count of role %s" % [n, str(role_id)])
		# Ninja stars are distinct (drawn from [1,2,3] without replacement)
		var unique_stars: Dictionary = {}
		for s in ninja_stars_seen:
			unique_stars[int(s)] = true
		eq(unique_stars.size(), ninja_stars_seen.size(), "%dp ninja stars are distinct" % n)

		# --- Hands, deck, cards ---
		var shogun_seat: int = st.seat_order.find(st.shogun_id)
		var shogun_p = st.players[st.shogun_id]
		var expected_draw := 2
		if shogun_p.character == Enums.CHAR_HIDEYOSHI:
			expected_draw += 1
		if n == 3:
			expected_draw += 1
		var expected_hand_total := expected_draw
		var hand_total := 0
		for offset in n:
			var pid2: int = int(st.seat_order[(shogun_seat + offset) % n])
			var expected_size: int = CardCatalog.initial_hand_size(n, offset)
			if offset == 0:
				expected_size += expected_draw
			eq(st.players[pid2].hand.size(), expected_size, "%dp hand size at clockwise offset %d from shogun" % [n, offset])
			expected_hand_total += expected_size - (expected_draw if offset == 0 else 0)
			hand_total += st.players[pid2].hand.size()
		eq(hand_total, expected_hand_total, "%dp total cards in hands" % n)
		eq(st.deck.size(), 90 - expected_hand_total, "%dp deck size after initial deal and shogun draw" % n)
		eq(st.cards.size(), 90, "%dp 90 card instances created" % n)

		var seen_uids: Dictionary = {}
		for pid3 in st.seat_order:
			for uid in st.players[int(pid3)].hand:
				check(st.cards.has(int(uid)), "%dp hand uid exists in cards" % n)
				check(not seen_uids.has(int(uid)), "%dp hand uid unique" % n)
				seen_uids[int(uid)] = true
		for uid2 in st.deck.cards:
			check(st.cards.has(int(uid2)), "%dp deck uid exists in cards" % n)
			check(not seen_uids.has(int(uid2)), "%dp deck uid unique" % n)
			seen_uids[int(uid2)] = true
		eq(seen_uids.size(), 90, "%dp all 90 cards are in hands or deck" % n)
		for uid3 in st.cards.keys():
			var card = st.cards[int(uid3)]
			check(CardCatalog.CARDS.has(card.def), "%dp card def valid: %s" % [n, str(card.def)])
			eq(card.uid, int(uid3), "%dp card uid matches key" % n)

		# --- First turn belongs to the Shogun; it has already drawn ---
		eq(st.turn.active_player_id, st.shogun_id, "%dp shogun starts" % n)
		eq(st.turn.turn_number, 1, "%dp turn_number 1" % n)
		eq(st.turn.phase, Enums.PHASE_PLAY, "%dp first turn reached play phase" % n)
		eq(shogun_p.hand.size(), CardCatalog.initial_hand_size(n, 0) + expected_draw, "%dp shogun starting hand + draw" % n)
		# Characters are random per game, keep the invariant simple for the draw event
		var drawn_ev: Dictionary = H.find_event(res["events"], Events.CARD_DRAWN, {"player_id": st.shogun_id})
		check(not drawn_ev.is_empty(), "%dp shogun card_drawn event present" % n)
		if not drawn_ev.is_empty():
			eq(int(drawn_ev.get("count", 0)), expected_draw, "%dp shogun draw count" % n)


func test_setup_starting_player_and_events() -> void:
	begin("start_game: initial event sequence")
	var res: Dictionary = GameEngine.start_game(_players(4), H.new_rng(555))
	check(bool(res.get("ok", false)), "start_game ok")
	var st = res["state"]
	var evs: Array = res["events"]
	var types: Array = H.event_types(evs)
	check(not types.is_empty(), "events emitted at start")
	eq(str(evs[0].get("type", "")), Events.GAME_STARTED, "first event is game_started")
	eq(int(evs[0].get("player_count", 0)), 4, "game_started.player_count")
	eq(int(evs[0].get("shogun_id", -1)), st.shogun_id, "game_started.shogun_id")
	eq(H.count_events(evs, Events.GAME_STARTED), 1, "one game_started")
	eq(H.count_events(evs, Events.TURN_STARTED), 1, "one turn_started")
	var ts: Dictionary = H.find_event(evs, Events.TURN_STARTED)
	eq(int(ts.get("player_id", -1)), st.shogun_id, "turn_started.player_id is shogun")
	eq(int(ts.get("turn_number", -1)), 1, "turn_started.turn_number == 1")
	check(not H.find_event(evs, Events.PHASE_CHANGED, {"phase": Enums.PHASE_RECOVER}).is_empty(), "recover phase event")
	check(not H.find_event(evs, Events.PHASE_CHANGED, {"phase": Enums.PHASE_DRAW}).is_empty(), "draw phase event")
	check(not H.find_event(evs, Events.PHASE_CHANGED, {"phase": Enums.PHASE_PLAY}).is_empty(), "play phase event")
	eq(H.count_events(evs, Events.CARD_DRAWN), 1, "one card_drawn event for the shogun's draw")
	check(not H.find_event(evs, Events.CARD_DRAWN, {"player_id": st.shogun_id}).is_empty(), "card_drawn for shogun")
	check(res["events"] == st.event_log, "returned events equal state.event_log at start")
	check(st.event_log.size() == evs.size(), "event_log holds the start events")


func test_setup_determinism_and_independence() -> void:
	begin("start_game: deterministic per seed, independent states")
	var a: Dictionary = GameEngine.start_game(_players(5), H.new_rng(2024))
	var b: Dictionary = GameEngine.start_game(_players(5), H.new_rng(2024))
	var c: Dictionary = GameEngine.start_game(_players(5), H.new_rng(2025))
	check(bool(a.get("ok", false)), "seed A ok")
	check(bool(b.get("ok", false)), "seed B ok")
	check(bool(c.get("ok", false)), "seed C ok")
	var fa: String = H.fingerprint(a["state"])
	var fb: String = H.fingerprint(b["state"])
	var fc: String = H.fingerprint(c["state"])
	eq(fa, fb, "same seed produces the same game state")
	neq(fa, fc, "different seed produces a different game state")
	eq(JSON.stringify(a["events"]), JSON.stringify(b["events"]), "same seed produces the same start events")

	# Mutating one state must not affect another state created from the same seed
	var s1 = a["state"]
	var s2 = b["state"]
	var active1: int = s1.turn.active_player_id
	H.make_active(s1, active1)
	var r: Dictionary = H.act(s1, active1, {"type": "end_turn"})
	ok(r, "end_turn on first state")
	check(s1.turn.active_player_id != active1, "first state advanced")
	eq(s2.turn.active_player_id, active1, "second state unaffected")
	eq(s2.revision, 1, "second state revision unaffected")
	eq(fb, H.fingerprint(s2), "second state fingerprint unchanged")
