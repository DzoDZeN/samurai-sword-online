extends "res://tests/unit/test_framework.gd"

const H = preload("res://tests/unit/test_helpers.gd")
const GameEngine = preload("res://scripts/game/rules/game_engine.gd")
const GameRules = preload("res://scripts/game/rules/game_rules.gd")
const VictorySystem = preload("res://scripts/game/victory/victory_system.gd")
const CardCatalog = preload("res://scripts/game/core/card_catalog.gd")
const Enums = preload("res://scripts/shared/enums/game_enums.gd")
const Events = preload("res://scripts/shared/events/game_events.gd")
const NP = preload("res://scripts/network/network_protocol.gd")

const ROLES_3 := [Enums.ROLE_SHOGUN, [Enums.ROLE_NINJA, 3], [Enums.ROLE_NINJA, 1]]
const ROLES_4 := [Enums.ROLE_SHOGUN, Enums.ROLE_SAMURAI, [Enums.ROLE_NINJA, 3], [Enums.ROLE_NINJA, 1]]
const ROLES_5 := [Enums.ROLE_SHOGUN, Enums.ROLE_SAMURAI, [Enums.ROLE_NINJA, 3], [Enums.ROLE_NINJA, 1], Enums.ROLE_RONIN]


func run_all() -> void:
	test_multiplier_table()
	test_result_structure_and_daimyo()
	test_daimyo_ronin_and_misc()
	test_tie_breaks()
	test_higher_score_wins()
	test_deadly_strike_ally_kills_shogun()
	test_deadly_strike_ninja_kills_ninja()
	test_no_deadly_strike_different_teams()
	test_deadly_strike_not_applied_directly()
	test_reshuffle_end_no_deadly_strike()
	test_swordmaster_cross_team()
	test_swordmaster_ally_not_awarded()
	test_honor_priority_over_swordmaster()
	test_three_player_no_swordmaster()
	test_two_player_swordmaster()
	test_actions_rejected_after_game_over()


## Builds a deterministic state with fixed roles, honors and characters.
## 1..2 player states use the admin test-match flag (docs/game-rules.md §2.1 [И]).
func _prep(n: int, roles: Array, honors: Array, chars: Array = []):
	var st = H.start_state(n, 101, n < 3)
	H.set_roles(st, roles)
	for i in n:
		st.players[i + 1].honor = int(honors[i])
	H.set_all_characters(st, Enums.CHAR_NOBUNAGA)
	for i in n:
		H.set_hand(st, i + 1, [])  # drop random starting hands so tests control every card
	for i in chars.size():
		if str(chars[i]) != "":
			H.set_character(st, i + 1, str(chars[i]))
	return st


func _members_by_id(team_entry: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for m in team_entry.get("members", []):
		out[int(m.get("player_id", -1))] = m
	return out


func _player_row(result: Dictionary, player_id: int) -> Dictionary:
	for row in result.get("players", []):
		if int(row.get("player_id", -1)) == player_id:
			return row
	return {}


func _team_row(result: Dictionary, team_id: String) -> Dictionary:
	for row in result.get("teams", []):
		if str(row.get("team", "")) == team_id:
			return row
	return {}


func _no_deadly() -> Dictionary:
	return {"applied": false, "team": "", "defeated_id": -1, "by_id": -1}


# =====================================================================================
# MULTIPLIERS
# =====================================================================================

func test_multiplier_table() -> void:
	begin("victory: role multipliers by player count")
	# Shogun
	eq(CardCatalog.multiplier(Enums.ROLE_SHOGUN, 3), 2, "Shogun 3p x2")
	for n in [4, 5, 6, 7]:
		eq(CardCatalog.multiplier(Enums.ROLE_SHOGUN, n), 1, "Shogun %dp x1" % n)
	# Samurai
	eq(CardCatalog.multiplier(Enums.ROLE_SAMURAI, 4), 2, "Samurai 4p x2")
	eq(CardCatalog.multiplier(Enums.ROLE_SAMURAI, 5), 1, "Samurai 5p x1")
	eq(CardCatalog.multiplier(Enums.ROLE_SAMURAI, 6), 2, "Samurai 6p x2")
	eq(CardCatalog.multiplier(Enums.ROLE_SAMURAI, 7), 1, "Samurai 7p x1")
	# Ninja
	for n in [3, 5, 6, 7]:
		eq(CardCatalog.multiplier(Enums.ROLE_NINJA, n, 3, 3), 1, "Ninja %dp x1" % n)
	eq(CardCatalog.multiplier(Enums.ROLE_NINJA, 4, 3, 3), 2, "4p Ninja with top stars x2")
	eq(CardCatalog.multiplier(Enums.ROLE_NINJA, 4, 2, 3), 1, "4p Ninja with fewer stars x1")
	eq(CardCatalog.multiplier(Enums.ROLE_NINJA, 4, 1, 3), 1, "4p Ninja 1 star vs top 3 x1")
	eq(CardCatalog.multiplier(Enums.ROLE_NINJA, 4, 2, 2), 2, "4p Ninja higher of 1/2 x2")
	eq(CardCatalog.multiplier(Enums.ROLE_NINJA, 4, 1, 2), 1, "4p Ninja lower of 1/2 x1")
	eq(CardCatalog.multiplier(Enums.ROLE_NINJA, 4, 3, 2), 2, "4p Ninja stars >= top x2")
	# 1..2 players (admin test matches)
	eq(CardCatalog.multiplier(Enums.ROLE_SHOGUN, 1), 1, "Shogun 1p x1")
	eq(CardCatalog.multiplier(Enums.ROLE_SHOGUN, 2), 1, "Shogun 2p x1")
	eq(CardCatalog.multiplier(Enums.ROLE_NINJA, 2, 2, 2), 1, "Ninja 2p x1")
	eq(CardCatalog.multiplier(Enums.ROLE_RONIN, 2), 0, "Ronin n/a in 2p -> 0")
	# Ronin
	eq(CardCatalog.multiplier(Enums.ROLE_RONIN, 3), 0, "Ronin n/a in 3p -> 0")
	eq(CardCatalog.multiplier(Enums.ROLE_RONIN, 4), 0, "Ronin n/a in 4p -> 0")
	eq(CardCatalog.multiplier(Enums.ROLE_RONIN, 5), 2, "Ronin 5p x2")
	eq(CardCatalog.multiplier(Enums.ROLE_RONIN, 6), 3, "Ronin 6p x3")
	eq(CardCatalog.multiplier(Enums.ROLE_RONIN, 7), 3, "Ronin 7p x3")
	eq(CardCatalog.multiplier("unknown_role", 4), 0, "unknown role -> 0")
	# top_ninja_stars helper
	var st = _prep(4, ROLES_4, [5, 3, 3, 3])
	eq(GameRules.top_ninja_stars(st), 3, "top ninja stars in ROLES_4 = 3")
	var st5 = _prep(5, ROLES_5, [5, 3, 3, 3, 3])
	eq(GameRules.top_ninja_stars(st5), 3, "top ninja stars in 5p = 3")
	st5.players[3].ninja_stars = 1
	st5.players[4].ninja_stars = 2
	eq(GameRules.top_ninja_stars(st5), 2, "top ninja stars follows ninja roles only")


# =====================================================================================
# RESULT STRUCTURE / DAIMYO
# =====================================================================================

func test_result_structure_and_daimyo() -> void:
	begin("victory: Result structure, member ordering, Daimyo bonus in hand")
	var st = _prep(4, ROLES_4, [5, 3, 3, 3])
	H.give_card(st, 2, "daimyo")
	H.give_card(st, 2, "daimyo")
	H.give_in_play(st, 1, "daimyo")           # in play: not counted
	H.discard_card(st, "daimyo")               # discard: not counted
	eq(H.count_def_in_hand(st, 2, "daimyo"), 2, "setup: p2 holds 2 Daimyo")
	var result: Dictionary = VictorySystem.build_result(st, Enums.REASON_VICTORY_OF_HONOR)

	# Top-level keys
	for key in ["reason", "winner_team", "winner_player_ids", "swordmaster_player_id", "deadly_strike", "teams", "players"]:
		check(result.has(key), "result has key %s" % key)
	eq(str(result["reason"]), Enums.REASON_VICTORY_OF_HONOR, "reason")
	eq(str(result["winner_team"]), Enums.TEAM_SHOGUN_SAMURAI, "winner_team = shogun_samurai")
	eq(result["winner_player_ids"], [1, 2], "winner_player_ids = both members of the winning team")
	eq(result["swordmaster_player_id"], null, "swordmaster_player_id = null for Victory of Honor")
	eq(result["deadly_strike"], _no_deadly(), "deadly_strike not applied")
	eq(result["teams"].size(), 3, "always three teams")
	eq(result["players"].size(), 4, "four player rows")

	# Teams: fixed order and totals
	eq(str(result["teams"][0]["team"]), Enums.TEAM_SHOGUN_SAMURAI, "teams[0] = shogun_samurai")
	eq(str(result["teams"][1]["team"]), Enums.TEAM_NINJA, "teams[1] = ninja")
	eq(str(result["teams"][2]["team"]), Enums.TEAM_RONIN, "teams[2] = ronin")
	var ss: Dictionary = result["teams"][0]
	var nj: Dictionary = result["teams"][1]
	var rn: Dictionary = result["teams"][2]
	for team_row in [ss, nj, rn]:
		for key in ["team", "base_score", "penalty", "score", "members"]:
			check(team_row.has(key), "team row has key %s" % key)
	eq(ss["members"].size(), 2, "SS has 2 members")
	eq(nj["members"].size(), 2, "Ninja has 2 members")
	eq(rn["members"].size(), 0, "Ronin is empty in 4p")
	# p1: Shogun x1: 5; p2: Samurai x2: 3*2=6 + 2 Daimyo = 8 -> SS base 13
	eq(int(ss["base_score"]), 13, "SS base score 5 + (6 + 2) = 13")
	eq(int(ss["penalty"]), 0, "SS penalty 0")
	eq(int(ss["score"]), 13, "SS score 13")
	# p3: Ninja stars 3 x2 = 6; p4: Ninja stars 1 x1 = 3 -> 9
	eq(int(nj["base_score"]), 9, "Ninja base score 6 + 3 = 9")
	eq(int(nj["score"]), 9, "Ninja score 9")
	eq(int(rn["base_score"]), 0, "Ronin base score 0")
	eq(int(rn["score"]), 0, "Ronin score 0")

	# Individual rows
	var r1: Dictionary = _player_row(result, 1)
	var r2: Dictionary = _player_row(result, 2)
	var r3: Dictionary = _player_row(result, 3)
	var r4: Dictionary = _player_row(result, 4)
	for row in [r1, r2, r3, r4]:
		check(not row.is_empty(), "player row exists")
		for key in ["player_id", "name", "role", "team", "ninja_stars", "character", "character_name",
				"honor", "multiplier", "honor_score", "daimyo_bonus", "total", "resilience",
				"max_resilience", "is_winner"]:
			check(row.has(key), "player row has key %s" % key)
	eq(int(r1["honor"]), 5, "p1 honor 5")
	eq(int(r1["multiplier"]), 1, "p1 Shogun x1")
	eq(int(r1["honor_score"]), 5, "p1 honor_score 5")
	eq(int(r1["daimyo_bonus"]), 0, "p1 Daimyo in play is not counted")
	eq(int(r1["total"]), 5, "p1 total 5")
	eq(bool(r1["is_winner"]), true, "p1 is_winner")
	eq(str(r1["team"]), Enums.TEAM_SHOGUN_SAMURAI, "p1 team")
	eq(str(r1["role"]), Enums.ROLE_SHOGUN, "p1 role")
	eq(int(r1["ninja_stars"]), 0, "p1 ninja_stars 0")
	eq(int(r1["max_resilience"]), 5, "p1 max_resilience 5")
	eq(str(r1["character"]), Enums.CHAR_NOBUNAGA, "p1 character")
	eq(str(r1["character_name"]), str(CardCatalog.get_character(Enums.CHAR_NOBUNAGA).get("name", "")), "p1 character_name")
	eq(str(r1["name"]), "P1", "p1 name")
	eq(int(r2["multiplier"]), 2, "p2 Samurai x2 in 4p")
	eq(int(r2["honor_score"]), 6, "p2 honor_score 3*2 = 6")
	eq(int(r2["daimyo_bonus"]), 2, "p2 Daimyo bonus 2 (not multiplied)")
	eq(int(r2["total"]), 8, "p2 total 6 + 2 = 8")
	eq(bool(r2["is_winner"]), true, "p2 is_winner")
	eq(int(r3["multiplier"]), 2, "p3 Ninja top stars x2")
	eq(int(r3["ninja_stars"]), 3, "p3 stars 3")
	eq(int(r3["honor_score"]), 6, "p3 honor_score 6")
	eq(int(r3["total"]), 6, "p3 total 6")
	eq(bool(r3["is_winner"]), false, "p3 not winner")
	eq(int(r4["multiplier"]), 1, "p4 Ninja fewer stars x1")
	eq(int(r4["ninja_stars"]), 1, "p4 stars 1")
	eq(int(r4["honor_score"]), 3, "p4 honor_score 3")
	eq(int(r4["total"]), 3, "p4 total 3")
	eq(bool(r4["is_winner"]), false, "p4 not winner")

	# players array: grouped by team order (SS seats 1,2 then Ninja seats 3,4), with is_winner only on flat rows
	var order: Array = []
	for row in result["players"]:
		order.append(int(row["player_id"]))
	eq(order, [1, 2, 3, 4], "players ordered by team order then seat")
	check(ss["members"][0].has("player_id"), "team member row has player_id")
	# JSON round-trip (network-serializable)
	var js: String = JSON.stringify(result)
	check(js.length() > 0, "result is JSON-serializable")
	var back: Variant = JSON.parse_string(js)
	check(typeof(back) == TYPE_DICTIONARY, "result parses back as a Dictionary")
	eq(str((back as Dictionary).get("winner_team", "")), Enums.TEAM_SHOGUN_SAMURAI, "round-trip winner_team")

	# 7p ordering: team members follow seat order, players follow team order
	var st7 = _prep(7, [[Enums.ROLE_NINJA, 1], Enums.ROLE_SAMURAI, [Enums.ROLE_NINJA, 2], Enums.ROLE_RONIN, Enums.ROLE_SHOGUN, Enums.ROLE_SAMURAI, [Enums.ROLE_NINJA, 3]],
		[4, 4, 4, 4, 5, 4, 4])
	# give p1 (Ninja) a daimyo? no: all duties on multiplier
	var res7: Dictionary = VictorySystem.build_result(st7, Enums.REASON_VICTORY_OF_HONOR)
	eq(str(res7["teams"][0]["team"]), Enums.TEAM_SHOGUN_SAMURAI, "7p teams[0]")
	eq(str(res7["teams"][1]["team"]), Enums.TEAM_NINJA, "7p teams[1]")
	eq(str(res7["teams"][2]["team"]), Enums.TEAM_RONIN, "7p teams[2]")
	var ss7: Dictionary = _team_row(res7, Enums.TEAM_SHOGUN_SAMURAI)
	var ss7_ids: Array = []
	for m in ss7["members"]:
		ss7_ids.append(int(m["player_id"]))
	eq(ss7_ids, [2, 5, 6], "7p SS members in seat order: Samurai(2), Shogun(5), Samurai(6)")
	# SS: p2 4x1 + p5 5x1 + p6 4x1 = 13; Ninja: 4+4+4 = 12; Ronin: 4x3 = 12 -> SS wins (no tie at top)
	eq(int(ss7["score"]), 13, "7p SS score 13")
	eq(int(_team_row(res7, Enums.TEAM_NINJA)["score"]), 12, "7p Ninja score 12")
	eq(int(_team_row(res7, Enums.TEAM_RONIN)["score"]), 12, "7p Ronin 4x3 = 12")
	eq(str(res7["winner_team"]), Enums.TEAM_SHOGUN_SAMURAI, "7p SS wins with 13")
	var order7: Array = []
	for row in res7["players"]:
		order7.append(int(row["player_id"]))
	eq(order7, [2, 5, 6, 1, 3, 7, 4], "7p players grouped SS, then Ninja, then Ronin; seat order inside")
	eq(res7["winner_player_ids"], [2, 5, 6], "7p winner ids = all SS members")

	# 6p: Samurai x2, Ronin x3
	var st6 = _prep(6, [Enums.ROLE_SHOGUN, Enums.ROLE_SAMURAI, [Enums.ROLE_NINJA, 1], [Enums.ROLE_NINJA, 2], [Enums.ROLE_NINJA, 3], Enums.ROLE_RONIN],
		[5, 4, 4, 4, 4, 4])
	var res6: Dictionary = VictorySystem.build_result(st6, Enums.REASON_VICTORY_OF_HONOR)
	eq(int(_player_row(res6, 2)["multiplier"]), 2, "6p Samurai x2")
	eq(int(_player_row(res6, 3)["multiplier"]), 1, "6p Ninja x1 regardless of stars")
	eq(int(_player_row(res6, 5)["multiplier"]), 1, "6p top-star Ninja still x1")
	eq(int(_player_row(res6, 6)["multiplier"]), 3, "6p Ronin x3")
	eq(int(_team_row(res6, Enums.TEAM_SHOGUN_SAMURAI)["score"]), 13, "6p SS 5 + 4*2 = 13")
	eq(int(_team_row(res6, Enums.TEAM_NINJA)["score"]), 12, "6p Ninja 3*4 = 12")
	eq(int(_team_row(res6, Enums.TEAM_RONIN)["score"]), 12, "6p Ronin 4*3 = 12")


func test_daimyo_ronin_and_misc() -> void:
	begin("victory: Daimyo gives 0 to Ronin and stacks for other roles")
	# 5p: p1 Shogun, p2 Samurai, p3/p4 Ninja, p5 Ronin
	var st = _prep(5, ROLES_5, [5, 3, 3, 3, 3])
	H.give_card(st, 5, "daimyo")
	H.give_card(st, 5, "daimyo")
	H.give_card(st, 1, "daimyo")
	H.give_in_play(st, 3, "daimyo")
	var res: Dictionary = VictorySystem.build_result(st, Enums.REASON_VICTORY_OF_HONOR)
	var r5: Dictionary = _player_row(res, 5)
	eq(str(r5["role"]), Enums.ROLE_RONIN, "p5 is Ronin")
	eq(int(r5["multiplier"]), 2, "5p Ronin x2")
	eq(int(r5["honor_score"]), 6, "5p Ronin honor_score 3*2 = 6")
	eq(int(r5["daimyo_bonus"]), 0, "Ronin gets 0 for Daimyo in hand")
	eq(int(r5["total"]), 6, "Ronin total 6")
	var r1: Dictionary = _player_row(res, 1)
	eq(int(r1["daimyo_bonus"]), 1, "Shogun gets 1 for Daimyo in hand")
	eq(int(r1["total"]), 6, "Shogun total 5 + 1 = 6")
	var r2: Dictionary = _player_row(res, 2)
	eq(int(r2["multiplier"]), 1, "5p Samurai x1")
	eq(int(r2["total"]), 3, "Samurai total 3")
	var r3: Dictionary = _player_row(res, 3)
	eq(int(r3["daimyo_bonus"]), 0, "Daimyo in play does not count for Ninja")
	eq(int(r3["total"]), 3, "Ninja total 3")
	# SS 6+3 = 9; Ninja 3+3 = 6; Ronin 6 -> SS wins
	eq(int(_team_row(res, Enums.TEAM_SHOGUN_SAMURAI)["score"]), 9, "SS 9")
	eq(int(_team_row(res, Enums.TEAM_NINJA)["score"]), 6, "Ninja 6")
	eq(int(_team_row(res, Enums.TEAM_RONIN)["score"]), 6, "Ronin 6")
	eq(str(res["winner_team"]), Enums.TEAM_SHOGUN_SAMURAI, "SS wins")
	eq(res["winner_player_ids"], [1, 2], "winner ids [1,2]")
	eq(str(_team_row(res, Enums.TEAM_RONIN)["team"]), Enums.TEAM_RONIN, "ronin team row present")
	eq(_team_row(res, Enums.TEAM_RONIN)["members"].size(), 1, "ronin has 1 member")


# =====================================================================================
# TIE-BREAKS
# =====================================================================================

func test_tie_breaks() -> void:
	begin("victory: tie-break Ninja > Shogun/Samurai > Ronin")
	# 4p: SS = 2 + 2*2 = 6; Ninja = (2*2) + 2 = 6 -> Ninja wins on tie
	var st = _prep(4, ROLES_4, [2, 2, 2, 2])
	var res: Dictionary = VictorySystem.build_result(st, Enums.REASON_VICTORY_OF_HONOR)
	eq(int(_team_row(res, Enums.TEAM_SHOGUN_SAMURAI)["score"]), 6, "tie setup: SS 6")
	eq(int(_team_row(res, Enums.TEAM_NINJA)["score"]), 6, "tie setup: Ninja 6")
	eq(str(res["winner_team"]), Enums.TEAM_NINJA, "Ninja beats SS on equal score")
	eq(res["winner_player_ids"], [3, 4], "all Ninja members are winners")
	eq(bool(_player_row(res, 3)["is_winner"]), true, "p3 is_winner")
	eq(bool(_player_row(res, 4)["is_winner"]), true, "p4 is_winner")
	eq(bool(_player_row(res, 1)["is_winner"]), false, "p1 loses tie")
	eq(bool(_player_row(res, 2)["is_winner"]), false, "p2 loses tie")

	# 5p: SS = 2 + 2 = 4; Ronin = 2*2 = 4; Ninja = 1 + 1 = 2 -> SS beats Ronin on tie
	var st2 = _prep(5, ROLES_5, [2, 2, 1, 1, 2])
	var res2: Dictionary = VictorySystem.build_result(st2, Enums.REASON_VICTORY_OF_HONOR)
	eq(int(_team_row(res2, Enums.TEAM_SHOGUN_SAMURAI)["score"]), 4, "tie setup 5p: SS 4")
	eq(int(_team_row(res2, Enums.TEAM_RONIN)["score"]), 4, "tie setup 5p: Ronin 4")
	eq(str(res2["winner_team"]), Enums.TEAM_SHOGUN_SAMURAI, "SS beats Ronin on equal score")
	eq(res2["winner_player_ids"], [1, 2], "SS winners [1,2]")

	# 5p: Ninja ties Ronin at the top -> Ninja wins
	var st3 = _prep(5, ROLES_5, [1, 1, 2, 2, 2])
	# SS 2; Ninja 2+2=4; Ronin 2*2=4 -> Ninja on tie
	var res3: Dictionary = VictorySystem.build_result(st3, Enums.REASON_VICTORY_OF_HONOR)
	eq(int(_team_row(res3, Enums.TEAM_NINJA)["score"]), 4, "tie setup 5p: Ninja 4")
	eq(int(_team_row(res3, Enums.TEAM_RONIN)["score"]), 4, "tie setup 5p: Ronin 4")
	eq(str(res3["winner_team"]), Enums.TEAM_NINJA, "Ninja beats Ronin on equal score")
	eq(res3["winner_player_ids"], [3, 4], "Ninja winners [3,4]")

	# 5p: three-way tie 4 / 4 / 4 -> Ninja wins
	var st4 = _prep(5, ROLES_5, [2, 2, 2, 2, 2])
	# SS 2+2=4; Ninja 2+2=4; Ronin 2*2=4
	var res4: Dictionary = VictorySystem.build_result(st4, Enums.REASON_VICTORY_OF_HONOR)
	eq(int(_team_row(res4, Enums.TEAM_SHOGUN_SAMURAI)["score"]), 4, "3-way tie: SS 4")
	eq(int(_team_row(res4, Enums.TEAM_NINJA)["score"]), 4, "3-way tie: Ninja 4")
	eq(int(_team_row(res4, Enums.TEAM_RONIN)["score"]), 4, "3-way tie: Ronin 4")
	eq(str(res4["winner_team"]), Enums.TEAM_NINJA, "3-way tie -> Ninja")

	# 7p: Ronin (xg3) ties SS at top -> SS wins
	# p1 Shogun honor 2 (2), p2 Samurai honor 2 (2), p3 Samurai honor 2 (2) => SS 6
	# p4,p5,p6 Ninja honor 1 each => 3; p7 Ronin honor 2 * 3 = 6
	var st5 = _prep(7, [Enums.ROLE_SHOGUN, Enums.ROLE_SAMURAI, Enums.ROLE_SAMURAI, [Enums.ROLE_NINJA, 1], [Enums.ROLE_NINJA, 2], [Enums.ROLE_NINJA, 3], Enums.ROLE_RONIN],
		[2, 2, 2, 1, 1, 1, 2])
	var res5: Dictionary = VictorySystem.build_result(st5, Enums.REASON_VICTORY_OF_HONOR)
	eq(int(_team_row(res5, Enums.TEAM_SHOGUN_SAMURAI)["score"]), 6, "7p tie: SS 6")
	eq(int(_team_row(res5, Enums.TEAM_RONIN)["score"]), 6, "7p tie: Ronin 6")
	eq(str(res5["winner_team"]), Enums.TEAM_SHOGUN_SAMURAI, "7p: SS beats Ronin on tie")
	eq(res5["winner_player_ids"], [1, 2, 3], "7p SS winners [1,2,3]")


func test_higher_score_wins() -> void:
	begin("victory: higher score wins regardless of tie priority")
	# 4p: SS 5 + 0 = 5; Ninja 3*2 + 1 = 7 -> Ninja wins
	var st = _prep(4, ROLES_4, [5, 0, 3, 1])
	var res: Dictionary = VictorySystem.build_result(st, Enums.REASON_VICTORY_OF_HONOR)
	eq(int(_team_row(res, Enums.TEAM_SHOGUN_SAMURAI)["score"]), 5, "SS 5")
	eq(int(_team_row(res, Enums.TEAM_NINJA)["score"]), 7, "Ninja 7")
	eq(str(res["winner_team"]), Enums.TEAM_NINJA, "higher Ninja score wins")
	eq(res["winner_player_ids"], [3, 4], "winner ids [3,4]")

	# 4p: SS 5 + 3*2 = 11; Ninja 3*2 + 3 = 9 -> SS wins despite Ninja priority
	var st2 = _prep(4, ROLES_4, [5, 3, 3, 3])
	var res2: Dictionary = VictorySystem.build_result(st2, Enums.REASON_VICTORY_OF_HONOR)
	eq(str(res2["winner_team"]), Enums.TEAM_SHOGUN_SAMURAI, "higher SS score wins")
	eq(res2["winner_player_ids"], [1, 2], "SS winners [1,2]")

	# 5p: Ronin alone with the highest score beats both teams
	var st3 = _prep(5, ROLES_5, [5, 3, 3, 3, 4])
	# SS 5+3=8; Ninja 6; Ronin 4*2=8 -> tie SS vs Ronin -> SS... make Ronin 5 (x2=10)
	st3.players[5].honor = 5
	var res3: Dictionary = VictorySystem.build_result(st3, Enums.REASON_VICTORY_OF_HONOR)
	eq(int(_team_row(res3, Enums.TEAM_SHOGUN_SAMURAI)["score"]), 8, "SS 8")
	eq(int(_team_row(res3, Enums.TEAM_RONIN)["score"]), 10, "Ronin 10")
	eq(str(res3["winner_team"]), Enums.TEAM_RONIN, "Ronin wins alone")
	eq(res3["winner_player_ids"], [5], "Ronin is the only winner")
	eq(bool(_player_row(res3, 5)["is_winner"]), true, "p5 winner")
	eq(bool(_player_row(res3, 1)["is_winner"]), false, "p1 not winner")

	# 0 honor / 0 score still produces a valid winner (tie at 0 -> Ninja priority if only ninja... )
	var st4 = _prep(4, ROLES_4, [0, 0, 0, 0])
	var res4: Dictionary = VictorySystem.build_result(st4, Enums.REASON_VICTORY_OF_HONOR)
	eq(str(res4["winner_team"]), Enums.TEAM_NINJA, "all-zero tie -> Ninja")
	eq(res4["winner_player_ids"], [3, 4], "all-zero tie winner ids")


# =====================================================================================
# DEADLY STRIKE
# =====================================================================================

func test_deadly_strike_ally_kills_shogun() -> void:
	begin("victory: Deadly Strike (-3) when Samurai defeats the Shogun (last Honor); changes the winner")
	# p1 Shogun honor 1, p2 Samurai honor 3, p3 Ninja 3* honor 2, p4 Ninja 1* honor 2
	var st = _prep(4, ROLES_4, [1, 3, 2, 2])
	H.set_hand(st, 1, ["armor"])   # p1 not harmless, no Parry
	H.set_hand(st, 2, ["bo"])      # p2 (Samurai) attacks with Bō (difficulty 1, adjacent)
	H.set_hand(st, 3, ["armor"])
	H.set_hand(st, 4, ["armor"])
	st.players[1].resilience = 1
	H.make_active(st, 2)
	var fp_before: String = H.fingerprint(st)
	var res: Dictionary = H.act(st, 2, {"type": "play_card", "card_uid": H.hand_uid(st, 2, "bo"), "target_id": 1})
	ok(res, "Samurai defeats the Shogun")
	eq(st.status, Enums.STATUS_FINISHED, "game finished")
	eq(str(st.result.get("reason", "")), Enums.REASON_VICTORY_OF_HONOR, "reason victory_of_honor")
	eq(st.final_defeat, {"defeated_id": 1, "by_id": 2}, "final_defeat recorded")
	eq(st.players[1].resilience, 0, "Shogun 1 -> 0")
	eq(st.players[1].honor, 0, "Shogun honor 1 -> 0")
	eq(st.players[2].honor, 4, "Samurai honor 3 -> 4 for the defeat")
	var defeated_ev: Dictionary = H.find_event(res["events"], Events.PLAYER_DEFEATED)
	check(not defeated_ev.is_empty(), "player_defeated emitted")
	eq(int(defeated_ev.get("player_id", -1)), 1, "player_defeated.player_id 1")
	eq(int(defeated_ev.get("by_player_id", -1)), 2, "player_defeated.by_player_id 2")
	eq(H.count_events(res["events"], Events.GAME_FINISHED), 1, "one game_finished")
	eq(str(res["events"][res["events"].size() - 1].get("type", "")), Events.GAME_FINISHED, "game_finished is last")
	var fin: Dictionary = H.find_event(res["events"], Events.GAME_FINISHED)
	eq(str(fin.get("reason", "")), Enums.REASON_VICTORY_OF_HONOR, "game_finished.reason")
	eq(str(fin.get("winner_team", "")), Enums.TEAM_NINJA, "game_finished.winner_team = ninja")
	var d: Dictionary = st.result["deadly_strike"]
	eq(bool(d.get("applied", false)), true, "deadly_strike.applied = true")
	eq(str(d.get("team", "")), Enums.TEAM_SHOGUN_SAMURAI, "deadly_strike.team = shogun_samurai")
	eq(int(d.get("defeated_id", -1)), 1, "deadly_strike.defeated_id = 1")
	eq(int(d.get("by_id", -1)), 2, "deadly_strike.by_id = 2")
	var ss: Dictionary = _team_row(st.result, Enums.TEAM_SHOGUN_SAMURAI)
	var nj: Dictionary = _team_row(st.result, Enums.TEAM_NINJA)
	# SS: p1 (0 honor x1=0) + p2 (4 honor x2=8) = 8; penalty 3 -> 5
	eq(int(ss["base_score"]), 8, "SS base_score 8")
	eq(int(ss["penalty"]), 3, "SS penalty 3")
	eq(int(ss["score"]), 5, "SS score 8 - 3 = 5")
	# Ninja: p3 2x2=4 + p4 2x1=2 = 6 -> Ninja win because of the penalty
	eq(int(nj["base_score"]), 6, "Ninja base_score 6")
	eq(int(nj["penalty"]), 0, "Ninja penalty 0")
	eq(int(nj["score"]), 6, "Ninja score 6")
	eq(str(st.result["winner_team"]), Enums.TEAM_NINJA, "Ninja wins 6 vs 5 after penalty")
	eq(st.result["winner_player_ids"], [3, 4], "winner ids [3,4]")
	eq(st.result["swordmaster_player_id"], null, "no swordmaster")
	check(H.fingerprint(st) != fp_before, "state changed")
	eq(GameEngine.get_pending_options(st, 2), [], "no options after the game ended")


func test_deadly_strike_ninja_kills_ninja() -> void:
	begin("victory: Deadly Strike (-3) when a Ninja defeats a Ninja of the same team (flips the winner)")
	# p1 Shogun honor 3 (x1=3), p2 Samurai honor 3 (x2=6) => SS 9; p1/p2 already at 0 Resilience.
	# p3 Ninja 3* honor 4 (x2=8), p4 Ninja 1* honor 2 -> 1 on defeat (x1=1) => Ninja base 9, penalty 3 -> 6.
	# Without the penalty it would be a 9:9 tie, which the Ninja would win by tie-break.
	var st = _prep(4, ROLES_4, [3, 3, 4, 2])
	H.set_hand(st, 1, ["armor"])
	H.set_hand(st, 2, ["armor"])
	H.set_hand(st, 3, ["bo"])      # attacker (Ninja)
	H.set_hand(st, 4, ["armor"])   # target (Ninja), no Parry
	st.players[1].resilience = 0
	st.players[2].resilience = 0
	st.players[4].resilience = 1
	H.make_active(st, 3)
	var res: Dictionary = H.act(st, 3, {"type": "play_card", "card_uid": H.hand_uid(st, 3, "bo"), "target_id": 4})
	ok(res, "Ninja defeats his Ninja teammate; only the attacker remains with Resilience > 0")
	eq(st.status, Enums.STATUS_FINISHED, "game finished")
	eq(str(st.result.get("reason", "")), Enums.REASON_VICTORY_OF_HONOR, "Victory of Honor (ally defeat, not Swordmaster)")
	eq(st.final_defeat, {"defeated_id": 4, "by_id": 3}, "final_defeat recorded")
	eq(st.result["swordmaster_player_id"], null, "no swordmaster id")
	eq(st.players[4].honor, 1, "defeated Ninja 2 -> 1")
	eq(st.players[3].honor, 5, "attacking Ninja 4 -> 5")
	var d: Dictionary = st.result["deadly_strike"]
	eq(bool(d.get("applied", false)), true, "deadly strike applied")
	eq(str(d.get("team", "")), Enums.TEAM_NINJA, "deadly strike team = ninja")
	eq(int(d.get("defeated_id", -1)), 4, "defeated_id 4")
	eq(int(d.get("by_id", -1)), 3, "by_id 3")
	var ss: Dictionary = _team_row(st.result, Enums.TEAM_SHOGUN_SAMURAI)
	var nj: Dictionary = _team_row(st.result, Enums.TEAM_NINJA)
	eq(int(ss["base_score"]), 9, "SS base 3 + 6 = 9")
	eq(int(ss["penalty"]), 0, "SS penalty 0")
	eq(int(ss["score"]), 9, "SS score 9")
	# p3 5x2=10 + p4 1x1=1 => base 11, penalty 3 -> 8
	eq(int(nj["base_score"]), 11, "Ninja base 10 + 1 = 11")
	eq(int(nj["penalty"]), 3, "Ninja penalty 3")
	eq(int(nj["score"]), 8, "Ninja score 11 - 3 = 8")
	eq(str(st.result["winner_team"]), Enums.TEAM_SHOGUN_SAMURAI, "SS wins 9 vs 8 because of the penalty")
	eq(st.result["winner_player_ids"], [1, 2], "winner ids [1,2]")
	eq(H.event_types(res["events"]).back(), Events.GAME_FINISHED, "game_finished is the last event")


func test_no_deadly_strike_different_teams() -> void:
	begin("victory: no Deadly Strike when the defeated player and the defeater are on different teams")
	var st = _prep(4, ROLES_4, [5, 3, 3, 1])
	H.set_hand(st, 1, ["armor"])
	H.set_hand(st, 2, ["kusarigama"])  # Samurai; p4 is 2 seats away -> difficulty 2
	H.set_hand(st, 3, ["armor"])
	H.set_hand(st, 4, ["armor"])   # Ninja with honor 1 (no Parry)
	st.players[4].resilience = 1
	H.make_active(st, 2)
	var res: Dictionary = H.act(st, 2, {"type": "play_card", "card_uid": H.hand_uid(st, 2, "kusarigama"), "target_id": 4})
	ok(res, "Samurai defeats a Ninja")
	eq(st.status, Enums.STATUS_FINISHED, "game finished")
	eq(str(st.result.get("reason", "")), Enums.REASON_VICTORY_OF_HONOR, "Victory of Honor (Ninja honor 1 -> 0)")
	eq(st.final_defeat, {"defeated_id": 4, "by_id": 2}, "final_defeat recorded")
	eq(st.players[4].honor, 0, "Ninja honor 1 -> 0")
	eq(st.players[2].honor, 4, "Samurai honor 3 -> 4")
	eq(st.result["deadly_strike"], _no_deadly(), "deadly_strike not applied across teams")
	var ss: Dictionary = _team_row(st.result, Enums.TEAM_SHOGUN_SAMURAI)
	var nj: Dictionary = _team_row(st.result, Enums.TEAM_NINJA)
	eq(int(ss["penalty"]), 0, "SS penalty 0")
	eq(int(ss["base_score"]), 5 + 4 * 2, "SS base score 5 + 8 = 13")
	eq(int(ss["score"]), 13, "SS score 13")
	eq(int(nj["score"]), 3 * 2 + 0, "Ninja score 6")
	eq(str(st.result["winner_team"]), Enums.TEAM_SHOGUN_SAMURAI, "SS wins")
	eq(st.result["winner_player_ids"], [1, 2], "winner ids [1,2]")


func test_deadly_strike_not_applied_directly() -> void:
	begin("victory: Deadly Strike guard cases (same player / unknown ids / unknown team)")
	var st = _prep(4, ROLES_4, [3, 3, 3, 3])
	# Same player id as defeated and defeater -> not applied
	st.final_defeat = {"defeated_id": 1, "by_id": 1}
	var res: Dictionary = VictorySystem.build_result(st, Enums.REASON_VICTORY_OF_HONOR)
	eq(res["deadly_strike"], _no_deadly(), "same player: no deadly strike")
	eq(int(_team_row(res, Enums.TEAM_SHOGUN_SAMURAI)["penalty"]), 0, "same player: no penalty")
	# Unknown ids -> not applied
	st.final_defeat = {"defeated_id": 99, "by_id": 1}
	res = VictorySystem.build_result(st, Enums.REASON_VICTORY_OF_HONOR)
	eq(res["deadly_strike"], _no_deadly(), "unknown defeated id: no deadly strike")
	st.final_defeat = {"defeated_id": 1, "by_id": 99}
	res = VictorySystem.build_result(st, Enums.REASON_VICTORY_OF_HONOR)
	eq(res["deadly_strike"], _no_deadly(), "unknown defeater id: no deadly strike")
	# Different teams -> not applied
	st.final_defeat = {"defeated_id": 3, "by_id": 1}
	res = VictorySystem.build_result(st, Enums.REASON_VICTORY_OF_HONOR)
	eq(res["deadly_strike"], _no_deadly(), "different teams: no deadly strike")
	# Ally -> applied even if the "reason" is not victory_of_honor (computed from final_defeat)
	st.final_defeat = {"defeated_id": 2, "by_id": 1}
	res = VictorySystem.build_result(st, Enums.REASON_VICTORY_OF_SWORDMASTER)
	eq(bool(res["deadly_strike"].get("applied", false)), true, "allies: applied")
	eq(str(res["deadly_strike"].get("team", "")), Enums.TEAM_SHOGUN_SAMURAI, "allies: team shogun_samurai")
	eq(int(_team_row(res, Enums.TEAM_SHOGUN_SAMURAI)["penalty"]), 3, "allies: penalty 3")
	eq(res["deadly_strike"], {"applied": true, "team": Enums.TEAM_SHOGUN_SAMURAI, "defeated_id": 2, "by_id": 1}, "full deadly dict")


func test_reshuffle_end_no_deadly_strike() -> void:
	begin("victory: reshuffle ending (0 Honor) has no final defeat and no Deadly Strike")
	# 4p: p2 (Samurai) is Ieyasu; deck empty, discard has 1 card; p4 honor 1.
	var st = _prep(4, ROLES_4, [5, 3, 3, 1], ["", Enums.CHAR_IEYASU, "", ""])
	H.set_hand(st, 1, ["armor"])
	H.set_hand(st, 2, ["armor"])
	H.set_hand(st, 3, ["armor"])
	H.set_hand(st, 4, ["armor"])
	H.discard_card(st, "parry")
	st.deck.cards.clear()
	H.make_active(st, 1)
	var res: Dictionary = H.act(st, 1, {"type": "end_turn"})
	ok(res, "turn passes to Ieyasu; the draw pauses on his choice")
	eq(st.status, Enums.STATUS_IN_PROGRESS, "game still in progress before the draw")
	eq(str(st.pending.get("type", "")), Enums.PENDING_IEYASU_DRAW, "pending ieyasu_draw")
	eq(int(st.pending.get("actor_id", -1)), 2, "Ieyasu chooses")
	res = H.act(st, 2, {"type": "respond", "decision": Enums.DECISION_DRAW_DECK})
	ok(res, "Ieyasu draws from the deck: the empty deck reshuffles and the game ends")
	eq(st.status, Enums.STATUS_FINISHED, "game finished")
	eq(st.final_defeat, {}, "final_defeat is empty")
	eq(str(st.result.get("reason", "")), Enums.REASON_VICTORY_OF_HONOR, "Victory of Honor")
	eq(st.result["deadly_strike"], _no_deadly(), "no deadly strike on reshuffle")
	for team_row in st.result["teams"]:
		eq(int(team_row["penalty"]), 0, "no penalty for %s" % str(team_row["team"]))
	# Honors after reshuffle: p1 5->4, p2 3->2, p3 3->2, p4 1->0 (game ends)
	eq(st.players[1].honor, 4, "p1 5 -> 4")
	eq(st.players[2].honor, 2, "p2 3 -> 2")
	eq(st.players[3].honor, 2, "p3 3 -> 2")
	eq(st.players[4].honor, 0, "p4 1 -> 0")
	# SS: 4 + 2*2 = 8; Ninja: 2*2 + 0 = 4 -> SS wins
	eq(int(_team_row(st.result, Enums.TEAM_SHOGUN_SAMURAI)["score"]), 8, "SS 8")
	eq(int(_team_row(st.result, Enums.TEAM_NINJA)["score"]), 4, "Ninja 4")
	eq(str(st.result["winner_team"]), Enums.TEAM_SHOGUN_SAMURAI, "SS wins")
	eq(st.result["swordmaster_player_id"], null, "no swordmaster")
	eq(GameEngine.get_pending_options(st, 2), [], "no pending options after reshuffle end")


# =====================================================================================
# SWORDMASTER
# =====================================================================================

func test_swordmaster_cross_team() -> void:
	begin("victory: Swordmaster awarded to the only survivor when the defeated player is an opponent")
	# p1 Shogun (honor 5), p2 Samurai (honor 3), p3 Ninja 3*, p4 Ninja 1*
	# p1 and p4 are already defeated; p2 defeats p4? No: p3 defeats p2 while p1, p4 are at 0 Resilience.
	var st = _prep(4, ROLES_4, [5, 3, 3, 3])
	H.set_hand(st, 1, ["armor"])
	H.set_hand(st, 2, ["armor"])
	H.set_hand(st, 3, ["bo"])      # p3 Ninja attacks p2 (adjacent counter-clockwise)
	H.set_hand(st, 4, ["armor"])
	st.players[1].resilience = 0
	st.players[2].resilience = 1
	st.players[4].resilience = 0
	H.make_active(st, 3)
	var res: Dictionary = H.act(st, 3, {"type": "play_card", "card_uid": H.hand_uid(st, 3, "bo"), "target_id": 2})
	ok(res, "Ninja defeats the Samurai; only the Ninja remains")
	eq(st.status, Enums.STATUS_FINISHED, "game finished")
	eq(str(st.result.get("reason", "")), Enums.REASON_VICTORY_OF_SWORDMASTER, "reason victory_of_swordmaster")
	eq(st.final_defeat, {}, "no final_defeat for Swordmaster")
	eq(st.result["deadly_strike"], _no_deadly(), "no deadly strike")
	check(st.result["swordmaster_player_id"] != null, "swordmaster_player_id is set")
	eq(int(st.result["swordmaster_player_id"]), 3, "swordmaster_player_id = 3")
	eq(str(st.result["winner_team"]), Enums.TEAM_NINJA, "winner_team = ninja")
	eq(st.result["winner_player_ids"], [3, 4], "all Ninja members win, including the defeated p4")
	eq(bool(_player_row(st.result, 3)["is_winner"]), true, "p3 is_winner")
	eq(bool(_player_row(st.result, 4)["is_winner"]), true, "p4 is_winner")
	eq(bool(_player_row(st.result, 1)["is_winner"]), false, "p1 not winner")
	eq(bool(_player_row(st.result, 2)["is_winner"]), false, "p2 not winner")
	# Scores still computed normally: p2 3->2 honor (x2=4), p3 3->4 (x2=8), p4 0; p1 5
	var ss: Dictionary = _team_row(st.result, Enums.TEAM_SHOGUN_SAMURAI)
	var nj: Dictionary = _team_row(st.result, Enums.TEAM_NINJA)
	eq(st.players[2].honor, 2, "defeated Samurai 3 -> 2")
	eq(st.players[3].honor, 4, "Ninja gets +1 Honor 3 -> 4")
	eq(int(ss["base_score"]), 5 + 2 * 2, "SS base 9")
	eq(int(nj["base_score"]), 4 * 2 + 3, "Ninja base 8 + 3 (defeated p4 keeps honor 3) = 11")
	eq(int(nj["penalty"]), 0, "no penalty")
	eq(str(res["events"][res["events"].size() - 1].get("type", "")), Events.GAME_FINISHED, "game_finished last")
	eq(str(H.find_event(res["events"], Events.GAME_FINISHED).get("reason", "")), Enums.REASON_VICTORY_OF_SWORDMASTER, "event reason")

	# 5p: the Ronin is the only survivor after defeating a Ninja -> Ronin team (himself) wins by Swordmaster
	var st5 = _prep(5, ROLES_5, [5, 3, 3, 3, 3])
	H.set_hand(st5, 1, ["armor"])
	H.set_hand(st5, 2, ["armor"])
	H.set_hand(st5, 3, ["armor"])
	H.set_hand(st5, 4, ["armor"])   # Ninja 1*, no Parry
	H.set_hand(st5, 5, ["bo"])      # Ronin attacks
	st5.players[1].resilience = 0
	st5.players[2].resilience = 0
	st5.players[3].resilience = 0
	st5.players[4].resilience = 1
	H.make_active(st5, 5)
	var res5: Dictionary = H.act(st5, 5, {"type": "play_card", "card_uid": H.hand_uid(st5, 5, "bo"), "target_id": 4})
	ok(res5, "Ronin defeats the last other survivor")
	eq(st5.status, Enums.STATUS_FINISHED, "5p game finished")
	eq(str(st5.result.get("reason", "")), Enums.REASON_VICTORY_OF_SWORDMASTER, "5p reason victory_of_swordmaster")
	eq(int(st5.result.get("swordmaster_player_id", -1)), 5, "swordmaster_player_id = 5 (Ronin)")
	eq(str(st5.result.get("winner_team", "")), Enums.TEAM_RONIN, "Ronin team wins")
	eq(st5.result["winner_player_ids"], [5], "winner ids [5]")
	eq(st5.result["deadly_strike"], _no_deadly(), "no deadly strike")
	eq(st5.players[5].honor, 4, "Ronin 3 -> 4")
	eq(st5.players[4].honor, 2, "defeated Ninja 3 -> 2")
	# Ronin x2 in 5p: 4*2 = 8; SS: 0 + 0; Ninja: p3 3 + p4 2 = 5
	eq(int(_team_row(st5.result, Enums.TEAM_RONIN)["score"]), 8, "Ronin score 8")
	eq(int(_team_row(st5.result, Enums.TEAM_NINJA)["score"]), 5, "Ninja score 5")
	eq(st5.result["winner_player_ids"], [5], "winner ids [5] (checked against score)")


## 2-player admin test match (docs/game-rules.md §2.1, §10.4 [И]): a duel also ends by Swordmaster.
func test_two_player_swordmaster() -> void:
	begin("victory: Swordmaster in a 2-player admin test match (Shogun + Ninja duel)")
	# p1 Shogun (honor 5), p2 Ninja 2* (honor 3). p1 has 1 Resilience left; p2 defeats p1.
	var st2 = _prep(2, [Enums.ROLE_SHOGUN, [Enums.ROLE_NINJA, 2]], [5, 3])
	H.set_hand(st2, 1, ["armor"])
	H.set_hand(st2, 2, ["bo"])
	st2.players[1].resilience = 1
	H.make_active(st2, 2)
	var res2: Dictionary = H.act(st2, 2, {"type": "play_card", "card_uid": H.hand_uid(st2, 2, "bo"), "target_id": 1})
	ok(res2, "2p: Ninja defeats the Shogun")
	eq(st2.status, Enums.STATUS_FINISHED, "2p game finished")
	eq(str(st2.result.get("reason", "")), Enums.REASON_VICTORY_OF_SWORDMASTER, "2p reason victory_of_swordmaster")
	check(st2.result["swordmaster_player_id"] != null, "2p swordmaster_player_id is set")
	eq(int(st2.result["swordmaster_player_id"]), 2, "2p swordmaster_player_id = 2")
	eq(str(st2.result["winner_team"]), Enums.TEAM_NINJA, "2p winner_team = ninja")
	eq(st2.result["winner_player_ids"], [2], "2p winner ids [2]")
	eq(st2.result["deadly_strike"], _no_deadly(), "2p no deadly strike (different teams)")
	eq(st2.players[1].honor, 4, "2p defeated Shogun 5 -> 4")
	eq(st2.players[2].honor, 4, "2p Ninja 3 -> 4")
	eq(bool(_player_row(st2.result, 2)["is_winner"]), true, "2p Ninja is winner")
	eq(bool(_player_row(st2.result, 1)["is_winner"]), false, "2p Shogun is not winner")
	eq(str(H.find_event(res2["events"], Events.GAME_FINISHED).get("reason", "")), Enums.REASON_VICTORY_OF_SWORDMASTER, "2p game_finished reason")


func test_swordmaster_ally_not_awarded() -> void:
	begin("victory: defeating the last opponent ally is not Swordmaster -> Victory of Honor + Deadly Strike")
	# 4p: only p1 (Shogun) and p2 (Samurai) remain with Resilience > 0; p2 defeats p1.
	var st = _prep(4, ROLES_4, [5, 3, 2, 1])
	H.set_hand(st, 1, ["armor"])   # p1 no Parry; honor 5 (>1 so no honor-priority)
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 3, ["armor"])
	H.set_hand(st, 4, ["armor"])
	st.players[1].resilience = 1
	st.players[3].resilience = 0
	st.players[4].resilience = 0
	H.make_active(st, 2)
	var res: Dictionary = H.act(st, 2, {"type": "play_card", "card_uid": H.hand_uid(st, 2, "bo"), "target_id": 1})
	ok(res, "Samurai defeats the Shogun; the Samurai is the only survivor")
	eq(st.status, Enums.STATUS_FINISHED, "game finished")
	eq(str(st.result.get("reason", "")), Enums.REASON_VICTORY_OF_HONOR, "Victory of Honor instead of Swordmaster")
	eq(st.final_defeat, {"defeated_id": 1, "by_id": 2}, "final_defeat recorded")
	eq(st.result["swordmaster_player_id"], null, "no swordmaster id")
	var d: Dictionary = st.result["deadly_strike"]
	eq(bool(d.get("applied", false)), true, "deadly strike applied")
	eq(str(d.get("team", "")), Enums.TEAM_SHOGUN_SAMURAI, "team shogun_samurai")
	eq(int(d.get("defeated_id", -1)), 1, "defeated_id 1")
	eq(int(d.get("by_id", -1)), 2, "by_id 2")
	eq(st.players[1].honor, 4, "Shogun 5 -> 4")
	eq(st.players[2].honor, 4, "Samurai 3 -> 4 (+1 for defeat)")
	var ss: Dictionary = _team_row(st.result, Enums.TEAM_SHOGUN_SAMURAI)
	var nj: Dictionary = _team_row(st.result, Enums.TEAM_NINJA)
	# SS: p1 4x1 + p2 4x2 = 12; -3 = 9. Ninja: p3 2x2=4 + p4 1x1=1 = 5
	eq(int(ss["base_score"]), 12, "SS base 12")
	eq(int(ss["penalty"]), 3, "SS penalty 3")
	eq(int(ss["score"]), 9, "SS score 9")
	eq(int(nj["score"]), 5, "Ninja score 5")
	eq(str(st.result["winner_team"]), Enums.TEAM_SHOGUN_SAMURAI, "SS still wins 9 vs 5")
	eq(st.result["winner_player_ids"], [1, 2], "winner ids [1,2]")
	eq(str(H.find_event(res["events"], Events.GAME_FINISHED).get("reason", "")), Enums.REASON_VICTORY_OF_HONOR, "event reason")


func test_honor_priority_over_swordmaster() -> void:
	begin("victory: Victory of Honor (0 Honor) has priority over Swordmaster and over ally rule")
	# 4p: only p1 (Shogun, honor 1) and p2 (Samurai) survive; p2 defeats p1.
	var st = _prep(4, ROLES_4, [1, 3, 2, 1])
	H.set_hand(st, 1, ["armor"])
	H.set_hand(st, 2, ["bo"])
	H.set_hand(st, 3, ["armor"])
	H.set_hand(st, 4, ["armor"])
	st.players[1].resilience = 1
	st.players[3].resilience = 0
	st.players[4].resilience = 0
	H.make_active(st, 2)
	var res: Dictionary = H.act(st, 2, {"type": "play_card", "card_uid": H.hand_uid(st, 2, "bo"), "target_id": 1})
	ok(res, "Samurai defeats the Shogun at 1 Honor")
	eq(st.players[1].honor, 0, "Shogun honor 1 -> 0")
	eq(str(st.result.get("reason", "")), Enums.REASON_VICTORY_OF_HONOR, "Victory of Honor (priority over Swordmaster/ally)")
	eq(st.final_defeat, {"defeated_id": 1, "by_id": 2}, "final_defeat recorded")
	eq(st.result["swordmaster_player_id"], null, "no swordmaster id")
	var d: Dictionary = st.result["deadly_strike"]
	eq(bool(d.get("applied", false)), true, "deadly strike still applies (allies)")
	eq(str(d.get("team", "")), Enums.TEAM_SHOGUN_SAMURAI, "deadly team SS")
	# SS: p1 0 + p2 4x2=8 -> 8 - 3 = 5; Ninja: p3 2x2=4 + p4 1=1 -> 5
	# Tie at 5 -> Ninja wins by tie-break!
	var ss: Dictionary = _team_row(st.result, Enums.TEAM_SHOGUN_SAMURAI)
	var nj: Dictionary = _team_row(st.result, Enums.TEAM_NINJA)
	eq(int(ss["score"]), 5, "SS 8 - 3 = 5")
	eq(int(nj["score"]), 5, "Ninja 4 + 1 = 5")
	eq(str(st.result["winner_team"]), Enums.TEAM_NINJA, "tie at 5 -> Ninja")
	eq(st.result["winner_player_ids"], [3, 4], "winner ids [3,4]")

	# 4p: opposite teams, p3 Ninja (honor 1) defeats p2 Shogun... use p3 Ninja defeats p2 Samurai (honor 1):
	# both conditions would trigger Swordmaster (only p3 survives) and Victory of Honor (p2 honor 0).
	var st2 = _prep(4, ROLES_4, [5, 1, 3, 3])
	H.set_hand(st2, 1, ["armor"])
	H.set_hand(st2, 2, ["armor"])
	H.set_hand(st2, 3, ["bo"])
	H.set_hand(st2, 4, ["armor"])
	st2.players[1].resilience = 0
	st2.players[2].resilience = 1
	st2.players[4].resilience = 0
	H.make_active(st2, 3)
	res = H.act(st2, 3, {"type": "play_card", "card_uid": H.hand_uid(st2, 3, "bo"), "target_id": 2})
	ok(res, "Ninja defeats the Samurai at 1 Honor")
	eq(str(st2.result.get("reason", "")), Enums.REASON_VICTORY_OF_HONOR, "Victory of Honor has priority over Swordmaster")
	eq(st2.result["swordmaster_player_id"], null, "swordmaster_player_id null on Victory of Honor")
	eq(st2.final_defeat, {"defeated_id": 2, "by_id": 3}, "final_defeat recorded")
	eq(st2.result["deadly_strike"], _no_deadly(), "no deadly strike across teams")
	# SS: p1 5 + p2 0 = 5; Ninja: p3 4x2=8 + p4 3=3 -> 11 -> Ninja
	eq(str(st2.result["winner_team"]), Enums.TEAM_NINJA, "Ninja wins")
	eq(st2.result["winner_player_ids"], [3, 4], "winner ids [3,4]")


func test_three_player_no_swordmaster() -> void:
	begin("victory: no Swordmaster in 3-player games; game ends by Honor")
	# 3p: p1 Shogun (honor 6), p2 Ninja 3* (honor 3), p3 Ninja 1* (honor 3)
	var st = _prep(3, ROLES_3, [6, 3, 3])
	H.set_hand(st, 1, ["bo", "bo"])    # 3p Shogun may play 2 Weapons per turn
	H.set_hand(st, 2, ["armor"])
	H.set_hand(st, 3, ["armor"])
	st.players[2].resilience = 1
	st.players[3].resilience = 1
	H.make_active(st, 1)
	var res: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	ok(res, "Shogun defeats the first Ninja")
	eq(st.players[2].resilience, 0, "Ninja 1 defeated")
	eq(st.players[2].honor, 2, "defeated Ninja 3 -> 2")
	eq(st.players[1].honor, 7, "Shogun 6 -> 7")
	eq(st.status, Enums.STATUS_IN_PROGRESS, "game continues: no Swordmaster in 3p")
	eq(st.result, {}, "no result yet")
	eq(st.players[3].resilience, 1, "second Ninja still alive")
	# Second Weapon is allowed for the 3p Shogun (limit 2); defeat the second Ninja too -> still no Swordmaster
	res = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 3})
	ok(res, "Shogun defeats the second Ninja with the second Weapon")
	eq(st.players[3].resilience, 0, "Ninja 2 defeated")
	eq(st.players[3].honor, 2, "second Ninja 3 -> 2")
	eq(st.players[1].honor, 8, "Shogun 7 -> 8")
	eq(st.status, Enums.STATUS_IN_PROGRESS, "still no Swordmaster: game continues with only the Shogun standing")
	eq(st.result, {}, "no result yet (3p)")
	eq(GameEngine.get_pending_options(st, 1), [], "Shogun has no pending options")
	# A third Weapon is not allowed (weapons_limit = 2 for the 3p Shogun)
	H.give_card(st, 1, "bo")
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var third: Dictionary = H.act(st, 1, {"type": "play_card", "card_uid": H.hand_uid(st, 1, "bo"), "target_id": 2})
	fail(third, NP.ERR_WEAPON_LIMIT_REACHED, "third Weapon rejected (3p Shogun limit is 2)")
	eq(H.fingerprint(st), fp, "rejected third Weapon did not mutate")
	eq(st.revision, rev, "rejected third Weapon did not bump revision")

	# Now end via Victory of Honor: the last Ninja has 1 Honor
	var st2 = _prep(3, ROLES_3, [6, 3, 1])
	H.set_hand(st2, 1, ["bo", "bo"])
	H.set_hand(st2, 2, ["armor"])
	H.set_hand(st2, 3, ["armor"])
	st2.players[2].resilience = 0
	st2.players[3].resilience = 1
	H.make_active(st2, 1)
	res = H.act(st2, 1, {"type": "play_card", "card_uid": H.hand_uid(st2, 1, "bo"), "target_id": 3})
	ok(res, "Shogun defeats the last Ninja who has 1 Honor")
	eq(st2.status, Enums.STATUS_FINISHED, "game finished by Victory of Honor")
	eq(str(st2.result.get("reason", "")), Enums.REASON_VICTORY_OF_HONOR, "reason victory_of_honor")
	eq(st2.result["swordmaster_player_id"], null, "no swordmaster in 3p even with one survivor")
	eq(st2.final_defeat, {"defeated_id": 3, "by_id": 1}, "final_defeat recorded")
	# Deadly Strike: Shogun/Samurai team vs Ninja -> different teams -> not applied
	eq(st2.result["deadly_strike"], _no_deadly(), "no deadly strike (Shogun vs Ninja)")
	# SS: Shogun 6+1=7 x2 = 14; Ninja: p2 3 x1=3 + p3 0 = 3 -> Shogun wins
	eq(int(_team_row(st2.result, Enums.TEAM_SHOGUN_SAMURAI)["score"]), 14, "3p Shogun 7x2 = 14")
	eq(int(_team_row(st2.result, Enums.TEAM_NINJA)["score"]), 3, "Ninja 3 + 0 = 3")
	eq(str(st2.result["winner_team"]), Enums.TEAM_SHOGUN_SAMURAI, "Shogun team wins")
	eq(st2.result["winner_player_ids"], [1], "winner ids [1]")

	# 3p Swordmaster-like state where a Ninja kills the Shogun and the other Ninja is defeated: still in progress
	var st3 = _prep(3, ROLES_3, [6, 3, 3])
	H.set_hand(st3, 1, ["armor"])
	H.set_hand(st3, 2, ["bo"])
	H.set_hand(st3, 3, ["armor"])
	st3.players[1].resilience = 1
	st3.players[3].resilience = 0
	H.make_active(st3, 2)
	res = H.act(st3, 2, {"type": "play_card", "card_uid": H.hand_uid(st3, 2, "bo"), "target_id": 1})
	ok(res, "Ninja defeats the Shogun; only the Ninja remains with Resilience > 0")
	eq(st3.players[1].resilience, 0, "Shogun defeated")
	eq(st3.players[2].honor, 4, "Ninja 3 -> 4")
	eq(st3.players[1].honor, 5, "Shogun 6 -> 5")
	eq(st3.status, Enums.STATUS_IN_PROGRESS, "no Swordmaster in 3p: game continues")
	eq(st3.result, {}, "no result")
	# The defeated Shogun still gets his turn and recovers, then the game goes on
	H.set_hand(st3, 2, ["armor"])
	var end_res: Dictionary = H.act(st3, 2, {"type": "end_turn"})
	ok(end_res, "Ninja ends his turn")
	eq(st3.turn.active_player_id, 3, "next seat is the (defeated) p3 Ninja")
	# p3 recovers, draws, then passes to p1 Shogun
	H.set_hand(st3, 3, [])
	end_res = H.act(st3, 3, {"type": "end_turn"})
	if st3.turn.phase == Enums.PHASE_DISCARD:
		end_res = H.act(st3, 3, {"type": "end_turn"})
	ok(end_res, "p3 Ninja passes")
	eq(st3.turn.active_player_id, 1, "turn reaches the defeated Shogun")
	eq(st3.players[1].resilience, 5, "defeated Shogun recovered to full 5 Resilience")
	eq(st3.status, Enums.STATUS_IN_PROGRESS, "game still in progress after recovery")


func test_actions_rejected_after_game_over() -> void:
	begin("victory: every action is rejected with GAME_OVER after the game has finished")
	# 4p: Samurai defeats the Shogun at 1 Honor -> finished
	var st = _prep(4, ROLES_4, [1, 3, 3, 3])
	H.set_hand(st, 1, ["armor"])
	H.set_hand(st, 2, ["bo", "bo"])
	H.set_hand(st, 3, ["battle_cry"])
	H.set_hand(st, 4, ["parry"])
	st.players[1].resilience = 1
	H.make_active(st, 2)
	var res: Dictionary = H.act(st, 2, {"type": "play_card", "card_uid": H.hand_uid(st, 2, "bo"), "target_id": 1})
	ok(res, "game finished")
	eq(st.status, Enums.STATUS_FINISHED, "status finished")
	check(not st.result.is_empty(), "result present")
	eq(st.pending, {}, "no pending after finish")
	var fp: String = H.fingerprint(st)
	var rev: int = st.revision
	var finished_result: String = JSON.stringify(st.result)
	# Various actions from every player are rejected and do not mutate anything
	var attempts: Array = [
		[2, {"type": "play_card", "card_uid": H.hand_uid(st, 2, "bo"), "target_id": 3}],
		[2, {"type": "end_turn"}],
		[2, {"type": "discard_card", "card_uid": H.hand_uid(st, 2, "bo")}],
		[2, {"type": "use_ability", "ability": Enums.ABILITY_NOBUNAGA_DRAW}],
		[2, {"type": "respond", "decision": Enums.DECISION_TAKE_WOUND}],
		[3, {"type": "play_card", "card_uid": H.hand_uid(st, 3, "battle_cry")}],
		[3, {"type": "respond", "decision": Enums.DECISION_PARRY, "card_uid": H.hand_uid(st, 4, "parry")}],
		[1, {"type": "end_turn"}],
		[4, {"type": "discard_card", "card_uid": H.hand_uid(st, 4, "parry")}],
		[2, {"type": "bogus_action"}],
		[2, "not a dictionary"],
	]
	for attempt in attempts:
		var pid: int = int(attempt[0])
		var out: Dictionary = H.act(st, pid, attempt[1])
		fail(out, NP.ERR_GAME_OVER, "action rejected after finish: %s" % str(attempt[1]).substr(0, 60))
		eq(H.fingerprint(st), fp, "rejected action did not mutate")
		eq(st.revision, rev, "rejected action did not bump revision")
		eq(JSON.stringify(st.result), finished_result, "result unchanged")
	# Unknown player id still reports INVALID_TARGET first
	var unknown: Dictionary = H.act(st, 99, {"type": "end_turn"})
	fail(unknown, NP.ERR_INVALID_TARGET, "unknown player rejected")
	eq(H.fingerprint(st), fp, "unknown player did not mutate")
	eq(st.revision, rev, "unknown player did not bump revision")
	# No pending options for anybody
	for pid in [1, 2, 3, 4]:
		eq(GameEngine.get_pending_options(st, pid), [], "no pending options for %d after finish" % pid)
	# No extra game_finished event is emitted on rejected actions
	eq(H.count_events(res["events"], Events.GAME_FINISHED), 1, "exactly one game_finished")
