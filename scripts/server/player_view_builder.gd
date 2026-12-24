extends RefCounted
## Builds PlayerGameView dictionaries from GameState (see docs/network-protocol.md §5.2).
## Personal view per viewer: no deck contents/order, no other hands, no unrevealed
## roles/teams/ninja stars, no resume tokens. Hidden data is stripped here only.

const GameEnums = preload("res://scripts/shared/enums/game_enums.gd")
const GameEngine = preload("res://scripts/game/rules/game_engine.gd")
const GameRules = preload("res://scripts/game/rules/game_rules.gd")

const CARD_CATALOG_PATH := "res://scripts/game/core/card_catalog.gd"

static var _catalog_checked := false
static var _catalog: Script = null


## Personal view for viewer_id. connected_by_player overlays live connection state.
static func build_view(state, viewer_id: int, connected_by_player: Dictionary = {}, _owner_id = null) -> Dictionary:
	if state == null:
		return {}
	var viewer = state.players.get(viewer_id, null)
	if viewer == null:
		return {}
	var finished: bool = str(state.status) == GameEnums.STATUS_FINISHED
	var players_out: Array = []
	for pid in state.seat_order:
		var p = state.players.get(int(pid), null)
		if p == null:
			continue
		players_out.append(_build_player_entry(state, p, viewer_id, finished, connected_by_player))
	var you := _build_you(state, viewer, finished)
	return {
		"state_revision": int(state.revision),
		"status": str(state.status),
		"player_count": int(state.player_count),
		"turn_number": int(state.turn.turn_number),
		"active_player_id": int(state.turn.active_player_id),
		"phase": str(state.turn.phase),
		"deck_count": _deck_count(state),
		"discard": _refs_for_uids(state, state.discard),
		"players": players_out,
		"pending": _build_pending(state),
		"you": you,
	}


## Public part of the view (no private "you" section). Useful for logging/tests.
static func build_public_view(state) -> Dictionary:
	if state == null:
		return {}
	return {
		"state_revision": int(state.revision),
		"status": str(state.status),
		"player_count": int(state.player_count),
		"turn_number": int(state.turn.turn_number),
		"active_player_id": int(state.turn.active_player_id),
		"phase": str(state.turn.phase),
		"deck_count": _deck_count(state),
		"discard": _refs_for_uids(state, state.discard),
		"players": build_players_public(state),
		"pending": _build_pending(state),
	}


static func build_players_public(state) -> Array:
	var out: Array = []
	if state == null:
		return out
	var finished: bool = str(state.status) == GameEnums.STATUS_FINISHED
	for pid in state.seat_order:
		var p = state.players.get(int(pid), null)
		if p == null:
			continue
		out.append(_build_player_entry(state, p, 0, finished, {}))
	return out


static func _deck_count(state) -> int:
	if state.deck == null:
		return 0
	return int(state.deck.size())


static func _build_player_entry(state, p, viewer_id: int, finished: bool, connected_by_player: Dictionary) -> Dictionary:
	var pid := int(p.player_id)
	var revealed: bool = finished or str(p.role) == GameEnums.ROLE_SHOGUN
	var is_self: bool = pid == viewer_id
	var team_out: String = str(p.team) if (revealed or is_self) else "hidden"
	var stars_out: int = int(p.ninja_stars) if revealed else 0
	var resilience := int(p.resilience)
	var hand_size: int = p.hand.size()
	return {
		"player_id": pid,
		"name": str(p.name),
		"seat": int(p.seat),
		"connected": bool(connected_by_player.get(pid, bool(p.connected))),
		"role": str(p.role) if revealed else "hidden",
		"role_revealed": revealed,
		"team": team_out,
		"ninja_stars": stars_out,
		"character": str(p.character),
		"character_name": _character_name(str(p.character)),
		"max_resilience": int(p.max_resilience),
		"resilience": resilience,
		"honor": int(p.honor),
		"hand_count": hand_size,
		"in_play": _refs_for_uids(state, p.in_play),
		"is_harmless": resilience <= 0 or hand_size == 0,
		"is_defeated": resilience <= 0,
		"is_active": int(state.turn.active_player_id) == pid,
		"weapons_played": int(p.weapons_played),
		"weapons_limit": int(GameRules.weapons_limit(state, p)),
	}


static func _build_you(state, viewer, finished: bool) -> Dictionary:
	var pid := int(viewer.player_id)
	var viewer_is_active: bool = int(state.turn.active_player_id) == pid
	var pending: Dictionary = state.pending if state.pending != null else {}
	var has_pending: bool = not pending.is_empty()
	var pending_actor: int = int(pending.get("actor_id", 0)) if has_pending else 0
	var phase := str(state.turn.phase)
	var in_progress: bool = not finished
	var can_act := false
	if has_pending:
		can_act = pending_actor == pid
	elif in_progress and viewer_is_active and (phase == GameEnums.PHASE_PLAY or phase == GameEnums.PHASE_DISCARD):
		can_act = true
	var options: Array = []
	if has_pending and pending_actor == pid:
		options = GameEngine.get_pending_options(state, pid)
	return {
		"player_id": pid,
		"seat": int(viewer.seat),
		"role": str(viewer.role),
		"ninja_stars": int(viewer.ninja_stars),
		"team": str(viewer.team),
		"hand": _refs_for_uids(state, viewer.hand),
		"can_act": can_act,
		"weapons_played": int(viewer.weapons_played),
		"weapons_limit": int(GameRules.weapons_limit(state, viewer)),
		"pending_options": options,
	}


static func _build_pending(state):
	var pending: Dictionary = state.pending if state.pending != null else {}
	if pending.is_empty():
		return null
	var ptype := str(pending.get("type", ""))
	var actor_id := int(pending.get("actor_id", 0))
	var ctx: Dictionary = pending.get("ctx", {})
	var public := {}
	match ptype:
		GameEnums.PENDING_PARRY:
			public = {
				"attacker_id": int(ctx.get("attacker_id", 0)),
				"target_id": int(ctx.get("target_id", actor_id)),
				"card": _ref_for_uid(state, int(ctx.get("card_uid", -1))),
				"weapon_damage": int(ctx.get("damage", 0)),
			}
		GameEnums.PENDING_BATTLE_CRY, GameEnums.PENDING_JUJUTSU:
			public = {
				"source_id": int(ctx.get("source_id", 0)),
				"card": _ref_for_uid(state, int(ctx.get("card_uid", -1))),
			}
		GameEnums.PENDING_BUSHIDO:
			public = {
				"player_id": int(ctx.get("player_id", actor_id)),
				"flipped": _ref_for_uid(state, int(ctx.get("flipped_uid", -1)), str(ctx.get("flipped_def", ""))),
				"bushido_uid": int(ctx.get("bushido_uid", -1)),
			}
		GameEnums.PENDING_IEYASU_DRAW:
			public = {
				"player_id": int(ctx.get("player_id", actor_id)),
				"draws": int(ctx.get("draws", 0)),
				"discard_top": _ref_for_uid(state, int(ctx.get("discard_top_uid", -1))),
			}
		_:
			public = {}
	return {"type": ptype, "actor_id": actor_id, "public": public}


static func _ref_for_uid(state, uid: int, def_hint: String = "") -> Dictionary:
	var card = state.cards.get(uid, null) if state.cards != null else null
	if card != null:
		return {"uid": uid, "def": str(card.def)}
	return {"uid": uid, "def": def_hint}


static func _refs_for_uids(state, uids) -> Array:
	var out: Array = []
	if uids == null:
		return out
	for uid in uids:
		out.append(_ref_for_uid(state, int(uid)))
	return out


static func _character_name(character_id: String) -> String:
	if character_id == "":
		return ""
	var catalog := _get_catalog()
	if catalog != null:
		var consts: Dictionary = catalog.get_script_constant_map()
		var chars: Variant = consts.get("CHARACTERS", null)
		if typeof(chars) == TYPE_DICTIONARY and (chars as Dictionary).has(character_id):
			var info: Variant = (chars as Dictionary)[character_id]
			if typeof(info) == TYPE_DICTIONARY:
				for key in ["name", "name_ru", "title", "title_ru"]:
					if (info as Dictionary).has(key) and str((info as Dictionary)[key]) != "":
						return str((info as Dictionary)[key])
			elif typeof(info) == TYPE_STRING and str(info) != "":
				return str(info)
	return character_id.capitalize()


static func _get_catalog() -> Script:
	if not _catalog_checked:
		_catalog_checked = true
		if ResourceLoader.exists(CARD_CATALOG_PATH):
			_catalog = load(CARD_CATALOG_PATH) as Script
	return _catalog
