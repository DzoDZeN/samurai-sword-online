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
const ROLES_5 := [Enums.ROLE_SHOGUN, Enums.ROLE_SAMURAI, [Enums.ROLE_NINJA, 3], [Enums.ROLE_NINJA, 1], Enums.ROLE_RONIN]


func run_all() -> void:
	test_character_catalog()
	test_benkei()
	test_chiyome()
	test_ginchiyo()
	test_goemon()
	test_hanzo()
	test_hideyoshi()
	test_ieyasu()
	test_kojiro()
	test_musashi()
	test_nobunaga()
	test_tomoe()
	test_ushiwaka()
	test_tomoe_and_ushiwaka_order()


func _state(n: int = 4, seed_value: int = 71):
	var st = H.start_state(n, seed_value)
	match n:
		3:
			H.set_roles(st, ROLES_3)
			st.players[1].honor = 6
			st.players[2].honor = 3
			st.players[3].honor = 3
		4:
			H.set_roles(st, ROLES_4)
			st.players[1].honor = 5
			for pid in [2, 3, 4]:
				st.players[pid].honor = 3
		5:
			H.set_roles(st, ROLES_5)
			st.players[1].honor = 5
			for pid in [2, 3, 4, 5]:
				st.players[pid].honor = 3
	H.set_all_characters(st, Enums.CHAR_NOBUNAGA)
	return st


func _hand_with(st, def_id: String) -> void:
	for p in st.seat_order:
		H.set_hand(st, int(p), [def_id])


func _index_of(events: Array, event_type: String, fields: Dictionary = {}) -> int:
	for i in events.size():
		var ev: Dictionary = events[i]
		if str(ev.get("type", "")) != event_type:
			continue
		var match_all := true
		for key in fields.keys():
			if ev.get(key, null) != fields[key]:
				match_all = false
				break
		if match_all:
			return i
	return -1


func test_character_catalog() -> void:
	begin("characters: catalog has 12 unique characters with valid stats")
	eq(CardCatalog.CHARACTER_IDS.size(), 12, "12 characters")
	var seen: Dictionary = {}
	var low := 0
	var high := 0
	for cid in CardCatalog.CHARACTER_IDS:
		check(not seen.has(cid), "character id unique: %s" % cid)
		seen[cid] = true
		var c: Dictionary = CardCatalog.get_character(cid)
		check(not c.is_empty(), "character %s defined" % cid)
		check(str(c.get("name", "")) != "", "character %s has name" % cid)
		check(str(c.get("name_ru", "")) != "", "character %s has name_ru" % cid)
		check(str(c.get("text_ru", "")) != "", "character %s has text_ru" % cid)
		var res: int = int(c.get("resilience", 0))
		check(res == 4 or res == 5, "character %s resilience is 4 or 5" % cid)
		if res == 4:
			low += 1
		else:
			high += 1
	eq(low, 5, "5 characters with Resilience 4")
	eq(high, 7, "7 characters with Resilience 5")
	eq(int(CardCatalog.get_character(Enums.CHAR_BENKEI).get("resilience", 0)), 5, "Benkei 5")
	eq(int(CardCatalog.get_character(Enums.CHAR_CHIYOME).get("resilience", 0)), 4, "Chiyome 4")
	eq(int(CardCatalog.get_character(Enums.CHAR_GINCHIYO).get("resilience", 0)), 4, "Ginchiyo 4")
	eq(int(CardCatalog.get_character(Enums.CHAR_GOEMON).get("resilience", 0)), 5, "Goemon 5")
	eq(int(CardCatalog.get_character(Enums.CHAR_HANZO).get("resilience", 0)), 4, "Hanzō 4")
	eq(int(CardCatalog.get_character(Enums.CHAR_HIDEYOSHI).get("resilience", 0)), 4, "Hideyoshi 4")
	eq(int(CardCatalog.get_character(Enums.CHAR_IEYASU).get("resilience", 0)), 5, "Ieyasu 5")
	eq(int(CardCatalog.get_character(Enums.CHAR_KOJIRO).get("resilience", 0)), 5, "Kojirō 5")
	eq(int(CardCatalog.get_character(Enums.CHAR_MUSASHI).get("resilience", 0)), 5, "Musashi 5")
	eq(int(CardCatalog.get_character(Enums.CHAR_NOBUNAGA).get("resilience", 0)), 5, "Nobunaga 5")
	eq(int(CardCatalog.get_character(Enums.CHAR_TOMOE).get("resilience", 0)), 5, "Tomoe 5")
	eq(int(CardCatalog.get_character(Enums.CHAR_USHIWAKA).get("resilience", 0)), 4, "Ushiwaka 4")
	# set_character updates max and current resilience
	var st = _state(4)
	H.set_character(st, 2, Enums.CHAR_CHIYOME)
	eq(st.players[2].max_resilience, 4, "Chiyome max_resilience 4")
	eq(st.players[2].resilience, 4, "Chiyome resilience reset to 4")


func test_benkei() -> void:
	begin("characters: Benkei raises the difficulty of attacks against him by 1")
	var st = _state(4)
	_hand_with(st, "bo")
	H.set_character(st, 1, Enums.CHAR_BENKEI)
	eq(GameRules.attack_difficulty(st, 2, 1), 2, "adjacent attack on Benkei = 1 + 1 = 2")
	eq(GameRules.attack_difficulty(st, 4, 1), 2, "other neighbour attack on Benkei = 2")
	eq(GameRules.attack_difficulty(st, 3, 1), 3, "4p opposite attack on Benkei = 2 + 1 = 3")
	eq(GameRules.attack_difficulty(st, 1, 2), 1, "Benkei attacking a neighbour is normal difficulty")
	eq(GameRules.attack_difficulty(st, 1, 3), 2, "Benkei attacking opposite is normal difficulty")
	# Bō (max 1) cannot reach Benkei even from an adjacent seat; Wakizashi (max 2) can
	H.set_hand(st, 1, ["armor"])
	H.set_hand(st, 2, ["bo", "wakizashi"])
	H.make_active(st, 2)
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var r: Dictionary = H.act(st, 2, {"type": "play_card", "card_uid": H.hand_uid(st, 2, "bo"), "target_id": 1})
	fail(r, NP.ERR_TARGET_TOO_FAR, "Bō (difficulty 1) cannot hit Benkei (difficulty 2)")
	eq(H.fingerprint(st), fp, "rejected attack did not mutate")
	eq(st.revision, rev, "rejected attack did not bump revision")
	r = H.act(st, 2, {"type": "play_card", "card_uid": H.hand_uid(st, 2, "wakizashi"), "target_id": 1})
	ok(r, "Wakizashi (difficulty 2) hits Benkei")
	eq(st.players[1].resilience, 4, "Benkei took 1 wound")


func test_chiyome() -> void:
	begin("characters: Chiyome is immune to Battle Cry / Jujutsu and is skipped in group queues")
	var st = _state(4)
	_hand_with(st, "bo")
	H.set_character(st, 3, Enums.CHAR_CHIYOME)
	H.make_active(st, 1)
	H.set_hand(st, 1, ["battle_cry"])
	eq(st.players[3].max_resilience, 4, "Chiyome has 4 Resilience")
	eq(GameRules.group_response_queue(st, 1), [2, 4], "Chiyome (3) skipped in the group queue")
	eq(GameRules.group_response_queue(st, 3), [4, 1, 2], "Chiyome as source: everyone else is asked")
	var r: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "battle_cry")})
	ok(r, "play Battle Cry with Chiyome at the table")
	eq(st.pending.get("ctx", {}).get("queue", []), [2, 4], "Battle Cry queue skips Chiyome")
	eq(GameEngine.get_pending_options(st, 3), [], "Chiyome has no options")
	var r2: Dictionary = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND})
	ok(r2, "player 2 takes the wound")
	r2 = H.act(st, 4, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND})
	ok(r2, "player 4 takes the wound")
	eq(st.players[3].resilience, 4, "Chiyome was not wounded by Battle Cry")
	eq(st.players[3].hand.size(), 1, "Chiyome did not spend a card")
	# Jujutsu also skips Chiyome even with a Weapon in hand
	H.set_hand(st, 1, ["jujutsu"])
	H.set_hand(st, 3, ["bo"])
	r = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "jujutsu")})
	ok(r, "play Jujutsu")
	eq(st.pending.get("ctx", {}).get("queue", []), [2, 4], "Jujutsu queue skips Chiyome")
	eq(GameEngine.get_pending_options(st, 3), [], "Chiyome has no Jujutsu options")
	check(st.players[3].hand.has(H.hand_uid(st, 3, "bo")), "Chiyome keeps her Weapon")
	# Chiyome can be wounded by a Weapon and by Geisha/other effects as usual
	var st2 = _state(4)
	_hand_with(st2, "bo")
	H.set_character(st2, 3, Enums.CHAR_CHIYOME)
	H.make_active(st2, 2)
	H.set_hand(st2, 2, ["kusarigama"])
	# 2 -> 3 is adjacent: difficulty 1, kusarigama (2) reaches
	r = H.act(st2, 2, {"type": "play_card", "card_uid": H.hand_uid(st2, 2, "kusarigama"), "target_id": 3})
	ok(r, "Weapon attack on Chiyome")
	eq(st2.players[3].resilience, 2, "Chiyome 4 -> 2 from Kusarigama")


func test_ginchiyo() -> void:
	begin("characters: Ginchiyo takes 1 less wound from Weapon attacks (minimum 1)")
	var st = _state(4)
	H.set_character(st, 2, Enums.CHAR_GINCHIYO)
	_hand_with(st, "bo")
	H.set_hand(st, 1, ["nodachi", "kusarigama", "bo"])
	H.make_active(st, 1)
	eq(GameRules.weapon_damage(st, 1, 2, st.cards[H.hand_uid(st, 1, "nodachi")]), 2, "Nodachi 3 - 1 = 2 vs Ginchiyo")
	eq(GameRules.weapon_damage(st, 1, 2, st.cards[H.hand_uid(st, 1, "kusarigama")]), 1, "Kusarigama 2 - 1 = 1 vs Ginchiyo")
	eq(GameRules.weapon_damage(st, 1, 2, st.cards[H.hand_uid(st, 1, "bo")]), 1, "Bō 1 - 1 = 0 -> minimum 1 vs Ginchiyo")
	eq(GameRules.weapon_damage(st, 1, 3, st.cards[H.hand_uid(st, 1, "nodachi")]), 3, "Nodachi vs other player = 3")

	# Engine: Nodachi deals 2 to Ginchiyo (4 -> 2)
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "nodachi"), "target_id": 2})
	ok(res, "Nodachi hits Ginchiyo")
	eq(st.players[2].resilience, 2, "Ginchiyo 4 -> 2")
	var ar: Dictionary = H.find_event(res["events"], Events.ATTACK_RESOLVED, {"attacker_id": 1, "target_id": 2})
	eq(int(ar.get("wounds", 0)), 2, "attack_resolved.wounds = 2")
	var wd: Dictionary = H.find_event(res["events"], Events.WOUNDS_DEALT, {"target_id": 2})
	eq(int(wd.get("wounds", 0)), 2, "wounds_dealt.wounds = 2")
	eq(int(wd.get("rp_lost", 0)), 2, "rp_lost = 2")

	# Bō (1) still deals the minimum 1
	var st2 = _state(4)
	H.set_character(st2, 2, Enums.CHAR_GINCHIYO)
	_hand_with(st2, "bo")
	H.make_active(st2, 1)
	res = H.act(st2, 1, {"type": "play_card", "card_uid": H.hand_uid(st2, 1, "bo"), "target_id": 2})
	ok(res, "Bō hits Ginchiyo")
	eq(st2.players[2].resilience, 3, "Ginchiyo 4 -> 3 (minimum 1 wound)")
	ar = H.find_event(res["events"], Events.ATTACK_RESOLVED, {"attacker_id": 1, "target_id": 2})
	eq(int(ar.get("wounds", 0)), 1, "attack_resolved.wounds = 1 (minimum)")

	# Modifier stack: Kusarigama 2 + Musashi 1 + Fast Draw 1 - Ginchiyo 1 = 3
	var st3 = _state(4)
	H.set_character(st3, 1, Enums.CHAR_MUSASHI)
	H.set_character(st3, 2, Enums.CHAR_GINCHIYO)
	_hand_with(st3, "bo")
	H.set_hand(st3, 1, ["kusarigama"])
	H.give_in_play(st3, 1, "fast_draw")
	H.make_active(st3, 1)
	res = H.act(st3, 1, {"type": "play_card", "card_uid": H.hand_uid(st3, 1, "kusarigama"), "target_id": 2})
	ok(res, "Musashi + Fast Draw + Kusarigama vs Ginchiyo")
	eq(st3.players[2].resilience, 1, "Ginchiyo 4 -> 1 (3 wounds)")

	# Non-Weapon damage is not reduced: Battle Cry deals 1 to Ginchiyo
	var st4 = _state(4)
	H.set_character(st4, 2, Enums.CHAR_GINCHIYO)
	_hand_with(st4, "bo")
	H.set_hand(st4, 1, ["battle_cry"])
	H.make_active(st4, 1)
	H.act(st4, 1, {"type": "play_card", "card_uid": H.hand_uid(st4, 1, "battle_cry")})
	eq(int(st4.pending.get("actor_id", -1)), 2, "Ginchiyo responds first")
	res = H.act(st4, 2, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND})
	ok(res, "Ginchiyo takes Battle Cry wound")
	eq(st4.players[2].resilience, 3, "Ginchiyo 4 -> 3 from Battle Cry (no reduction)")
	wd = H.find_event(res["events"], Events.WOUNDS_DEALT, {"target_id": 2})
	eq(int(wd.get("wounds", 0)), 1, "1 non-weapon wound")


func test_goemon() -> void:
	begin("characters: Goemon may play 1 additional Weapon per turn")
	var st = _state(4)
	_hand_with(st, "armor")
	H.set_character(st, 1, Enums.CHAR_GOEMON)
	# Extra Armor keeps a legal Play action in hand so the auto-pass rule does not
	# end Goemon's turn after the second Weapon is played.
	H.set_hand(st, 1, ["bo", "bo", "bo", "armor"])
	H.make_active(st, 1)
	eq(GameRules.weapons_limit(st, st.players[1]), 2, "Goemon base Weapon limit = 2")
	eq(GameRules.weapons_limit(st, st.players[2]), 1, "non-Goemon base Weapon limit = 1")
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	ok(res, "Goemon first Weapon")
	res = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	ok(res, "Goemon second Weapon")
	eq(st.players[1].weapons_played, 2, "weapons_played = 2")
	eq(st.players[2].resilience, 3, "target took 2 wounds")
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var third: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	fail(third, NP.ERR_WEAPON_LIMIT_REACHED, "Goemon third Weapon rejected")
	eq(H.fingerprint(st), fp, "rejected third Weapon did not mutate")
	eq(st.revision, rev, "rejected third Weapon did not bump revision")
	# Focus stacks with Goemon: 2 + 1 = 3
	H.give_in_play(st, 1, "focus")
	eq(GameRules.weapons_limit(st, st.players[1]), 3, "Goemon + 1 Focus = 3 Weapon plays")
	# Reset on a new turn
	H.set_hand(st, 1, ["bo"])
	H.set_hand(st, 2, ["armor"])
	res = H.act(st, 1, {"type": "end_turn"})
	ok(res, "turn ends")
	H.set_hand(st, 2, ["armor"])
	res = H.act(st, 2, {"type": "end_turn"})
	ok(res, "player 2 passes turn")
	# 3 -> 4 (give each passer a playable card so auto-pass does not skip them)
	H.set_hand(st, 3, ["armor"])
	res = H.act(st, 3, {"type": "end_turn"})
	ok(res, "player 3 passes turn")
	# 4 -> 1 (Goemon's new turn; set hands first if needed)
	H.set_hand(st, 1, ["bo"])
	if st.players[1].hand.size() > GameRules.HAND_LIMIT:
		pass
	H.set_hand(st, 4, ["armor"])
	res = H.act(st, 4, {"type": "end_turn"})
	ok(res, "player 4 passes turn to Goemon")
	if st.turn.active_player_id == 1 and st.turn.phase == Enums.PHASE_DISCARD:
		# too many cards in hand: discard the excess
		while st.players[1].hand.size() > GameRules.HAND_LIMIT:
			res = H.act(st, 1, {"type": "discard_card", "card_uid": int(st.players[1].hand[st.players[1].hand.size() - 1])})
			ok(res, "discard excess card")
		res = H.act(st, 1, {"type": "end_turn"})
		ok(res, "discard done")
		# pass 2 -> 3 -> 4 -> 1 again
		H.set_hand(st, 2, ["armor"])
		res = H.act(st, 2, {"type": "end_turn"})
		H.set_hand(st, 3, ["armor"])
		res = H.act(st, 3, {"type": "end_turn"})
		H.set_hand(st, 4, ["armor"])
		res = H.act(st, 4, {"type": "end_turn"})
		ok(res, "turn reached Goemon again")
	eq(st.turn.active_player_id, 1, "Goemon active again")
	eq(st.turn.phase, Enums.PHASE_PLAY, "Goemon in Play phase")
	eq(st.players[1].weapons_played, 0, "weapons_played reset at start of turn")
	eq(GameRules.weapons_limit(st, st.players[1]), 3, "limit still 3 (Goemon + Focus)")


func test_hanzo() -> void:
	begin("characters: Hanzō weapon-parry requires a Weapon and at least 2 cards in hand")
	var st = _state(4)
	_hand_with(st, "bo")
	H.set_character(st, 2, Enums.CHAR_HANZO)
	eq(st.players[2].max_resilience, 4, "Hanzō has 4 Resilience")
	H.set_hand(st, 2, ["bo"])
	check(not GameRules.can_weapon_parry(st, st.players[2]), "single Weapon card: cannot weapon-parry")
	H.set_hand(st, 2, ["bo", "parry"])
	check(GameRules.can_weapon_parry(st, st.players[2]), "Weapon + Parry: can weapon-parry")
	H.set_hand(st, 2, ["parry", "parry"])
	check(not GameRules.can_weapon_parry(st, st.players[2]), "no Weapon: cannot weapon-parry")
	H.set_hand(st, 2, ["parry", "armor"])
	check(not GameRules.can_weapon_parry(st, st.players[2]), "Armor is not a Weapon: cannot weapon-parry")
	H.set_character(st, 3, Enums.CHAR_NOBUNAGA)
	H.set_hand(st, 3, ["bo", "parry"])
	check(not GameRules.can_weapon_parry(st, st.players[3]), "non-Hanzō cannot weapon-parry even with Weapon + Parry")


func test_hideyoshi() -> void:
	begin("characters: Hideyoshi draws 1 additional card in the Draw phase")
	var st = _state(4)
	_hand_with(st, "bo")
	H.set_character(st, 2, Enums.CHAR_HIDEYOSHI)
	eq(st.players[2].max_resilience, 4, "Hideyoshi has 4 Resilience")
	eq(GameRules.draw_count(st, st.players[2]), 3, "Hideyoshi draw_count = 3")
	eq(GameRules.draw_count(st, st.players[1]), 2, "normal draw_count = 2")
	var deck_before: int = st.deck.size()
	var r: Dictionary = H.prepare_turn_start(st, 2)
	ok(r, "Hideyoshi's turn starts")
	eq(st.players[2].hand.size(), 4, "1 kept card + 3 drawn")
	eq(st.deck.size(), deck_before - 3, "deck decreased by 3")
	check(not H.find_event(r["events"], Events.CARD_DRAWN, {"player_id": 2, "count": 3}).is_empty(), "card_drawn count 3")
	# 3-player Shogun Hideyoshi draws 4
	var st2 = _state(3)
	_hand_with(st2, "bo")
	H.set_character(st2, 1, Enums.CHAR_HIDEYOSHI)
	eq(GameRules.draw_count(st2, st2.players[1]), 4, "3p Shogun Hideyoshi draw_count = 4")
	deck_before = st2.deck.size()
	H.set_hand(st2, 3, ["bo"])
	H.make_active(st2, 3)
	r = H.act(st2, 3, {"type": "end_turn"})
	ok(r, "turn passes to Hideyoshi the Shogun")
	eq(st2.players[1].hand.size(), 5, "1 kept card + 4 drawn")
	eq(st2.deck.size(), deck_before - 4, "deck decreased by 4")
	check(not H.find_event(r["events"], Events.CARD_DRAWN, {"player_id": 1, "count": 4}).is_empty(), "card_drawn count 4")


func test_ieyasu() -> void:
	begin("characters: Ieyasu may take the top discard card as the first draw")
	# Empty discard: no pending, normal draw of 2
	var st = _state(4)
	_hand_with(st, "bo")
	H.set_character(st, 2, Enums.CHAR_IEYASU)
	H.make_active(st, 1)
	var r: Dictionary = H.act(st, 1, {"type": "end_turn"})
	ok(r, "turn passes to Ieyasu with an empty discard")
	eq(st.pending, {}, "no choice when the discard pile is empty")
	eq(st.turn.phase, Enums.PHASE_PLAY, "normal draw -> Play")
	eq(st.players[2].hand.size(), 3, "drew 2")

	# Non-empty discard: choice pending; invalid answers rejected without mutation
	st = _state(4)
	H.set_character(st, 2, Enums.CHAR_IEYASU)
	var top_uid: int = H.discard_card(st, "parry")
	_hand_with(st, "bo")
	H.make_active(st, 1)
	r = H.act(st, 1, {"type": "end_turn"})
	ok(r, "turn passes to Ieyasu with a non-empty discard")
	eq(st.pending.get("type", ""), Enums.PENDING_IEYASU_DRAW, "pending ieyasu_draw")
	eq(st.turn.phase, Enums.PHASE_DRAW, "paused in Draw phase")
	eq(GameEngine.get_pending_options(st, 2), [Enums.DECISION_TAKE_DISCARD, Enums.DECISION_DRAW_DECK], "Ieyasu options")
	eq(GameEngine.get_pending_options(st, 1), [], "previous player has no options")
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	fail(H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_DECLINE}), NP.ERR_INVALID_DECISION, "decline is not an Ieyasu option")
	fail(H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_PARRY}), NP.ERR_INVALID_DECISION, "parry is not an Ieyasu option")
	fail(H.act(st, 1, {"type": "respond", "decision": Enums.DECISION_DRAW_DECK}), NP.ERR_NOT_PENDING_ACTOR, "other player cannot answer")
	fail(H.act(st, 2, {"type": "end_turn"}), NP.ERR_PENDING_RESPONSE, "end_turn blocked while the choice is pending")
	eq(H.fingerprint(st), fp, "rejected Ieyasu responses did not mutate")
	eq(st.revision, rev, "rejected Ieyasu responses did not bump revision")
	var deck_before: int = st.deck.size()
	var res: Dictionary = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_TAKE_DISCARD})
	ok(res, "take the top discard card")
	eq(st.players[2].hand.size(), 3, "1 kept + 1 from discard + 1 from deck")
	check(st.players[2].hand.has(top_uid), "top discard card is in Ieyasu's hand")
	eq(st.deck.size(), deck_before - 1, "only the remaining 1 draw came from the deck")
	eq(st.discard.size(), 0, "discard card was taken (only 1 was there)")
	eq(H.event_types(res["events"]), [Events.CARD_TAKEN_FROM_DISCARD, Events.CARD_DRAWN, Events.PHASE_CHANGED], "events")
	eq(int(res["events"][0].get("player_id", -1)), 2, "card_taken_from_discard.player_id")
	eq(str(res["events"][0].get("card", {}).get("def", "")), "parry", "card_taken_from_discard.card")
	eq(int(res["events"][1].get("count", 0)), 1, "1 card drawn from the deck")
	eq(st.pending, {}, "pending cleared")
	eq(st.turn.phase, Enums.PHASE_PLAY, "Play phase after the choice")

	# 3-player Shogun Ieyasu: draws = 3, take_discard = 1 from discard + 2 from deck
	var st2 = _state(3)
	H.set_character(st2, 1, Enums.CHAR_IEYASU)
	var top2: int = H.discard_card(st2, "parry")
	_hand_with(st2, "bo")
	H.set_hand(st2, 3, ["bo"])
	H.make_active(st2, 3)
	r = H.act(st2, 3, {"type": "end_turn"})
	ok(r, "3p Shogun Ieyasu turn starts")
	eq(st2.pending.get("type", ""), Enums.PENDING_IEYASU_DRAW, "pending ieyasu_draw")
	eq(int(st2.pending.get("ctx", {}).get("draws", 0)), 3, "3p Shogun draws 3")
	deck_before = st2.deck.size()
	res = H.act(st2, 1, {"type": "respond", "decision": Enums.DECISION_TAKE_DISCARD})
	ok(res, "3p Shogun takes the discard card")
	check(st2.players[1].hand.has(top2), "top discard in Shogun's hand")
	eq(st2.players[1].hand.size(), 4, "1 kept + 1 discard + 2 deck")
	eq(st2.deck.size(), deck_before - 2, "2 cards drawn from the deck")

	# draw_deck option: all cards from the deck, discard untouched
	var st3 = _state(4)
	H.set_character(st3, 2, Enums.CHAR_IEYASU)
	top_uid = H.discard_card(st3, "parry")
	_hand_with(st3, "bo")
	H.make_active(st3, 1)
	H.act(st3, 1, {"type": "end_turn"})
	deck_before = st3.deck.size()
	res = H.act(st3, 2, {"type": "respond", "decision": Enums.DECISION_DRAW_DECK})
	ok(res, "draw from the deck instead")
	eq(st3.players[2].hand.size(), 3, "1 kept + 2 drawn from deck")
	check(not st3.players[2].hand.has(top_uid), "discard card not taken")
	eq(st3.discard, [top_uid], "discard untouched")
	eq(st3.deck.size(), deck_before - 2, "2 cards drawn from deck")
	check(H.find_event(res["events"], Events.CARD_TAKEN_FROM_DISCARD).is_empty(), "no card_taken_from_discard event")


func test_kojiro() -> void:
	begin("characters: Kojirō ignores the Weapon difficulty limit")
	var st = _state(4)
	_hand_with(st, "bo")
	H.set_character(st, 1, Enums.CHAR_KOJIRO)
	H.give_in_play(st, 3, "armor")
	H.give_in_play(st, 3, "armor")
	# Armor stays playable after the first attack, so Kojirō remains the active player.
	H.set_hand(st, 1, ["bo", "bo", "armor"])
	H.set_hand(st, 3, ["bo"])
	H.make_active(st, 1)
	eq(GameRules.attack_difficulty(st, 1, 3), 4, "sanitized: opposite + 2 Armor = difficulty 4")
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 3})
	ok(res, "Kojirō hits with Bō (difficulty 1) a target at difficulty 4")
	eq(st.players[3].resilience, 4, "target 5 -> 4")
	eq(st.players[1].weapons_played, 1, "weapon use counted")
	# Weapon limit still applies to Kojirō
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var second: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	fail(second, NP.ERR_WEAPON_LIMIT_REACHED, "Kojirō still limited to 1 Weapon per turn")
	eq(H.fingerprint(st), fp, "rejected second attack did not mutate")
	eq(st.revision, rev, "rejected second attack did not bump revision")
	# Harmless target still cannot be attacked
	var st2 = _state(4)
	_hand_with(st2, "bo")
	H.set_character(st2, 1, Enums.CHAR_KOJIRO)
	H.set_hand(st2, 1, ["bo"])
	st2.players[3].resilience = 0
	H.make_active(st2, 1)
	fail(H.act(st2, 1, {"type": "play_card", "card_uid": H.hand_uid(st2, 1, "bo"), "target_id": 3}), NP.ERR_TARGET_HARMLESS, "Kojirō cannot attack a harmless player")
	fail(H.act(st2, 1, {"type": "play_card", "card_uid": H.hand_uid(st2, 1, "bo"), "target_id": 1}), NP.ERR_INVALID_TARGET, "Kojirō cannot attack himself")
	# Non-Kojirō with the same Bō cannot reach difficulty 2/4
	var st3 = _state(4)
	_hand_with(st3, "bo")
	H.give_in_play(st3, 3, "armor")
	H.give_in_play(st3, 3, "armor")
	H.make_active(st3, 1)
	fail(H.act(st3, 1, {"type": "play_card", "card_uid": H.hand_uid(st3, 1, "bo"), "target_id": 3}), NP.ERR_TARGET_TOO_FAR, "regular character cannot reach difficulty 4 with Bō")
	# Difficulty 2 with Bō: non-Kojirō fails, Kojirō with a 2-weapon succeeds
	var st4 = _state(4)
	_hand_with(st4, "bo")
	H.make_active(st4, 1)
	fail(H.act(st4, 1, {"type": "play_card", "card_uid": H.hand_uid(st4, 1, "bo"), "target_id": 3}), NP.ERR_TARGET_TOO_FAR, "Bō (1) cannot hit opposite seat (difficulty 2)")
	H.set_character(st4, 1, Enums.CHAR_KOJIRO)
	res = H.act(st4, 1, {"type": "play_card", "card_uid": H.hand_uid(st4, 1, "bo"), "target_id": 3})
	ok(res, "Kojirō hits opposite seat with Bō")


func test_musashi() -> void:
	begin("characters: Musashi deals +1 wound with Weapon attacks only")
	# Bō 1 + 1 = 2
	var st = _state(4)
	_hand_with(st, "bo")
	H.set_character(st, 1, Enums.CHAR_MUSASHI)
	H.make_active(st, 1)
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	ok(res, "Musashi attacks with Bō")
	eq(st.players[2].resilience, 3, "target 5 -> 3 (2 wounds)")
	var ar: Dictionary = H.find_event(res["events"], Events.ATTACK_RESOLVED, {"attacker_id": 1, "target_id": 2})
	eq(int(ar.get("wounds", 0)), 2, "attack_resolved.wounds = 2 (1 + 1 Musashi)")

	# Nodachi 3 + 1 = 4
	var st2 = _state(4)
	_hand_with(st2, "bo")
	H.set_character(st2, 1, Enums.CHAR_MUSASHI)
	H.set_hand(st2, 1, ["nodachi"])
	H.make_active(st2, 1)
	res = H.act(st2, 1, {"type": "play_card", "card_uid": H.hand_uid(st2, 1, "nodachi"), "target_id": 2})
	ok(res, "Musashi attacks with Nodachi")
	eq(st2.players[2].resilience, 1, "target 5 -> 1 (4 wounds)")
	ar = H.find_event(res["events"], Events.ATTACK_RESOLVED, {"attacker_id": 1, "target_id": 2})
	eq(int(ar.get("wounds", 0)), 4, "attack_resolved.wounds = 4 (3 + 1 Musashi)")

	# Fast Draw stacks with Musashi: Bō 1 + 1 + 1 = 3; Ginchiyo on target reduces: 3 - 1 = 2
	var st3 = _state(4)
	_hand_with(st3, "bo")
	H.set_character(st3, 1, Enums.CHAR_MUSASHI)
	H.set_character(st3, 2, Enums.CHAR_GINCHIYO)
	H.give_in_play(st3, 1, "fast_draw")
	H.make_active(st3, 1)
	res = H.act(st3, 1, {"type": "play_card", "card_uid": H.hand_uid(st3, 1, "bo"), "target_id": 2})
	ok(res, "Musashi + Fast Draw vs Ginchiyo")
	eq(st3.players[2].resilience, 2, "Ginchiyo 4 -> 2 (1 + 1 + 1 - 1 = 2)")

	# Non-Weapon wounds are not boosted: Battle Cry deals 1
	var st4 = _state(4)
	_hand_with(st4, "bo")
	H.set_character(st4, 1, Enums.CHAR_MUSASHI)
	H.set_hand(st4, 1, ["battle_cry"])
	H.make_active(st4, 1)
	H.act(st4, 1, {"type": "play_card", "card_uid": H.hand_uid(st4, 1, "battle_cry")})
	res = H.act(st4, 2, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND})
	ok(res, "target takes Battle Cry wound")
	eq(st4.players[2].resilience, 4, "target 5 -> 4 (Battle Cry 1 wound, no Musashi bonus)")


func test_nobunaga() -> void:
	begin("characters: Nobunaga may discard 1 Resilience (not the last) in Play to draw 1 card")
	var st = _state(4)
	_hand_with(st, "bo")
	H.make_active(st, 1)
	H.set_hand(st, 1, ["bo"])
	var p1 = st.players[1]
	eq(p1.character, Enums.CHAR_NOBUNAGA, "player 1 is Nobunaga")
	var deck_before: int = st.deck.size()
	var honor_before: int = p1.honor
	var r: Dictionary = H.act(st, 1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW})
	ok(r, "use nobunaga_draw")
	eq(st.players[1].resilience, 4, "Resilience 5 -> 4")
	eq(st.players[1].hand.size(), 2, "drew 1 card (Bō + drawn)")
	eq(st.deck.size(), deck_before - 1, "deck -1")
	eq(H.event_types(r["events"]), [Events.RESILIENCE_DISCARDED, Events.CARD_DRAWN], "events: resilience_discarded, card_drawn")
	eq(int(r["events"][0].get("player_id", -1)), 1, "resilience_discarded.player_id")
	eq(int(r["events"][0].get("amount", 0)), 1, "resilience_discarded.amount = 1")
	eq(int(r["events"][0].get("resilience_left", -1)), 4, "resilience_discarded.resilience_left = 4")
	eq(int(r["events"][1].get("count", 0)), 1, "card_drawn.count = 1")
	eq(st.players[1].honor, honor_before, "Honor unchanged")
	check(H.find_event(r["events"], Events.WOUNDS_DEALT).is_empty(), "not a wound: no wounds_dealt")
	check(H.find_event(r["events"], Events.PLAYER_DEFEATED).is_empty(), "not a defeat")

	# Repeat until Resilience 1
	r = H.act(st, 1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW})
	ok(r, "second use")
	r = H.act(st, 1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW})
	ok(r, "third use")
	r = H.act(st, 1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW})
	ok(r, "fourth use")
	eq(st.players[1].resilience, 1, "Resilience 2 -> 1")
	eq(st.players[1].hand.size(), 5, "drew 4 cards total")
	eq(st.players[1].honor, honor_before, "still no Honor change")
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var bad: Dictionary = H.act(st, 1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW})
	fail(bad, NP.ERR_ABILITY_UNAVAILABLE, "cannot discard the last Resilience point")
	eq(st.players[1].resilience, 1, "Resilience stays 1")
	eq(H.fingerprint(st), fp, "rejected ability did not mutate")
	eq(st.revision, rev, "rejected ability did not bump revision")

	# Wrong character
	var st2 = _state(4)
	_hand_with(st2, "bo")
	H.set_character(st2, 1, Enums.CHAR_MUSASHI)
	H.make_active(st2, 1)
	fail(H.act(st2, 1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW}), NP.ERR_ABILITY_UNAVAILABLE, "non-Nobunaga cannot use nobunaga_draw")
	fail(H.act(st2, 1, {"type": "use_ability", "ability": "teleport"}), NP.ERR_ABILITY_UNAVAILABLE, "unknown ability name")
	fail(H.act(st2, 1, {"type": "use_ability", "ability": 5}), NP.ERR_INVALID_PAYLOAD, "non-string ability rejected by parser")
	fail(H.act(st2, 1, {"type": "use_ability"}), NP.ERR_INVALID_PAYLOAD, "missing ability rejected by parser")
	eq(st2.players[1].resilience, 5, "failed ability attempts did not change Resilience")

	# Not the active player / not the Play phase / pending response
	var st3 = _state(4)
	_hand_with(st3, "bo")
	H.make_active(st3, 2)
	fail(H.act(st3, 1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW}), NP.ERR_NOT_YOUR_TURN, "Nobunaga cannot use the ability on another player's turn")
	H.make_active(st3, 1)
	st3.turn.phase = Enums.PHASE_DISCARD
	fail(H.act(st3, 1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW}), NP.ERR_ABILITY_UNAVAILABLE, "ability is only available in the Play phase")
	H.make_active(st3, 1)
	H.set_hand(st3, 1, ["battle_cry"])
	H.act(st3, 1, {"type": "play_card", "card_uid": H.hand_uid(st3, 1, "battle_cry")})
	check(not st3.pending.is_empty(), "Battle Cry pending")
	fp = H.fingerprint(st3)
	fail(H.act(st3, 1, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW}), NP.ERR_PENDING_RESPONSE, "ability is blocked by a pending response")
	eq(H.fingerprint(st3), fp, "blocked ability did not mutate")


func test_tomoe() -> void:
	begin("characters: Tomoe draws 1 card after a successful Weapon attack")
	# Immediate hit (no parry option for the target) -> draw 1
	var st = _state(4)
	_hand_with(st, "bo")
	H.set_character(st, 1, Enums.CHAR_TOMOE)
	# Armor keeps a legal action in hand so Tomoe's turn does not auto-pass.
	H.set_hand(st, 1, ["bo", "bo", "armor"])
	H.make_active(st, 1)
	var deck_before: int = st.deck.size()
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	ok(res, "Tomoe attacks with Bō")
	eq(st.players[2].resilience, 4, "target 5 -> 4")
	eq(deck_before - st.deck.size(), 1, "Tomoe drew exactly 1 card")
	eq(st.players[1].hand.size(), 3, "played 1, drew 1 (started with 3)")
	eq(H.event_types(res["events"]), [Events.CARD_PLAYED, Events.ATTACK_RESOLVED, Events.WOUNDS_DEALT, Events.CARD_DRAWN], "events")
	var cd: Dictionary = res["events"][3]
	eq(int(cd.get("player_id", -1)), 1, "card_drawn.player_id = Tomoe")
	eq(int(cd.get("count", 0)), 1, "card_drawn.count = 1")

	# Multiple wounds still draw only 1
	var st2 = _state(4)
	_hand_with(st2, "bo")
	H.set_character(st2, 1, Enums.CHAR_TOMOE)
	H.set_hand(st2, 1, ["nodachi", "armor"])
	H.make_active(st2, 1)
	deck_before = st2.deck.size()
	res = H.act(st2, 1, {"type": "play_card", "card_uid": H.hand_uid(st2, 1, "nodachi"), "target_id": 2})
	ok(res, "Tomoe hits with Nodachi (3 wounds)")
	eq(st2.players[2].resilience, 2, "target 5 -> 2")
	eq(deck_before - st2.deck.size(), 1, "still only 1 card drawn")
	eq(H.count_events(res["events"], Events.CARD_DRAWN), 1, "one card_drawn event")
	eq(int(H.find_event(res["events"], Events.CARD_DRAWN).get("count", 0)), 1, "count = 1")

	# Parried attack: no draw
	var st3 = _state(4)
	_hand_with(st3, "bo")
	H.set_character(st3, 1, Enums.CHAR_TOMOE)
	H.set_hand(st3, 1, ["bo", "bo", "armor"])
	H.set_hand(st3, 2, ["parry", "bo"])
	H.make_active(st3, 1)
	deck_before = st3.deck.size()
	res = H.act(st3, 1, {"type": "play_card", "card_uid": H.hand_uid(st3, 1, "bo"), "target_id": 2})
	ok(res, "Tomoe attacks; target has Parry")
	eq(st3.pending.get("type", ""), Enums.PENDING_PARRY, "pending parry")
	var resp: Dictionary = H.act(st3, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": H.hand_uid(st3, 2, "parry")})
	ok(resp, "target parries")
	eq(H.event_types(resp["events"]), [Events.PARRY_PLAYED, Events.CARD_DISCARDED, Events.ATTACK_RESOLVED], "parried events")
	eq(bool(resp["events"][2].get("parried", false)), true, "attack_resolved.parried = true")
	eq(st3.deck.size(), deck_before, "Tomoe did not draw after a parried attack")
	eq(st3.players[1].hand.size(), 2, "Tomoe has 2 cards left (played 1 of 3)")
	check(H.find_event(resp["events"], Events.CARD_DRAWN).is_empty(), "no card_drawn event")

	# Attack defeats the target but the game continues -> draw 1
	var st4 = _state(4)
	_hand_with(st4, "bo")
	H.set_character(st4, 1, Enums.CHAR_TOMOE)
	H.set_hand(st4, 1, ["bo", "bo", "armor"])
	H.make_active(st4, 1)
	st4.players[2].resilience = 1
	deck_before = st4.deck.size()
	res = H.act(st4, 1, {"type": "play_card", "card_uid": H.hand_uid(st4, 1, "bo"), "target_id": 2})
	ok(res, "Tomoe defeats the target")
	eq(st4.status, Enums.STATUS_IN_PROGRESS, "game continues (4p, 3 survivors)")
	eq(st4.players[2].resilience, 0, "target defeated")
	check(not H.find_event(res["events"], Events.PLAYER_DEFEATED, {"player_id": 2}).is_empty(), "player_defeated")
	eq(H.count_events(res["events"], Events.CARD_DRAWN), 1, "Tomoe drew after the defeat (game continues)")
	eq(deck_before - st4.deck.size(), 1, "deck -1")
	eq(st4.players[1].hand.size(), 3, "played 1, drew 1")
	eq(H.event_types(res["events"]), [
		Events.CARD_PLAYED, Events.ATTACK_RESOLVED, Events.WOUNDS_DEALT,
		Events.PLAYER_DEFEATED, Events.HONOR_TRANSFERRED, Events.CARD_DRAWN,
	], "draw happens after the defeat resolution")

	# Victory of Honor on the defeat -> no draw
	var st5 = _state(4)
	_hand_with(st5, "bo")
	H.set_character(st5, 1, Enums.CHAR_TOMOE)
	H.set_hand(st5, 1, ["bo"])
	H.make_active(st5, 1)
	st5.players[2].resilience = 1
	st5.players[2].honor = 1
	deck_before = st5.deck.size()
	res = H.act(st5, 1, {"type": "play_card", "card_uid": H.hand_uid(st5, 1, "bo"), "target_id": 2})
	ok(res, "Tomoe defeats a player whose last Honor is lost")
	eq(st5.status, Enums.STATUS_FINISHED, "game finished")
	eq(str(st5.result.get("reason", "")), Enums.REASON_VICTORY_OF_HONOR, "Victory of Honor")
	eq(st5.deck.size(), deck_before, "Tomoe did not draw after the game ended")
	eq(st5.players[1].hand.size(), 0, "Tomoe has no cards (played her only card)")
	check(H.find_event(res["events"], Events.CARD_DRAWN).is_empty(), "no card_drawn event")
	eq(str(res["events"][res["events"].size() - 1].get("type", "")), Events.GAME_FINISHED, "game_finished is the last event")

	# Victory of the Swordmaster (only survivor, different teams) -> no draw
	var st6 = _state(4)
	H.set_roles(st6, [Enums.ROLE_NINJA, Enums.ROLE_SHOGUN, [Enums.ROLE_NINJA, 3], Enums.ROLE_SAMURAI])
	_hand_with(st6, "bo")
	H.set_character(st6, 1, Enums.CHAR_TOMOE)
	H.set_hand(st6, 1, ["bo"])
	H.make_active(st6, 1)
	st6.players[2].resilience = 1
	st6.players[3].resilience = 0
	st6.players[4].resilience = 0
	res = H.act(st6, 1, {"type": "play_card", "card_uid": H.hand_uid(st6, 1, "bo"), "target_id": 2})
	ok(res, "Tomoe defeats the last other survivor")
	eq(st6.status, Enums.STATUS_FINISHED, "game finished by Swordmaster")
	eq(str(st6.result.get("reason", "")), Enums.REASON_VICTORY_OF_SWORDMASTER, "reason victory_of_swordmaster")
	eq(st6.result.get("swordmaster_player_id", 0), 1, "Tomoe is the Swordmaster")
	check(H.find_event(res["events"], Events.CARD_DRAWN).is_empty(), "no draw after Swordmaster")
	eq(st6.players[1].hand.size(), 0, "hand size unchanged (played 1, drew 0)")


func test_ushiwaka() -> void:
	begin("characters: Ushiwaka draws 1 card per Resilience actually lost to a Weapon attack")
	# Nodachi 3 wounds on Resilience 4 -> loses 3, draws 3
	var st = _state(4)
	_hand_with(st, "bo")
	H.set_character(st, 2, Enums.CHAR_USHIWAKA)
	H.set_hand(st, 2, ["bo", "bo"])
	H.set_hand(st, 1, ["nodachi"])
	H.make_active(st, 1)
	eq(st.players[2].max_resilience, 4, "Ushiwaka has 4 Resilience")
	var deck_before: int = st.deck.size()
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "nodachi"), "target_id": 2})
	ok(res, "Nodachi hits Ushiwaka")
	eq(st.players[2].resilience, 1, "Ushiwaka 4 -> 1 (lost 3)")
	eq(deck_before - st.deck.size(), 3, "Ushiwaka drew 3 cards")
	eq(st.players[2].hand.size(), 5, "2 kept + 3 drawn")
	eq(H.event_types(res["events"]), [Events.CARD_PLAYED, Events.ATTACK_RESOLVED, Events.WOUNDS_DEALT, Events.CARD_DRAWN], "events")
	var wd: Dictionary = res["events"][2]
	eq(int(wd.get("wounds", 0)), 3, "wounds_dealt.wounds = 3")
	eq(int(wd.get("rp_lost", 0)), 3, "wounds_dealt.rp_lost = 3")
	var cd: Dictionary = res["events"][3]
	eq(int(cd.get("player_id", -1)), 2, "card_drawn.player_id = Ushiwaka")
	eq(int(cd.get("count", 0)), 3, "card_drawn.count = 3")

	# Overkill: Nodachi 3 on Resilience 2 -> loses 2 (defeated, game continues), draws 2
	var st2 = _state(4)
	_hand_with(st2, "bo")
	H.set_character(st2, 2, Enums.CHAR_USHIWAKA)
	H.set_hand(st2, 2, ["bo", "bo"])
	H.set_hand(st2, 1, ["nodachi"])
	H.make_active(st2, 1)
	st2.players[2].resilience = 2
	deck_before = st2.deck.size()
	res = H.act(st2, 1, {"type": "play_card", "card_uid": H.hand_uid(st2, 1, "nodachi"), "target_id": 2})
	ok(res, "overkill on Ushiwaka")
	eq(st2.players[2].resilience, 0, "Ushiwaka defeated")
	eq(st2.players[2].honor, 2, "defeated Ushiwaka loses 1 Honor")
	eq(st2.players[1].honor, 6, "attacker gains 1 Honor")
	eq(st2.status, Enums.STATUS_IN_PROGRESS, "game continues (4 players, 3 survivors)")
	eq(deck_before - st2.deck.size(), 2, "Ushiwaka drew only 2 cards (actually lost Resilience)")
	eq(st2.players[2].hand.size(), 4, "2 kept + 2 drawn")
	eq(H.event_types(res["events"]), [
		Events.CARD_PLAYED, Events.ATTACK_RESOLVED, Events.WOUNDS_DEALT,
		Events.PLAYER_DEFEATED, Events.HONOR_TRANSFERRED, Events.CARD_DRAWN,
	], "overkill events")
	wd = res["events"][2]
	eq(int(wd.get("wounds", 0)), 3, "wounds_dealt.wounds = 3 (final damage before cap)")
	eq(int(wd.get("rp_lost", 0)), 2, "wounds_dealt.rp_lost = 2 (actual Resilience lost)")
	eq(int(wd.get("rp_left", -1)), 0, "rp_left = 0")
	var ar: Dictionary = res["events"][1]
	eq(int(ar.get("wounds", 0)), 3, "attack_resolved.wounds = 3")
	eq(int(ar.get("rp_lost", 0)), 2, "attack_resolved.rp_lost = 2")
	eq(bool(ar.get("defeated", false)), true, "attack_resolved.defeated = true")
	eq(int(res["events"][5].get("count", 0)), 2, "card_drawn.count = 2")

	# Parried attack: no wound, no draw
	var st3 = _state(4)
	_hand_with(st3, "bo")
	H.set_character(st3, 2, Enums.CHAR_USHIWAKA)
	H.set_hand(st3, 1, ["bo", "bo"])
	H.set_hand(st3, 2, ["parry", "bo"])
	H.make_active(st3, 1)
	deck_before = st3.deck.size()
	res = H.act(st3, 1, {"type": "play_card", "card_uid": H.hand_uid(st3, 1, "bo"), "target_id": 2})
	ok(res, "attack on Ushiwaka who has Parry")
	eq(st3.pending.get("type", ""), Enums.PENDING_PARRY, "pending parry")
	var resp: Dictionary = H.act(st3, 2, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": H.hand_uid(st3, 2, "parry")})
	ok(resp, "Ushiwaka parries")
	eq(st3.players[2].resilience, 4, "no wound")
	eq(st3.deck.size(), deck_before, "Ushiwaka did not draw on a parried attack")
	check(H.find_event(resp["events"], Events.CARD_DRAWN).is_empty(), "no card_drawn event")
	eq(st3.players[2].hand.size(), 1, "Parry spent; Bō kept")

	# Non-Weapon wounds: no draw (Battle Cry and Jujutsu)
	var st4 = _state(4)
	_hand_with(st4, "bo")
	H.set_character(st4, 2, Enums.CHAR_USHIWAKA)
	H.set_hand(st4, 1, ["battle_cry", "jujutsu"])
	H.set_hand(st4, 2, ["bo"])
	H.make_active(st4, 1)
	H.act(st4, 1, {"type": "play_card", "card_uid": H.hand_uid(st4, 1, "battle_cry")})
	eq(int(st4.pending.get("actor_id", -1)), 2, "Ushiwaka answers Battle Cry first")
	deck_before = st4.deck.size()
	resp = H.act(st4, 2, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND})
	ok(resp, "Ushiwaka takes Battle Cry wound")
	eq(st4.players[2].resilience, 3, "Ushiwaka 4 -> 3")
	eq(st4.deck.size(), deck_before, "no draw from Battle Cry wound")
	eq(st4.players[2].hand.size(), 1, "hand unchanged")
	eq(H.event_types(resp["events"]), [Events.WOUNDS_DEALT], "only wounds_dealt")
	ok(H.act(st4, 3, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND}), "p3 takes Battle Cry wound")
	ok(H.act(st4, 4, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND}), "p4 takes Battle Cry wound")
	eq(st4.pending, {}, "Battle Cry fully resolved")
	H.act(st4, 1, {"type": "play_card", "card_uid": H.hand_uid(st4, 1, "jujutsu")})
	eq(int(st4.pending.get("actor_id", -1)), 2, "Ushiwaka answers Jujutsu first (has a Weapon)")
	eq(int(st4.pending.get("ctx", {}).get("queue", [])[0]), 2, "Jujutsu queue starts with Ushiwaka")
	resp = H.act(st4, 2, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND})
	ok(resp, "Ushiwaka takes Jujutsu wound")
	eq(st4.players[2].resilience, 2, "Ushiwaka 3 -> 2")
	eq(st4.deck.size(), deck_before, "no draw from Jujutsu wound")
	eq(H.event_types(resp["events"]), [Events.WOUNDS_DEALT], "only wounds_dealt for Jujutsu")
	ok(H.act(st4, 3, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND}), "p3 takes Jujutsu wound")
	ok(H.act(st4, 4, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND}), "p4 takes Jujutsu wound")
	eq(st4.pending, {}, "Jujutsu fully resolved")

	# Losing the last Honor on a Weapon defeat ends the game -> no draw
	var st5 = _state(4)
	_hand_with(st5, "bo")
	H.set_character(st5, 2, Enums.CHAR_USHIWAKA)
	H.set_hand(st5, 1, ["bo"])
	H.make_active(st5, 1)
	st5.players[2].resilience = 1
	st5.players[2].honor = 1
	deck_before = st5.deck.size()
	res = H.act(st5, 1, {"type": "play_card", "card_uid": H.hand_uid(st5, 1, "bo"), "target_id": 2})
	ok(res, "Ushiwaka is defeated and loses the last Honor")
	eq(st5.status, Enums.STATUS_FINISHED, "game finished")
	eq(str(st5.result.get("reason", "")), Enums.REASON_VICTORY_OF_HONOR, "Victory of Honor")
	eq(st5.deck.size(), deck_before, "Ushiwaka did not draw after the game ended")
	eq(st5.players[2].hand.size(), 1, "hand unchanged")
	check(H.find_event(res["events"], Events.CARD_DRAWN).is_empty(), "no card_drawn event")


func test_tomoe_and_ushiwaka_order() -> void:
	begin("characters: Ushiwaka draws before Tomoe; if Ushiwaka's draw ends the game Tomoe does not draw")
	# Tomoe (attacker) hits Ushiwaka (target) with Kusarigama (2 wounds)
	var st = _state(4)
	_hand_with(st, "bo")
	H.set_character(st, 1, Enums.CHAR_TOMOE)
	H.set_character(st, 2, Enums.CHAR_USHIWAKA)
	H.set_hand(st, 1, ["kusarigama", "armor"])
	H.set_hand(st, 2, ["bo", "bo"])
	H.make_active(st, 1)
	var deck_before: int = st.deck.size()
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "kusarigama"), "target_id": 2})
	ok(res, "Tomoe hits Ushiwaka with Kusarigama")
	eq(st.players[2].resilience, 2, "Ushiwaka 4 -> 2")
	eq(deck_before - st.deck.size(), 3, "Ushiwaka drew 2 and Tomoe drew 1")
	eq(st.players[2].hand.size(), 4, "Ushiwaka 2 kept + 2 drawn")
	eq(st.players[1].hand.size(), 2, "Tomoe played 1 of 2 and drew 1")
	eq(H.event_types(res["events"]), [
		Events.CARD_PLAYED, Events.ATTACK_RESOLVED, Events.WOUNDS_DEALT, Events.CARD_DRAWN, Events.CARD_DRAWN,
	], "events")
	var i_ushiwaka: int = _index_of(res["events"], Events.CARD_DRAWN, {"player_id": 2})
	var i_tomoe: int = _index_of(res["events"], Events.CARD_DRAWN, {"player_id": 1})
	check(i_ushiwaka >= 0, "Ushiwaka card_drawn present")
	check(i_tomoe >= 0, "Tomoe card_drawn present")
	check(i_ushiwaka < i_tomoe, "Ushiwaka draws first, then Tomoe")
	eq(int(res["events"][i_ushiwaka].get("count", 0)), 2, "Ushiwaka drew 2 (rp_lost = 2)")
	eq(int(res["events"][i_tomoe].get("count", 0)), 1, "Tomoe drew 1")

	# Ushiwaka's draw triggers a reshuffle that ends the game (a third player's Honor hits 0):
	# Tomoe must not draw afterwards and Ushiwaka's draw is interrupted.
	var st2 = _state(4)
	_hand_with(st2, "bo")
	H.set_character(st2, 1, Enums.CHAR_TOMOE)
	H.set_character(st2, 2, Enums.CHAR_USHIWAKA)
	H.set_hand(st2, 1, ["bo"])
	H.set_hand(st2, 2, ["bo"])
	H.set_hand(st2, 3, ["bo"])
	H.set_hand(st2, 4, ["bo"])
	H.discard_card(st2, "parry")
	st2.deck.cards.clear()
	st2.players[3].honor = 1
	H.make_active(st2, 1)
	res = H.act(st2, 1, {"type": "play_card", "card_uid": H.hand_uid(st2, 1, "bo"), "target_id": 2})
	ok(res, "Tomoe hits Ushiwaka; his draw reshuffles and ends the game")
	eq(st2.players[2].resilience, 3, "Ushiwaka 4 -> 3")
	eq(st2.status, Enums.STATUS_FINISHED, "game finished by the reshuffle Honor loss")
	eq(str(st2.result.get("reason", "")), Enums.REASON_VICTORY_OF_HONOR, "Victory of Honor")
	eq(st2.players[3].honor, 0, "player 3 Honor 1 -> 0")
	eq(st2.players[1].honor, 4, "Tomoe (Shogun) Honor 5 -> 4")
	eq(st2.players[2].honor, 2, "Ushiwaka Honor 3 -> 2")
	eq(st2.players[4].honor, 2, "player 4 Honor 3 -> 2")
	eq(H.event_types(res["events"]), [
		Events.CARD_PLAYED, Events.ATTACK_RESOLVED, Events.WOUNDS_DEALT,
		Events.DECK_RESHUFFLED, Events.HONOR_LOST, Events.HONOR_LOST, Events.HONOR_LOST, Events.HONOR_LOST,
		Events.GAME_FINISHED,
	], "no card_drawn events after the game ended")
	check(H.find_event(res["events"], Events.CARD_DRAWN).is_empty(), "neither Ushiwaka nor Tomoe drew a card")
	eq(st2.players[1].hand.size(), 0, "Tomoe did not draw")
	eq(st2.players[2].hand.size(), 1, "Ushiwaka did not draw")
	eq(st2.final_defeat, {}, "reshuffle ending has no final defeat")
	eq(st2.result.get("deadly_strike", {}).get("applied", true), false, "no Deadly Strike")
