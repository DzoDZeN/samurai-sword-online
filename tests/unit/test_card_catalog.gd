extends "res://tests/unit/test_framework.gd"

const H = preload("res://tests/unit/test_helpers.gd")
const CardCatalog = preload("res://scripts/game/core/card_catalog.gd")
const Enums = preload("res://scripts/shared/enums/game_enums.gd")


func run_all() -> void:
	test_deck_composition()
	test_build_initial_deck()
	test_characters()
	test_roles_and_setup_tables()
	test_multipliers()


func _count_by_type(type_id: String) -> int:
	var total := 0
	for def_id in CardCatalog.CARDS.keys():
		if str(CardCatalog.CARDS[def_id]["type"]) == type_id:
			total += int(CardCatalog.CARDS[def_id]["copies"])
	return total


func _count_by_copies() -> int:
	var total := 0
	for def_id in CardCatalog.CARDS.keys():
		total += int(CardCatalog.CARDS[def_id]["copies"])
	return total


func test_deck_composition() -> void:
	begin("deck composition: 90 cards = 32 weapons + 15 properties + 43 actions")
	eq(CardCatalog.CARDS.size(), 19, "19 card definitions (7 weapons + 4 properties + 8 actions)")
	eq(_count_by_copies(), 90, "total copies")
	eq(_count_by_type(Enums.CARD_WEAPON), 32, "weapons")
	eq(_count_by_type(Enums.CARD_PROPERTY), 15, "properties")
	eq(_count_by_type(Enums.CARD_ACTION), 43, "actions")
	eq(CardCatalog.CARD_ORDER.size(), CardCatalog.CARDS.size(), "CARD_ORDER covers all definitions")
	for def_id in CardCatalog.CARD_ORDER:
		check(CardCatalog.CARDS.has(def_id), "CARD_ORDER id exists in CARDS: " + str(def_id))
	for def_id in CardCatalog.CARDS.keys():
		var def: Dictionary = CardCatalog.CARDS[def_id]
		for key in ["name", "name_ru", "type", "effect", "copies", "difficulty", "damage", "text_ru"]:
			check(def.has(key), "%s has key %s" % [def_id, key])
		check(int(def["copies"]) > 0, "%s copies > 0" % def_id)
		check(str(def["text_ru"]) != "", "%s has Russian text" % def_id)
		if str(def["type"]) == Enums.CARD_WEAPON:
			check(int(def["difficulty"]) >= 1 and int(def["damage"]) >= 1, "%s has positive difficulty/damage" % def_id)
	# Known weapon stats (project assumptions, see docs/game-rules.md §9.1)
	var expected_weapons := {
		"bo": [1, 1, 6], "wakizashi": [2, 1, 5], "shuriken": [2, 1, 6], "kusarigama": [2, 2, 5],
		"naginata": [3, 2, 4], "daikyu": [4, 2, 3], "nodachi": [3, 3, 3],
	}
	for def_id in expected_weapons.keys():
		var w: Array = expected_weapons[def_id]
		eq(CardCatalog.CARDS[def_id]["difficulty"], w[0], def_id + " difficulty")
		eq(CardCatalog.CARDS[def_id]["damage"], w[1], def_id + " damage")
		eq(CardCatalog.CARDS[def_id]["copies"], w[2], def_id + " copies")


func _deck_order(rng_seed: int) -> Array:
	var rng: RandomNumberGenerator = H.new_rng(rng_seed)
	var cards: Array = CardCatalog.build_initial_deck(rng)
	var out: Array = []
	for entry in cards:
		out.append("%d:%s" % [int(entry["uid"]), str(entry["def"])])
	return out


func test_build_initial_deck() -> void:
	begin("build_initial_deck: 90 unique uids, deterministic per seed, respects copies")
	var rng: RandomNumberGenerator = H.new_rng(7)
	var deck: Array = CardCatalog.build_initial_deck(rng)
	eq(deck.size(), 90, "deck size")
	var uids: Dictionary = {}
	var def_counts: Dictionary = {}
	for entry in deck:
		uids[int(entry["uid"])] = true
		def_counts[entry["def"]] = int(def_counts.get(entry["def"], 0)) + 1
	eq(uids.size(), 90, "all uids unique")
	for def_id in CardCatalog.CARDS.keys():
		eq(int(def_counts.get(def_id, 0)), int(CardCatalog.CARDS[def_id]["copies"]), "copies of " + str(def_id))
	var a: Array = _deck_order(1234)
	var b: Array = _deck_order(1234)
	var c: Array = _deck_order(4321)
	eq(a, b, "same seed -> same shuffled deck")
	neq(a, c, "different seed -> different order")


func test_characters() -> void:
	begin("characters: 12 unique, resilience values, Russian names")
	eq(CardCatalog.CHARACTER_IDS.size(), 12, "12 characters")
	eq(CardCatalog.CHARACTERS.size(), 12, "12 character definitions")
	var unique: Dictionary = {}
	var count4 := 0
	var count5 := 0
	for char_id in CardCatalog.CHARACTER_IDS:
		unique[char_id] = true
		check(CardCatalog.CHARACTERS.has(char_id), "character exists: " + str(char_id))
		var cdef: Dictionary = CardCatalog.CHARACTERS[char_id]
		var res: int = int(cdef["resilience"])
		check(res == 4 or res == 5, "%s resilience is 4 or 5" % char_id)
		if res == 4:
			count4 += 1
		else:
			count5 += 1
		check(str(cdef["name"]) != "" and str(cdef["name_ru"]) != "", "%s has names" % char_id)
		check(str(cdef["text_ru"]) != "", "%s has ability text" % char_id)
	eq(unique.size(), 12, "no duplicate character ids")
	eq(count4, 5, "five characters with resilience 4")
	eq(count5, 7, "seven characters with resilience 5")
	eq(CardCatalog.get_character("hanzo")["resilience"], 4, "Hanzō resilience")
	eq(CardCatalog.get_character("ushiwaka")["resilience"], 4, "Ushiwaka resilience")
	eq(CardCatalog.get_character("benkei")["resilience"], 5, "Benkei resilience")


func test_roles_and_setup_tables() -> void:
	begin("role sets, Honor setup, hand sizes")
	var expected_roles := {
		1: {"shogun": 1, "samurai": 0, "ninja": 0, "ronin": 0},
		2: {"shogun": 1, "samurai": 0, "ninja": 1, "ronin": 0},
		3: {"shogun": 1, "samurai": 0, "ninja": 2, "ronin": 0},
		4: {"shogun": 1, "samurai": 1, "ninja": 2, "ronin": 0},
		5: {"shogun": 1, "samurai": 1, "ninja": 2, "ronin": 1},
		6: {"shogun": 1, "samurai": 1, "ninja": 3, "ronin": 1},
		7: {"shogun": 1, "samurai": 2, "ninja": 3, "ronin": 1},
	}
	for n in range(1, 8):
		eq(CardCatalog.ROLE_SETS[n], expected_roles[n], "role set for %d players" % n)
		var total := 0
		for role in expected_roles[n].keys():
			total += int(expected_roles[n][role])
		eq(total, n, "role set sums to player count %d" % n)
	eq(CardCatalog.starting_honor(1, true), 6, "1p Shogun honor")
	eq(CardCatalog.starting_honor(1, false), 3, "1p other honor")
	eq(CardCatalog.starting_honor(2, true), 5, "2p Shogun honor")
	eq(CardCatalog.starting_honor(2, false), 3, "2p other honor")
	eq(CardCatalog.starting_honor(3, true), 6, "3p Shogun honor")
	eq(CardCatalog.starting_honor(3, false), 3, "3p other honor")
	eq(CardCatalog.starting_honor(4, true), 5, "4p Shogun honor")
	eq(CardCatalog.starting_honor(4, false), 3, "4p other honor")
	eq(CardCatalog.starting_honor(5, true), 5, "5p Shogun honor")
	eq(CardCatalog.starting_honor(5, false), 3, "5p other honor")
	eq(CardCatalog.starting_honor(6, true), 5, "6p Shogun honor")
	eq(CardCatalog.starting_honor(6, false), 4, "6p other honor")
	eq(CardCatalog.starting_honor(7, true), 5, "7p Shogun honor")
	eq(CardCatalog.starting_honor(7, false), 4, "7p other honor")
	var expected_hands := [4, 5, 5, 6, 6, 7, 7]
	for offset in 7:
		eq(CardCatalog.initial_hand_size(7, offset), expected_hands[offset], "starting hand size by offset %d" % offset)
	eq(CardCatalog.initial_hand_size(4, 4), 0, "offset out of range -> 0")
	eq(CardCatalog.initial_hand_size(3, -1), 0, "negative offset -> 0")


func test_multipliers() -> void:
	begin("role score multipliers per player count")
	# 3 players: Shogun x2, Ninja x1
	eq(CardCatalog.multiplier("shogun", 3), 2, "3p shogun x2")
	eq(CardCatalog.multiplier("ninja", 3, 1, 3), 1, "3p ninja x1")
	eq(CardCatalog.multiplier("ronin", 3), 0, "3p no ronin")
	# 4 players: Shogun x1, Samurai x2, higher-star Ninja x2, lower x1
	eq(CardCatalog.multiplier("shogun", 4), 1, "4p shogun x1")
	eq(CardCatalog.multiplier("samurai", 4), 2, "4p samurai x2")
	eq(CardCatalog.multiplier("ninja", 4, 3, 3), 2, "4p top ninja x2")
	eq(CardCatalog.multiplier("ninja", 4, 2, 3), 1, "4p lower ninja x1")
	eq(CardCatalog.multiplier("ninja", 4, 1, 2), 1, "4p lower ninja (1 vs 2) x1")
	eq(CardCatalog.multiplier("ninja", 4, 2, 2), 2, "4p top ninja (2 vs 1) x2")
	# 5 players: Shogun x1, Samurai x1, Ninja x1, Ronin x2
	eq(CardCatalog.multiplier("shogun", 5), 1, "5p shogun x1")
	eq(CardCatalog.multiplier("samurai", 5), 1, "5p samurai x1")
	eq(CardCatalog.multiplier("ninja", 5, 3, 3), 1, "5p ninja x1 even with top stars")
	eq(CardCatalog.multiplier("ronin", 5), 2, "5p ronin x2")
	# 6 players: Shogun x1, Samurai x2, Ninja x1, Ronin x3
	eq(CardCatalog.multiplier("shogun", 6), 1, "6p shogun x1")
	eq(CardCatalog.multiplier("samurai", 6), 2, "6p samurai x2")
	eq(CardCatalog.multiplier("ninja", 6, 3, 3), 1, "6p ninja x1")
	eq(CardCatalog.multiplier("ronin", 6), 3, "6p ronin x3")
	# 7 players: Shogun x1, Samurai x1, Ninja x1, Ronin x3
	eq(CardCatalog.multiplier("shogun", 7), 1, "7p shogun x1")
	eq(CardCatalog.multiplier("samurai", 7), 1, "7p samurai x1")
	eq(CardCatalog.multiplier("ninja", 7, 3, 3), 1, "7p ninja x1")
	eq(CardCatalog.multiplier("ronin", 7), 3, "7p ronin x3")
