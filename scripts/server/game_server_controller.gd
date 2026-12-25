extends RefCounted
## One match on the server: wraps GameCore (GameEngine), validates revisions,
## deduplicates request_id per player and fans out personal views/events.
## Never trusts client state or client-provided action type.

const NetworkProtocol = preload("res://scripts/network/network_protocol.gd")
const GameEnums = preload("res://scripts/shared/enums/game_enums.gd")
const GameEngine = preload("res://scripts/game/rules/game_engine.gd")
const PlayerViewBuilder = preload("res://scripts/server/player_view_builder.gd")

var _session = null
var _state = null            # GameState or null
var _rng: RandomNumberGenerator = null
var _request_cache: Dictionary = {}   # player_id:int -> Array[int] last request ids


func setup(session) -> void:
	_session = session


func is_active() -> bool:
	return _state != null


func get_state():
	return _state


func get_result() -> Dictionary:
	if _state == null:
		return {}
	var r: Variant = _state.result
	if typeof(r) == TYPE_DICTIONARY:
		return r
	return {}


func clear() -> void:
	_state = null
	_rng = null
	_request_cache.clear()


func abort() -> void:
	clear()


## Starts a match. players: Array of {player_id:int, name:String} in seat order.
## allow_fewer_players is used by admin test matches (1..7 players).
## Returns {ok, code, message, state, events}.
func start_match(players: Array, rng: RandomNumberGenerator, allow_fewer_players: bool = false) -> Dictionary:
	clear()
	var result: Variant = GameEngine.start_game(players, rng, allow_fewer_players)
	if typeof(result) != TYPE_DICTIONARY:
		return {"ok": false, "code": NetworkProtocol.ERR_CANNOT_START, "message": "Не удалось запустить партию.", "state": null, "events": []}
	var res: Dictionary = result
	var state: Variant = res.get("state", null)
	var ok_flag: bool = bool(res.get("ok", state != null))
	if not ok_flag or state == null:
		var code := str(res.get("code", ""))
		if code == "":
			code = NetworkProtocol.ERR_CANNOT_START
		var msg := str(res.get("message", ""))
		if msg == "":
			msg = NetworkProtocol.describe_error(code)
		return {"ok": false, "code": code, "message": msg, "state": null, "events": []}
	_state = state
	_rng = rng
	_request_cache.clear()
	return {"ok": true, "code": "", "message": "", "state": _state, "events": res.get("events", [])}


func build_current_view(player_id: int) -> Dictionary:
	if _state == null:
		return {}
	return PlayerViewBuilder.build_view(_state, player_id, _connected_map(), _session.registry.get_owner_id())


## Sends GAME_STATE with the current personal view to one player.
func send_state_to(player_id: int) -> void:
	if _state == null:
		return
	var view := build_current_view(player_id)
	if view.is_empty():
		return
	_session.send_to_player(player_id, NetworkProtocol.S2C_GAME_STATE, {"view": view}, int(_state.revision))


## Handles a game action message (PLAY_CARD / USE_ABILITY / END_TURN / DISCARD_CARD / RESPOND).
## request is the normalized request envelope from NetworkProtocol.validate_request.
func handle_action(player_id: int, request: Dictionary, c2s_type: String) -> void:
	if _state == null:
		_session.send_action_rejected(player_id, int(request.get("request_id", 0)), NetworkProtocol.ERR_GAME_NOT_RUNNING, "")
		return
	var request_id := int(request.get("request_id", 0))
	# 1. Duplicate request_id: reject without touching state, not a violation.
	if _is_duplicate(player_id, request_id):
		_session.send_action_rejected(player_id, request_id, NetworkProtocol.ERR_DUPLICATE_REQUEST, "")
		return
	# 2. Revision check (optimistic concurrency).
	var expected_rev := int(request.get("expected_state_revision", -1))
	if expected_rev != int(_state.revision):
		_remember_request(player_id, request_id)
		_session.send_action_rejected(player_id, request_id, NetworkProtocol.ERR_STALE_REVISION, "")
		send_state_to(player_id)
		return
	# 3. Action type is decided by the server from the message type.
	var action_type := NetworkProtocol.action_type_for_message(c2s_type)
	if action_type == "":
		_remember_request(player_id, request_id)
		_session.send_action_rejected(player_id, request_id, NetworkProtocol.ERR_UNKNOWN_ACTION, "")
		return
	var payload: Dictionary = request.get("payload", {})
	var action_raw: Variant = payload.get("action", null)
	if typeof(action_raw) != TYPE_DICTIONARY:
		_remember_request(player_id, request_id)
		_session.send_action_rejected(player_id, request_id, NetworkProtocol.ERR_INVALID_PAYLOAD, "")
		return
	var action: Dictionary = (action_raw as Dictionary).duplicate(true)
	action["type"] = action_type
	# 4. Apply in GameCore.
	var result: Variant = GameEngine.apply_action(_state, player_id, action, _rng)
	if typeof(result) != TYPE_DICTIONARY:
		_remember_request(player_id, request_id)
		_session.send_action_rejected(player_id, request_id, NetworkProtocol.ERR_UNKNOWN_ACTION, "")
		return
	var res: Dictionary = result
	if not bool(res.get("success", false)):
		_remember_request(player_id, request_id)
		var code := str(res.get("code", ""))
		if code == "":
			code = NetworkProtocol.ERR_UNKNOWN_ACTION
		var msg := str(res.get("message", ""))
		if msg == "":
			msg = NetworkProtocol.describe_error(code)
		_session.send_action_rejected(player_id, request_id, code, msg)
		_session.log_verbose("Действие отклонено: player_id=%d type=%s code=%s" % [player_id, c2s_type, code])
		return
	# 5. Success: remember request and fan out.
	_remember_request(player_id, request_id)
	var events: Array = res.get("events", [])
	var revision := int(_state.revision)
	var finished: bool = str(_state.status) == GameEnums.STATUS_FINISHED or bool(res.get("finished", false))
	if finished:
		var final_result := get_result()
		_session.on_game_finished(final_result)
		for entry in _session.registry.get_connected_entries():
			var pid := int(entry["player_id"])
			var view := build_current_view(pid)
			_session.send_to_player(pid, NetworkProtocol.S2C_GAME_FINISHED, {"result": final_result, "view": view}, revision)
	else:
		for entry in _session.registry.get_connected_entries():
			var pid := int(entry["player_id"])
			var view := build_current_view(pid)
			_session.send_to_player(pid, NetworkProtocol.S2C_GAME_STATE_UPDATED, {"view": view, "events": events}, revision)


func _connected_map() -> Dictionary:
	var out: Dictionary = {}
	if _session == null or _session.registry == null:
		return out
	for entry in _session.registry.get_entries_in_seat_order():
		out[int(entry["player_id"])] = bool(entry["connected"])
	return out


## Forgets deduplication history for one player (new connection after resume
## restarts request_id numbering, so ids from the old connection must not block it).
func clear_request_cache(player_id: int) -> void:
	_request_cache.erase(player_id)


func _is_duplicate(player_id: int, request_id: int) -> bool:
	if request_id <= 0:
		return false
	var cache: Array = _request_cache.get(player_id, [])
	return cache.has(request_id)


func _remember_request(player_id: int, request_id: int) -> void:
	if request_id <= 0:
		return
	var cache: Array = _request_cache.get(player_id, [])
	if cache.has(request_id):
		return
	cache.append(request_id)
	while cache.size() > NetworkProtocol.REQUEST_CACHE_SIZE:
		cache.pop_front()
	_request_cache[player_id] = cache
