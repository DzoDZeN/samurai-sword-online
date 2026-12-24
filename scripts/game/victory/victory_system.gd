extends RefCounted
## Victory scoring and Result construction (docs/game-rules.md §10, docs/network-protocol.md §5.4).

const Enums = preload("res://scripts/shared/enums/game_enums.gd")
const CardCatalog = preload("res://scripts/game/core/card_catalog.gd")
const GameRules = preload("res://scripts/game/rules/game_rules.gd")

const DEADLY_STRIKE_PENALTY := 3


## Builds Result for the finished state. Expects state.final_defeat to be set (or {}).
## Result: {reason, winner_team, winner_player_ids, swordmaster_player_id, deadly_strike, teams, players}
static func build_result(state, reason: String) -> Dictionary:
	var top_stars: int = GameRules.top_ninja_stars(state)
	var team_members: Dictionary = {"shogun_samurai": [], "ninja": [], "ronin": []}

	for pid in state.seat_order:
		var p = state.players[pid]
		var mult: int = CardCatalog.multiplier(p.role, state.player_count, p.ninja_stars, top_stars)
		var daimyo_count := 0
		if p.role != Enums.ROLE_RONIN:
			for uid in p.hand:
				if state.card_def(int(uid)) == "daimyo":
					daimyo_count += 1
		var honor_score: int = int(p.honor) * mult
		var total: int = honor_score + daimyo_count
		var character_name: String = str(CardCatalog.get_character(p.character).get("name", p.character))
		var entry: Dictionary = {
			"player_id": int(p.player_id),
			"name": str(p.name),
			"role": str(p.role),
			"team": str(p.team),
			"ninja_stars": int(p.ninja_stars) if p.role == Enums.ROLE_NINJA else 0,
			"character": str(p.character),
			"character_name": character_name,
			"honor": int(p.honor),
			"multiplier": mult,
			"honor_score": honor_score,
			"daimyo_bonus": daimyo_count,
			"total": total,
			"resilience": int(p.resilience),
			"max_resilience": int(p.max_resilience),
		}
		var team_key: String = str(p.team)
		if not team_members.has(team_key):
			team_members[team_key] = []
		team_members[team_key].append(entry)

	# Deadly Strike: the game ended because a player was defeated by a teammate.
	var deadly: Dictionary = {"applied": false, "team": "", "defeated_id": -1, "by_id": -1}
	var penalty_by_team: Dictionary = {}
	if not state.final_defeat.is_empty():
		var def_id: int = int(state.final_defeat.get("defeated_id", -1))
		var by_id: int = int(state.final_defeat.get("by_id", -1))
		var defeated: Variant = state.get_player(def_id)
		var by_player: Variant = state.get_player(by_id)
		if defeated != null and by_player != null and def_id != by_id and defeated.team == by_player.team:
			deadly = {"applied": true, "team": str(defeated.team), "defeated_id": def_id, "by_id": by_id}
			penalty_by_team[str(defeated.team)] = DEADLY_STRIKE_PENALTY

	var teams_out: Array = []
	var score_by_team: Dictionary = {}
	var best_team := ""
	for team_id in CardCatalog.TEAM_ORDER:
		var members: Array = team_members.get(team_id, [])
		var base_score := 0
		for member in members:
			base_score += int(member["total"])
		var penalty: int = int(penalty_by_team.get(team_id, 0))
		var score: int = base_score - penalty
		score_by_team[team_id] = score
		teams_out.append({
			"team": team_id,
			"base_score": base_score,
			"penalty": penalty,
			"score": score,
			"members": members,
		})
		if not members.is_empty():
			if best_team == "" or _is_better(team_id, score, best_team, int(score_by_team[best_team])):
				best_team = team_id

	var winner_team: String = best_team
	var swordmaster_id: Variant = null
	if reason == Enums.REASON_VICTORY_OF_SWORDMASTER:
		var alive: Array = GameRules.survivors(state)
		if alive.size() == 1:
			var survivor_id: int = int(alive[0])
			swordmaster_id = survivor_id
			winner_team = str(state.players[survivor_id].team)

	var players_out: Array = []
	var winner_ids: Array = []
	for team_id in CardCatalog.TEAM_ORDER:
		for member in team_members.get(team_id, []):
			var is_winner: bool = str(member["team"]) == winner_team
			var flat: Dictionary = member.duplicate(true)
			flat["is_winner"] = is_winner
			players_out.append(flat)
			if is_winner:
				winner_ids.append(int(member["player_id"]))

	return {
		"reason": reason,
		"winner_team": winner_team,
		"winner_player_ids": winner_ids,
		"swordmaster_player_id": swordmaster_id,
		"deadly_strike": deadly,
		"teams": teams_out,
		"players": players_out,
	}


## Higher score wins; on a tie: Ninja > Shogun/Samurai > Ronin (docs/game-rules.md §10.1).
static func _is_better(team_a: String, score_a: int, team_b: String, score_b: int) -> bool:
	if score_a != score_b:
		return score_a > score_b
	return _tie_priority(team_a) > _tie_priority(team_b)


static func _tie_priority(team_id: String) -> int:
	match team_id:
		Enums.TEAM_NINJA:
			return 3
		Enums.TEAM_SHOGUN_SAMURAI:
			return 2
		Enums.TEAM_RONIN:
			return 1
	return 0
