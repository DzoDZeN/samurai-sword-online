extends "res://tests/unit/test_framework.gd"

const H = preload("res://tests/unit/test_helpers.gd")
const Enums = preload("res://scripts/shared/enums/game_enums.gd")
const Events = preload("res://scripts/shared/events/game_events.gd")
const NP = preload("res://scripts/network/network_protocol.gd")

const ROLES_4 := [Enums.ROLE_SHOGUN, Enums.ROLE_SAMURAI, [Enums.ROLE_NINJA, 3], [Enums.ROLE_NINJA, 1]]
const ROLES_3 := [Enums.ROLE_SHOGUN, [Enums.ROLE_NINJA, 2], [Enums.ROLE_NINJA, 1]]


func run_all() -> void:
	test_turn_passes_clockwise()
	test_draw_counts()
	test_ieyasu_draw_choice()
	test_recover_phase()
	test_discard_phase_hand_limit()
	test_turn_guards()


func _neutral_state(n: int = 4) -> Variant:
	var st = H.start_state(n, 17)
	if n == 3:
		H.set_roles(st, ROLES_3)
	elif n == 4:
		H.set_roles(st, ROLES_4)
	H.set_all_characters(st, Enums.CHAR_NOBUNAGA)
	return st


func test_turn_passes_clockwise() -> void:
	begin("turn flow: end_turn passes to the next seat clockwise and resets weapons")
	var st = _neutral_state(4)
	var active: int = int(st.seat_order[1])
	H.make_active(st, active)
	H.set_hand(st, active, ["bo"])
	st.players[active].weapons_played = 2
	var next_id: int = int(st.seat_order[2])
	H.set_hand(st, next_id, ["bo"])
	st.players[next_id].weapons_played = 3
	var next_hand_before: int = st.players[next_id].hand.size()
	var deck_before: int = st.deck.size()
	var rev_before: int = st.revision
	var res: Dictionary = H.act(st, active, {"type": "end_turn"})
	ok(res, "end_turn in play phase with hand <= 7")
	eq(st.revision, rev_before + 1, "revision +1")
	eq(int(res["revision"]), st.revision, "result revision matches state")
	eq(st.turn.active_player_id, next_id, "turn passed to the next clockwise player")
	eq(st.turn.phase, Enums.PHASE_PLAY, "next player reached the play phase")
	eq(st.players[next_id].hand.size(), next_hand_before + 2, "next player drew 2 cards")
	eq(st.deck.size(), deck_before - 2, "deck decreased by 2")
	eq(st.players[next_id].weapons_played, 0, "next player's weapon counter reset")
	eq(st.players[active].weapons_played, 2, "previous player's counter untouched by other turns")
	var evs: Array = res["events"]
	check(not H.find_event(evs, Events.TURN_ENDED, {"player_id": active}).is_empty(), "turn_ended event")
	var ts: Dictionary = H.find_event(evs, Events.TURN_STARTED, {"player_id": next_id})
	check(not ts.is_empty(), "turn_started event for next player")
	eq(int(ts.get("turn_number", 0)), 2, "turn_number incremented")
	check(not H.find_event(evs, Events.CARD_DRAWN, {"player_id": next_id, "count": 2}).is_empty(), "card_drawn event")
	check(not H.find_event(evs, Events.PHASE_CHANGED, {"player_id": next_id, "phase": Enums.PHASE_PLAY}).is_empty(), "play phase event")

	# Wrap around from the last seat to the first
	H.make_active(st, int(st.seat_order[3]))
	H.set_hand(st, int(st.seat_order[3]), ["bo"])
	H.set_hand(st, int(st.seat_order[0]), ["bo"])
	st.players[int(st.seat_order[0])].weapons_played = 4
	var res2: Dictionary = H.act(st, int(st.seat_order[3]), {"type": "end_turn"})
	ok(res2, "end_turn from the last seat")
	eq(st.turn.active_player_id, int(st.seat_order[0]), "wrap-around to the first seat")
	eq(st.turn.turn_number, 3, "turn number keeps increasing")
	eq(st.players[int(st.seat_order[0])].weapons_played, 0, "next (first) player weapons reset")
	eq(st.players[int(st.seat_order[0])].hand.size(), 3, "first seat drew 2 cards")
	eq(st.turn.phase, Enums.PHASE_PLAY, "play phase after wrap-around")


func test_draw_counts() -> void:
	begin("turn flow: Draw count (base 2, Hideyoshi +1, 3p Shogun +1)")
	# Normal 4-player player draws 2
	var st = _neutral_state(4)
	var pid: int = int(st.seat_order[1])
	var h0: int = st.players[pid].hand.size()
	var r: Dictionary = H.prepare_turn_start(st, pid)
	ok(r, "normal turn start")
	eq(st.turn.active_player_id, pid, "active player")
	eq(st.players[pid].hand.size(), h0 + 2, "normal draw is 2")
	check(not H.find_event(r["events"], Events.CARD_DRAWN, {"player_id": pid, "count": 2}).is_empty(), "card_drawn count 2")

	# Hideyoshi draws 3
	st = _neutral_state(4)
	pid = int(st.seat_order[1])
	H.set_character(st, pid, Enums.CHAR_HIDEYOSHI)
	h0 = st.players[pid].hand.size()
	r = H.prepare_turn_start(st, pid)
	ok(r, "Hideyoshi turn start")
	eq(st.players[pid].hand.size(), h0 + 3, "Hideyoshi draws 3")
	check(not H.find_event(r["events"], Events.CARD_DRAWN, {"player_id": pid, "count": 3}).is_empty(), "Hideyoshi card_drawn count 3")

	# 3-player Shogun draws 3, plain Ninja draws 2
	st = _neutral_state(3)
	var shogun_id: int = st.shogun_id
	h0 = st.players[shogun_id].hand.size()
	r = H.prepare_turn_start(st, shogun_id)
	ok(r, "3p shogun turn start")
	eq(st.turn.active_player_id, shogun_id, "shogun active")
	eq(st.players[shogun_id].hand.size(), h0 + 3, "3p shogun draws 3")
	check(not H.find_event(r["events"], Events.CARD_DRAWN, {"player_id": shogun_id, "count": 3}).is_empty(), "3p shogun card_drawn count 3")

	var ninja_id: int = -1
	for seat_pid in st.seat_order:
		if int(seat_pid) != shogun_id:
			ninja_id = int(seat_pid)
			break
	h0 = st.players[ninja_id].hand.size()
	r = H.prepare_turn_start(st, ninja_id)
	ok(r, "3p ninja turn start")
	eq(st.turn.active_player_id, ninja_id, "ninja active")
	eq(st.players[ninja_id].hand.size(), h0 + 2, "3p ninja draws 2")
	check(not H.find_event(r["events"], Events.CARD_DRAWN, {"player_id": ninja_id, "count": 2}).is_empty(), "3p ninja card_drawn count 2")

	# 3-player Shogun Hideyoshi draws 4
	st = _neutral_state(3)
	shogun_id = st.shogun_id
	H.set_character(st, shogun_id, Enums.CHAR_HIDEYOSHI)
	h0 = st.players[shogun_id].hand.size()
	r = H.prepare_turn_start(st, shogun_id)
	ok(r, "3p Hideyoshi shogun turn start")
	eq(st.players[shogun_id].hand.size(), h0 + 4, "3p Hideyoshi shogun draws 4")
	check(not H.find_event(r["events"], Events.CARD_DRAWN, {"player_id": shogun_id, "count": 4}).is_empty(), "3p Hideyoshi shogun card_drawn count 4")


func test_ieyasu_draw_choice() -> void:
	begin("turn flow: Ieyasu may take the top discard card as first draw")
	# Empty discard: normal draw, no pending
	var st = _neutral_state(4)
	var ieyasu_id: int = int(st.seat_order[1])
	H.set_character(st, ieyasu_id, Enums.CHAR_IEYASU)
	H.set_hand(st, ieyasu_id, ["bo"])
	H.make_active(st, int(st.seat_order[0]))
	H.set_hand(st, int(st.seat_order[0]), ["bo"])
	eq(st.discard.size(), 0, "discard is empty")
	var h0: int = st.players[ieyasu_id].hand.size()
	var deck_before: int = st.deck.size()
	var r: Dictionary = H.act(st, int(st.seat_order[0]), {"type": "end_turn"})
	ok(r, "end_turn before Ieyasu with empty discard")
	eq(st.turn.active_player_id, ieyasu_id, "Ieyasu is active")
	eq(st.pending, {}, "no pending when discard is empty")
	eq(st.turn.phase, Enums.PHASE_PLAY, "normal draw -> play phase")
	eq(st.players[ieyasu_id].hand.size(), h0 + 2, "Ieyasu drew 2 from deck")
	eq(st.deck.size(), deck_before - 2, "deck -2")
	check(H.find_event(r["events"], Events.CARD_TAKEN_FROM_DISCARD).is_empty(), "no discard take event")

	# Non-empty discard, take_discard: 1 from discard + 1 from deck
	st = _neutral_state(4)
	ieyasu_id = int(st.seat_order[1])
	H.set_character(st, ieyasu_id, Enums.CHAR_IEYASU)
	var top_uid: int = H.discard_card(st, "parry")
	H.set_hand(st, ieyasu_id, ["bo"])
	eq(st.discard.size(), 1, "one card in discard")
	H.make_active(st, int(st.seat_order[0]))
	H.set_hand(st, int(st.seat_order[0]), ["bo"])
	var rng: RandomNumberGenerator = H.new_rng(5)
	var h_before: int = st.players[ieyasu_id].hand.size()
	var deck0: int = st.deck.size()
	var rev0: int = st.revision
	r = H.act(st, int(st.seat_order[0]), {"type": "end_turn"}, rng)
	ok(r, "end_turn -> Ieyasu's draw phase pauses for the choice")
	eq(st.turn.active_player_id, ieyasu_id, "Ieyasu active")
	eq(st.pending.get("type", ""), Enums.PENDING_IEYASU_DRAW, "pending ieyasu_draw")
	eq(int(st.pending.get("actor_id", -1)), ieyasu_id, "pending actor is Ieyasu")
	eq(int(st.pending.get("ctx", {}).get("draws", 0)), 2, "pending draws = 2")
	eq(st.turn.phase, Enums.PHASE_DRAW, "still in draw phase while waiting")
	eq(st.players[ieyasu_id].hand.size(), h_before, "no cards drawn yet")
	var opts: Array = H.GameEngine.get_pending_options(st, ieyasu_id)
	eq(opts, [Enums.DECISION_TAKE_DISCARD, Enums.DECISION_DRAW_DECK], "options for Ieyasu")
	eq(H.GameEngine.get_pending_options(st, int(st.seat_order[0])), [], "no options for other players")
	# Wrong player cannot respond
	var rev_pending: int = st.revision
	var bad: Dictionary = H.act(st, int(st.seat_order[0]), {"type": "respond", "decision": Enums.DECISION_DRAW_DECK}, rng)
	fail(bad, NP.ERR_NOT_PENDING_ACTOR, "other player cannot answer Ieyasu's choice")
	eq(st.revision, rev_pending, "failed respond does not bump revision")
	# Take the discard card
	var res: Dictionary = H.act(st, ieyasu_id, {"type": "respond", "decision": Enums.DECISION_TAKE_DISCARD}, rng)
	ok(res, "take_discard")
	eq(st.pending, {}, "pending cleared")
	eq(st.turn.phase, Enums.PHASE_PLAY, "play phase after the choice")
	eq(st.players[ieyasu_id].hand.size(), h_before + 2, "Ieyasu got 2 cards total")
	check(st.players[ieyasu_id].hand.has(top_uid), "top discard card is now in Ieyasu's hand")
	eq(st.discard.size(), 0, "discard card was removed")
	eq(st.deck.size(), deck0 - 1, "only 1 card drawn from deck")
	check(not H.find_event(res["events"], Events.CARD_TAKEN_FROM_DISCARD, {"player_id": ieyasu_id}).is_empty(), "card_taken_from_discard event")
	check(not H.find_event(res["events"], Events.CARD_DRAWN, {"player_id": ieyasu_id, "count": 1}).is_empty(), "remaining 1 card drawn from deck")
	eq(str(res["events"][0].get("type", "")), Events.CARD_TAKEN_FROM_DISCARD, "take discard happens first")

	# Non-empty discard, draw_deck: both from deck, discard untouched
	st = _neutral_state(4)
	ieyasu_id = int(st.seat_order[1])
	H.set_character(st, ieyasu_id, Enums.CHAR_IEYASU)
	top_uid = H.discard_card(st, "parry")
	H.set_hand(st, ieyasu_id, ["bo"])
	H.make_active(st, int(st.seat_order[0]))
	H.set_hand(st, int(st.seat_order[0]), ["bo"])
	h_before = st.players[ieyasu_id].hand.size()
	deck0 = st.deck.size()
	rng = H.new_rng(5)
	r = H.act(st, int(st.seat_order[0]), {"type": "end_turn"}, rng)
	ok(r, "end_turn -> pending")
	res = H.act(st, ieyasu_id, {"type": "respond", "decision": Enums.DECISION_DRAW_DECK}, rng)
	ok(res, "draw_deck")
	eq(st.pending, {}, "pending cleared after draw_deck")
	eq(st.players[ieyasu_id].hand.size(), h_before + 2, "Ieyasu drew 2 from deck")
	eq(st.deck.size(), deck0 - 2, "deck -2")
	eq(st.discard.size(), 1, "discard untouched")
	eq(st.discard[0], top_uid, "discard card still on discard")
	eq(st.turn.phase, Enums.PHASE_PLAY, "play phase")
	check(H.find_event(res["events"], Events.CARD_TAKEN_FROM_DISCARD).is_empty(), "no discard take event")
	check(not H.find_event(res["events"], Events.CARD_DRAWN, {"player_id": ieyasu_id, "count": 2}).is_empty(), "card_drawn count 2")
	check(not st.players[ieyasu_id].hand.has(top_uid), "discard card not taken")

	# 3-player Shogun Ieyasu draws 3 (take discard + 2 from deck)
	st = _neutral_state(3)
	var shogun_id: int = st.shogun_id
	H.set_character(st, shogun_id, Enums.CHAR_IEYASU)
	H.discard_card(st, "parry")
	H.set_hand(st, shogun_id, ["bo"])
	h_before = st.players[shogun_id].hand.size()
	rng = H.new_rng(6)
	r = H.prepare_turn_start(st, shogun_id, rng)
	ok(r, "shogun Ieyasu turn starts")
	eq(st.pending.get("type", ""), Enums.PENDING_IEYASU_DRAW, "pending ieyasu_draw for 3p shogun")
	eq(int(st.pending.get("ctx", {}).get("draws", 0)), 3, "3p shogun draws 3")
	res = H.act(st, shogun_id, {"type": "respond", "decision": Enums.DECISION_TAKE_DISCARD}, rng)
	ok(res, "3p shogun Ieyasu take_discard")
	eq(st.players[shogun_id].hand.size(), h_before + 3, "3 cards total")
	check(not H.find_event(res["events"], Events.CARD_DRAWN, {"player_id": shogun_id, "count": 2}).is_empty(), "2 remaining cards from deck")


func test_recover_phase() -> void:
	begin("turn flow: Recover restores a defeated player at the start of their turn")
	var st = _neutral_state(4)
	var pid: int = int(st.seat_order[2])
	H.set_character(st, pid, Enums.CHAR_GINCHIYO)
	st.players[pid].resilience = 0
	check(H.GameRules.is_harmless(st.players[pid]), "defeated player is harmless before recovery")
	var h0: int = st.players[pid].hand.size()
	var r: Dictionary = H.prepare_turn_start(st, pid)
	ok(r, "turn started")
	eq(st.turn.active_player_id, pid, "active player")
	eq(st.players[pid].resilience, 4, "resilience restored to character value (Ginchiyo = 4)")
	eq(st.players[pid].max_resilience, 4, "max resilience 4")
	check(not H.GameRules.is_harmless(st.players[pid]), "no longer harmless (has cards)")
	var rec: Dictionary = H.find_event(r["events"], Events.RECOVERED, {"player_id": pid})
	check(not rec.is_empty(), "recovered event")
	eq(int(rec.get("amount", 0)), 4, "recovered amount")
	eq(st.players[pid].hand.size(), h0 + 2, "draw phase followed normally")
	eq(st.turn.phase, Enums.PHASE_PLAY, "play phase reached")
	var idx_rec: int = r["events"].find(rec)
	var idx_draw: int = r["events"].find(H.find_event(r["events"], Events.PHASE_CHANGED, {"phase": Enums.PHASE_DRAW, "player_id": pid}))
	check(idx_rec >= 0 and idx_draw > idx_rec, "recovered event happens before the draw phase")

	# Non-defeated player does not recover
	st = _neutral_state(4)
	pid = int(st.seat_order[1])
	var res_before: int = st.players[pid].resilience
	r = H.prepare_turn_start(st, pid)
	ok(r, "normal turn start")
	check(H.find_event(r["events"], Events.RECOVERED).is_empty(), "no recovered event for a healthy player")
	eq(st.players[pid].resilience, res_before, "resilience unchanged")


func test_discard_phase_hand_limit() -> void:
	begin("turn flow: Discard phase when hand > 7")
	var st = _neutral_state(4)
	var pid: int = int(st.seat_order[0])
	H.make_active(st, pid)
	H.set_hand(st, int(st.seat_order[1]), ["bo"])
	H.set_hand(st, pid, ["bo", "wakizashi", "shuriken", "kusarigama", "naginata", "daikyu", "nodachi", "armor", "focus"])
	eq(st.players[pid].hand.size(), 9, "9 cards in hand")
	var r: Dictionary = H.act(st, pid, {"type": "end_turn"})
	ok(r, "end_turn with 9 cards enters discard phase")
	eq(st.turn.phase, Enums.PHASE_DISCARD, "phase is discard")
	eq(st.turn.active_player_id, pid, "still the same active player")
	check(not H.find_event(r["events"], Events.PHASE_CHANGED, {"player_id": pid, "phase": Enums.PHASE_DISCARD}).is_empty(), "discard phase event")
	check(H.find_event(r["events"], Events.TURN_ENDED).is_empty(), "turn not finished yet")

	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var bad: Dictionary = H.act(st, pid, {"type": "end_turn"})
	fail(bad, NP.ERR_HAND_TOO_LARGE, "cannot end turn in discard phase with > 7 cards")
	bad = H.act(st, pid, {"type": "play_card", "card_uid": H.hand_uid(st, pid, "armor"), "target_id": pid})
	fail(bad, NP.ERR_NOT_APPLICABLE, "cannot play cards in discard phase")
	bad = H.act(st, pid, {"type": "discard_card", "card_uid": 999999})
	fail(bad, NP.ERR_CARD_NOT_IN_HAND, "cannot discard a card not in hand")
	bad = H.act(st, int(st.seat_order[1]), {"type": "discard_card", "card_uid": H.hand_uid(st, pid, "bo")})
	fail(bad, NP.ERR_NOT_YOUR_TURN, "only the active player discards")
	eq(H.fingerprint(st), fp, "failed actions did not mutate state")
	eq(st.revision, rev, "failed actions did not bump revision")

	var u1: int = H.hand_uid(st, pid, "bo")
	var res: Dictionary = H.act(st, pid, {"type": "discard_card", "card_uid": u1})
	ok(res, "discard 1 card (9 -> 8)")
	eq(st.players[pid].hand.size(), 8, "hand 8")
	eq(st.turn.phase, Enums.PHASE_DISCARD, "still discard phase")
	check(st.discard.has(u1), "discarded card is in discard")
	check(not st.players[pid].hand.has(u1), "card removed from hand")
	check(not H.find_event(res["events"], Events.CARD_DISCARDED, {"player_id": pid, "reason": Events.DISCARD_EXCESS}).is_empty(), "card_discarded reason excess")
	check(H.find_event(res["events"], Events.TURN_ENDED).is_empty(), "turn still not finished")

	var u2: int = H.hand_uid(st, pid, "armor")
	res = H.act(st, pid, {"type": "discard_card", "card_uid": u2})
	ok(res, "discard 2nd card (8 -> 7) finishes the turn")
	eq(st.players[pid].hand.size(), 7, "hand 7")
	eq(st.turn.active_player_id, int(st.seat_order[1]), "turn passed to the next player")
	eq(st.turn.phase, Enums.PHASE_PLAY, "next player in play phase")
	check(not H.find_event(res["events"], Events.TURN_ENDED, {"player_id": pid}).is_empty(), "turn_ended event")
	check(not H.find_event(res["events"], Events.TURN_STARTED, {"player_id": int(st.seat_order[1])}).is_empty(), "turn_started for next player")

	# discard_card in play phase is invalid
	st = _neutral_state(4)
	H.make_active(st, int(st.seat_order[0]))
	H.set_hand(st, int(st.seat_order[0]), ["bo", "focus", "parry", "armor", "daimyo", "geisha", "breathing", "diversion"])
	# 8 cards, but still in play phase
	var uid: int = H.hand_uid(st, int(st.seat_order[0]), "bo")
	bad = H.act(st, int(st.seat_order[0]), {"type": "discard_card", "card_uid": uid})
	fail(bad, NP.ERR_INVALID_DISCARD, "discard_card only allowed in discard phase")

	# discard_card in discard phase with hand <= 7 is invalid
	st.turn.phase = Enums.PHASE_DISCARD
	H.set_hand(st, int(st.seat_order[0]), ["bo", "focus", "parry", "armor", "daimyo"])
	H.set_hand(st, int(st.seat_order[1]), ["bo"])
	uid = H.hand_uid(st, int(st.seat_order[0]), "bo")
	bad = H.act(st, int(st.seat_order[0]), {"type": "discard_card", "card_uid": uid})
	fail(bad, NP.ERR_INVALID_DISCARD, "nothing to discard when hand <= 7")

	# end_turn in discard phase with hand <= 7 finishes the turn
	var res2: Dictionary = H.act(st, int(st.seat_order[0]), {"type": "end_turn"})
	ok(res2, "end_turn in discard phase with hand <= 7")
	eq(st.turn.active_player_id, int(st.seat_order[1]), "turn passed")
	check(not H.find_event(res2["events"], Events.TURN_ENDED).is_empty(), "turn_ended emitted")


func test_turn_guards() -> void:
	begin("turn flow: guards (not your turn, pending response, invalid actions)")
	var st = _neutral_state(4)
	var p1: int = int(st.seat_order[0])
	var p2: int = int(st.seat_order[1])
	var p3: int = int(st.seat_order[2])
	H.set_hand(st, p1, ["bo"])
	H.set_hand(st, p2, ["parry"])
	H.set_hand(st, p3, ["bo"])
	H.make_active(st, p1)
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var r: Dictionary = H.act(st, p2, {"type": "end_turn"})
	fail(r, NP.ERR_NOT_YOUR_TURN, "non-active player cannot end turn")
	r = H.act(st, p2, {"type": "play_card", "card_uid": H.hand_uid(st, p2, "parry"), "target_id": p1})
	fail(r, NP.ERR_NOT_YOUR_TURN, "non-active player cannot play a card")
	r = H.act(st, p1, {"type": "dance"})
	fail(r, NP.ERR_UNKNOWN_ACTION, "unknown action type")
	r = H.act(st, p1, "end_turn")
	fail(r, NP.ERR_INVALID_PAYLOAD, "action must be a dictionary")
	r = H.act(st, p1, {"type": 3})
	fail(r, NP.ERR_INVALID_PAYLOAD, "action type must be a string")
	r = H.act(st, p1, {"type": "play_card"})
	fail(r, NP.ERR_INVALID_PAYLOAD, "play_card requires card_uid")
	r = H.act(st, p1, {"type": "play_card", "card_uid": "1"})
	fail(r, NP.ERR_INVALID_PAYLOAD, "card_uid must be int")
	r = H.act(st, p1, {"type": "play_card", "card_uid": H.hand_uid(st, p1, "bo"), "target_id": "2"})
	fail(r, NP.ERR_INVALID_PAYLOAD, "target_id must be int")
	r = H.act(st, p1, {"type": "use_ability"})
	fail(r, NP.ERR_INVALID_PAYLOAD, "use_ability requires ability string")
	r = H.act(st, p1, {"type": "respond", "decision": Enums.DECISION_DECLINE})
	fail(r, NP.ERR_NOT_APPLICABLE, "respond when nothing is pending")
	r = H.act(st, p1, {"type": "respond"})
	fail(r, NP.ERR_INVALID_DECISION, "respond requires decision")
	r = H.act(st, p1, {"type": "discard_card", "card_uid": H.hand_uid(st, p1, "bo")})
	fail(r, NP.ERR_INVALID_DISCARD, "discard_card in play phase")
	eq(H.fingerprint(st), fp, "all failed actions left the state unchanged")
	eq(st.revision, rev, "revision unchanged after failures")

	# Create a pending Parry: p1 attacks p2 with bo (adjacent, p2 has a Parry card)
	var bo_uid: int = H.hand_uid(st, p1, "bo")
	var res: Dictionary = H.act(st, p1, {"type": "play_card", "card_uid": bo_uid, "target_id": p2})
	ok(res, "attack p2")
	eq(st.pending.get("type", ""), Enums.PENDING_PARRY, "pending parry created")
	eq(int(st.pending.get("actor_id", -1)), p2, "pending actor is the target")
	fp = H.fingerprint(st)
	rev = st.revision
	r = H.act(st, p1, {"type": "end_turn"})
	fail(r, NP.ERR_PENDING_RESPONSE, "cannot end turn while a response is pending")
	r = H.act(st, p3, {"type": "respond", "decision": Enums.DECISION_DECLINE})
	fail(r, NP.ERR_NOT_PENDING_ACTOR, "another player cannot respond")
	r = H.act(st, p2, {"type": "play_card", "card_uid": H.hand_uid(st, p2, "parry"), "target_id": p1})
	fail(r, NP.ERR_PENDING_RESPONSE, "card play is not accepted while a response is pending")
	r = H.act(st, p2, {"type": "respond", "decision": "bogus"})
	fail(r, NP.ERR_INVALID_DECISION, "unknown decision")
	r = H.act(st, p2, {"type": "respond", "decision": Enums.DECISION_WEAPON_PARRY, "card_uid": 999})
	fail(r, NP.ERR_INVALID_DECISION, "non-Hanzo cannot weapon-parry")
	eq(H.fingerprint(st), fp, "failed responses left pending state unchanged")
	eq(st.revision, rev, "revision unchanged after failed responses")

	res = H.act(st, p2, {"type": "respond", "decision": Enums.DECISION_DECLINE})
	ok(res, "decline parry")
	eq(st.pending, {}, "pending cleared")
	eq(st.players[p2].resilience, st.players[p2].max_resilience - 1, "p2 took 1 wound")
	check(not H.find_event(res["events"], Events.ATTACK_RESOLVED, {"parried": false}).is_empty(), "attack resolved as hit")
