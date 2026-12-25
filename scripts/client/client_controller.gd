extends Node
## Node "Client" (created by Boot as child of Boot).
## Public contract for UI: signals + command methods + read-only state,
## see docs/architecture.md §5.1. Talks to the server only through Net.

signal connection_state_changed(state: String, message: String)
signal join_failed(code: String, message: String)
signal lobby_changed(lobby: Dictionary)
signal game_started()
signal game_updated(events: Array)
signal game_aborted(reason: String, message: String)
signal game_finished(result: Dictionary)
signal session_reset()
signal disconnected(reason: String, message: String)
signal action_rejected(request_id: int, code: String, message: String)
signal notice(text: String, kind: String)

const NetworkProtocol = preload("res://scripts/network/network_protocol.gd")
const ConnectionManager = preload("res://scripts/network/connection_manager.gd")
const ClientGameReplica = preload("res://scripts/client/client_game_replica.gd")

const SESSION_NONE := "none"
const SESSION_LOBBY := "lobby"
const SESSION_IN_GAME := "in_game"
const SESSION_FINISHED := "finished"
const LEAVE_CLOSE_DELAY_SECONDS := 0.25

# --- Read-only state for UI ---
var lobby: Dictionary = {}
var replica = null
var result: Dictionary = {}
var player_id: int = 0
var in_game: bool = false
var session_state: String = SESSION_NONE
var last_join_params: Dictionary = {}
var session_id: String = ""
var is_admin: bool = false
var resume_token: String = ""

var _conn = null
var _initialized: bool = false
var _net_signals_connected: bool = false
var _leaving: bool = false


func _init() -> void:
	replica = ClientGameReplica.new()


func _ready() -> void:
	_ensure_initialized()


func _exit_tree() -> void:
	if _net_signals_connected and is_instance_valid(Net):
		if Net.envelope_received.is_connected(_on_net_envelope):
			Net.envelope_received.disconnect(_on_net_envelope)
		if Net.sequence_gap.is_connected(_on_net_sequence_gap):
			Net.sequence_gap.disconnect(_on_net_sequence_gap)
		_net_signals_connected = false
	if _conn != null:
		_conn.dispose()
		_conn = null


func _ensure_initialized() -> void:
	if _initialized:
		return
	_initialized = true
	if replica == null:
		replica = ClientGameReplica.new()
	_conn = ConnectionManager.new()
	_conn.state_changed.connect(_on_conn_state_changed)
	_conn.join_accepted.connect(_on_conn_join_accepted)
	_conn.join_rejected.connect(_on_conn_join_rejected)
	_conn.connection_lost.connect(_on_conn_connection_lost)
	if not _net_signals_connected and is_instance_valid(Net):
		Net.envelope_received.connect(_on_net_envelope)
		Net.sequence_gap.connect(_on_net_sequence_gap)
		_net_signals_connected = true


# ---------------------------------------------------------------------------
# Commands (UI -> server)
# ---------------------------------------------------------------------------

func connect_to_server(address: String, port: int, player_name: String, password: String, resume: bool = true, admin_password: String = "") -> void:
	_ensure_initialized()
	_leaving = false
	if _conn.get_state() != ConnectionManager.STATE_IDLE:
		_conn.disconnect_local()
	_reset_session_views()
	last_join_params = {
		"address": address,
		"port": port,
		"player_name": player_name,
		"password": password,
		"admin_password": admin_password,
	}
	var resume_info: Variant = null
	if resume and resume_token != "" and player_id > 0:
		resume_info = {"player_id": player_id, "token": resume_token}
	_conn.start_connection(address, port, player_name, password, resume_info, admin_password)


func disconnect_from_server() -> void:
	_ensure_initialized()
	_leaving = false
	if _conn != null:
		_conn.disconnect_local()
	_reset_session_views()


func set_ready(ready: bool) -> void:
	if not _can_send():
		return
	var msg_type := NetworkProtocol.C2S_PLAYER_READY if ready else NetworkProtocol.C2S_PLAYER_NOT_READY
	Net.send_to_server(msg_type, {}, session_id, 0)


func request_start_game() -> void:
	if not _can_send():
		return
	Net.send_to_server(NetworkProtocol.C2S_START_GAME, {}, session_id, 0)


func request_rematch() -> void:
	if not _can_send():
		return
	Net.send_to_server(NetworkProtocol.C2S_REMATCH_REQUEST, {}, session_id, 0)


func request_kick_all() -> void:
	if not _can_send():
		return
	Net.send_to_server(NetworkProtocol.C2S_KICK_ALL, {}, session_id, 0)


func request_kick_player(player_id: int) -> void:
	if not _can_send() or player_id <= 0:
		return
	Net.send_to_server(NetworkProtocol.C2S_KICK_PLAYER, {"player_id": player_id}, session_id, 0)


func request_state() -> void:
	if not _can_send() or session_state == SESSION_NONE:
		return
	Net.send_to_server(NetworkProtocol.C2S_REQUEST_GAME_STATE, {}, session_id, 0)


func leave_session() -> void:
	_ensure_initialized()
	var was_active: bool = session_state != SESSION_NONE or _conn.get_state() != ConnectionManager.STATE_IDLE
	if _conn.get_state() == ConnectionManager.STATE_JOINED or Net.is_online():
		Net.send_to_server(NetworkProtocol.C2S_LEAVE_SESSION, {}, session_id, 0)
		_leaving = true
		_schedule_leave_close()
	clear_resume()
	_reset_session_views()
	if was_active:
		connection_state_changed.emit("idle", "")
		disconnected.emit("left", "Вы покинули сессию.")


func play_card(card_uid: int, params: Dictionary = {}) -> void:
	var action := {"type": "play_card", "card_uid": card_uid}
	if params.has("target_id") and params["target_id"] != null:
		action["target_id"] = int(params["target_id"])
	if params.has("mode") and params["mode"] != null:
		action["mode"] = str(params["mode"])
	if params.has("property_uid") and params["property_uid"] != null:
		action["property_uid"] = int(params["property_uid"])
	_send_game_action(NetworkProtocol.C2S_PLAY_CARD, action)


func use_ability(ability: String) -> void:
	_send_game_action(NetworkProtocol.C2S_USE_ABILITY, {"type": "use_ability", "ability": ability})


func end_turn() -> void:
	_send_game_action(NetworkProtocol.C2S_END_TURN, {"type": "end_turn"})


func discard_card(card_uid: int) -> void:
	_send_game_action(NetworkProtocol.C2S_DISCARD_CARD, {"type": "discard_card", "card_uid": card_uid})


func respond(decision: String, card_uid: int = -1) -> void:
	var action := {"type": "respond", "decision": decision}
	if card_uid >= 0:
		action["card_uid"] = card_uid
	_send_game_action(NetworkProtocol.C2S_RESPOND, action)


## Forgets the saved seat (player_id / resume token / session id).
func clear_resume() -> void:
	player_id = 0
	resume_token = ""
	session_id = ""


# ---------------------------------------------------------------------------
# ConnectionManager callbacks
# ---------------------------------------------------------------------------

func _on_conn_state_changed(state: String, message: String) -> void:
	connection_state_changed.emit(state, message)


func _on_conn_join_rejected(code: String, message: String) -> void:
	join_failed.emit(code, message)


func _on_conn_connection_lost(reason: String) -> void:
	if _leaving:
		return
	_reset_session_views()
	var msg := "Соединение с сервером потеряно."
	connection_state_changed.emit("disconnected", msg)
	disconnected.emit(reason, msg)


func _on_conn_join_accepted(payload: Dictionary) -> void:
	_handle_join_accepted(payload)


func _handle_join_accepted(payload: Dictionary) -> void:
	_leaving = false
	session_id = str(payload.get("session_id", ""))
	player_id = int(payload.get("player_id", 0))
	resume_token = str(payload.get("token", ""))
	lobby = {}
	var lb: Variant = payload.get("lobby", null)
	if typeof(lb) == TYPE_DICTIONARY:
		lobby = (lb as Dictionary).duplicate(true)
	_update_admin_from_lobby()
	replica.clear()
	result = {}
	replica.set_result({})
	var has_view := false
	var view_raw: Variant = payload.get("view", null)
	if typeof(view_raw) == TYPE_DICTIONARY and not (view_raw as Dictionary).is_empty():
		replica.start_view(view_raw, [])
		has_view = true
	var res_raw: Variant = payload.get("result", null)
	if typeof(res_raw) == TYPE_DICTIONARY and not (res_raw as Dictionary).is_empty():
		result = (res_raw as Dictionary).duplicate(true)
		replica.set_result(result)
	var lobby_state := str(lobby.get("state", NetworkProtocol.LOBBY_STATE_LOBBY))
	if lobby_state == NetworkProtocol.LOBBY_STATE_FINISHED:
		session_state = SESSION_FINISHED
		in_game = false
	elif has_view or lobby_state == NetworkProtocol.LOBBY_STATE_IN_GAME:
		session_state = SESSION_IN_GAME
		in_game = true
	else:
		session_state = SESSION_LOBBY
		in_game = false
	# UI contract: lobby_changed first; then game_started() when resuming into a running match.
	lobby_changed.emit(lobby)
	if has_view and session_state == SESSION_IN_GAME:
		game_started.emit()


# ---------------------------------------------------------------------------
# Server envelope handlers
# ---------------------------------------------------------------------------

func _on_net_envelope(envelope: Dictionary) -> void:
	# Connection handshake envelopes are handled by ConnectionManager.
	if _conn != null and _conn.get_state() != ConnectionManager.STATE_JOINED:
		return
	var mtype := str(envelope.get("type", ""))
	if mtype == NetworkProtocol.S2C_JOIN_ACCEPTED or mtype == NetworkProtocol.S2C_JOIN_REJECTED:
		return
	var payload: Dictionary = envelope.get("payload", {})
	var env_rev := int(envelope.get("state_revision", 0))
	match mtype:
		NetworkProtocol.S2C_LOBBY_UPDATED:
			_on_lobby_updated(payload)
		NetworkProtocol.S2C_PLAYER_JOINED:
			pass  # lobby state arrives via the following LOBBY_UPDATED
		NetworkProtocol.S2C_PLAYER_LEFT:
			_on_player_left(payload)
		NetworkProtocol.S2C_PLAYER_DISCONNECTED:
			_on_player_disconnected(payload)
		NetworkProtocol.S2C_PLAYER_CONNECTED:
			_on_player_connected(payload)
		NetworkProtocol.S2C_GAME_STARTED:
			_on_game_started(payload)
		NetworkProtocol.S2C_GAME_STATE_UPDATED:
			_on_game_state_updated(payload, env_rev)
		NetworkProtocol.S2C_GAME_STATE:
			_on_game_state(payload)
		NetworkProtocol.S2C_GAME_FINISHED:
			_on_game_finished(payload)
		NetworkProtocol.S2C_GAME_ABORTED:
			_on_game_aborted(payload)
		NetworkProtocol.S2C_SESSION_RESET:
			_on_session_reset(payload)
		NetworkProtocol.S2C_ACTION_REJECTED:
			_on_action_rejected(payload)
		NetworkProtocol.S2C_ERROR:
			_on_error(payload)
		_:
			pass


func _on_lobby_updated(payload: Dictionary) -> void:
	var lb: Variant = payload.get("lobby", null)
	if typeof(lb) != TYPE_DICTIONARY:
		return
	lobby = (lb as Dictionary).duplicate(true)
	_update_admin_from_lobby()
	var ls := str(lobby.get("state", NetworkProtocol.LOBBY_STATE_LOBBY))
	if ls == NetworkProtocol.LOBBY_STATE_LOBBY or ls == NetworkProtocol.LOBBY_STATE_FINISHED:
		if session_state == SESSION_IN_GAME:
			# Lobby after an aborted match: replica was cleared by GAME_ABORTED (or is stale).
			replica.clear()
			result = {}
			replica.set_result({})
		session_state = ls
		in_game = false
	lobby_changed.emit(lobby)


func _on_player_left(payload: Dictionary) -> void:
	var player_name := str(payload.get("name", "Игрок"))
	var reason := str(payload.get("reason", "left"))
	var pid := int(payload.get("player_id", 0))
	if player_id > 0 and pid == player_id:
		if reason == "kicked":
			var was_in_game: bool = in_game or session_state == SESSION_IN_GAME
			_handle_self_kicked(was_in_game)
		return
	var text := "%s покинул комнату." % player_name
	if reason == "disconnected":
		text = "%s отключился." % player_name
	elif reason == "kicked":
		text = "%s исключён из комнаты." % player_name
	notice.emit(text, "info")


func _handle_self_kicked(was_in_game: bool = false) -> void:
	var msg := "Вас исключили из игры." if was_in_game else "Вас исключили из лобби."
	_leaving = false
	clear_resume()
	if _conn != null:
		_conn.disconnect_local()
	_reset_session_views()
	connection_state_changed.emit("disconnected", msg)
	disconnected.emit("kicked", msg)


func _on_player_disconnected(payload: Dictionary) -> void:
	var pid := int(payload.get("player_id", 0))
	var player_name := str(payload.get("name", "Игрок"))
	_mark_replica_connected(pid, false)
	if pid != player_id:
		notice.emit("%s отключился. Ожидаем возвращения…" % player_name, "warn")


func _on_player_connected(payload: Dictionary) -> void:
	var pid := int(payload.get("player_id", 0))
	var player_name := str(payload.get("name", "Игрок"))
	_mark_replica_connected(pid, true)
	if pid != player_id:
		notice.emit("%s вернулся в игру." % player_name, "info")


func _on_game_started(payload: Dictionary) -> void:
	var view: Variant = payload.get("view", null)
	if typeof(view) != TYPE_DICTIONARY or (view as Dictionary).is_empty():
		return
	var events: Variant = payload.get("events", [])
	replica.start_view(view, events if typeof(events) == TYPE_ARRAY else [])
	result = {}
	replica.set_result({})
	session_state = SESSION_IN_GAME
	in_game = true
	game_started.emit()


func _on_game_state_updated(payload: Dictionary, env_rev: int) -> void:
	var view: Variant = payload.get("view", null)
	if typeof(view) != TYPE_DICTIONARY or (view as Dictionary).is_empty():
		return
	var events: Array = []
	var ev_raw: Variant = payload.get("events", [])
	if typeof(ev_raw) == TYPE_ARRAY:
		events = ev_raw
	var prev_rev: int = replica.state_revision
	var had_view: bool = replica.has_view()
	replica.apply_update(view, events)
	var new_rev: int = int(replica.state_revision)
	if new_rev != env_rev:
		request_state()
	elif had_view and new_rev > prev_rev + 1:
		request_state()
	elif had_view and new_rev < prev_rev:
		request_state()
	session_state = SESSION_IN_GAME
	in_game = true
	game_updated.emit(events)


func _on_game_state(payload: Dictionary) -> void:
	var view: Variant = payload.get("view", null)
	if typeof(view) != TYPE_DICTIONARY or (view as Dictionary).is_empty():
		return
	replica.apply_update(view, [])
	game_updated.emit([])


func _on_game_finished(payload: Dictionary) -> void:
	var res_raw: Variant = payload.get("result", null)
	if typeof(res_raw) == TYPE_DICTIONARY:
		result = (res_raw as Dictionary).duplicate(true)
	else:
		result = {}
	var view: Variant = payload.get("view", null)
	if typeof(view) == TYPE_DICTIONARY and not (view as Dictionary).is_empty():
		var events: Array = []
		var ev_raw: Variant = payload.get("events", [])
		if typeof(ev_raw) == TYPE_ARRAY:
			events = ev_raw
		replica.apply_update(view, events)
	replica.set_result(result)
	session_state = SESSION_FINISHED
	in_game = false
	game_finished.emit(result)


func _on_game_aborted(payload: Dictionary) -> void:
	var reason := str(payload.get("reason", ""))
	var msg := str(payload.get("message", "Партия отменена."))
	replica.clear()
	result = {}
	# session_state stays "in_game" until the following LOBBY_UPDATED arrives.
	game_aborted.emit(reason, msg)


func _on_session_reset(payload: Dictionary) -> void:
	replica.clear()
	result = {}
	session_state = SESSION_LOBBY
	in_game = false
	var lb: Variant = payload.get("lobby", null)
	if typeof(lb) == TYPE_DICTIONARY:
		lobby = (lb as Dictionary).duplicate(true)
	else:
		lobby = {}
	_update_admin_from_lobby()
	session_reset.emit()
	lobby_changed.emit(lobby)


func _on_action_rejected(payload: Dictionary) -> void:
	var rid := int(payload.get("request_id", 0))
	var code := str(payload.get("code", ""))
	var msg := str(payload.get("message", NetworkProtocol.describe_error(code)))
	if code == NetworkProtocol.ERR_STALE_REVISION:
		request_state()
	action_rejected.emit(rid, code, msg)


func _on_error(payload: Dictionary) -> void:
	var code := str(payload.get("code", ""))
	var msg := str(payload.get("message", NetworkProtocol.describe_error(code)))
	notice.emit(msg, "error")
	if code == NetworkProtocol.ERR_NOT_IN_SESSION:
		_reset_session_views()
		connection_state_changed.emit("disconnected", msg)
		disconnected.emit("not_in_session", msg)


func _on_net_sequence_gap(_expected_sequence: int, _received_sequence: int) -> void:
	if _conn != null and _conn.get_state() == ConnectionManager.STATE_JOINED and session_state != SESSION_NONE:
		request_state()


# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------

func _can_send() -> bool:
	_ensure_initialized()
	return _conn != null and _conn.get_state() == ConnectionManager.STATE_JOINED and Net.is_online()


func _send_game_action(msg_type: String, action: Dictionary) -> int:
	if not _can_send():
		return 0
	return Net.send_to_server(msg_type, {"action": action}, session_id, replica.state_revision)


func _reset_session_views() -> void:
	lobby = {}
	replica.clear()
	result = {}
	session_state = SESSION_NONE
	in_game = false
	is_admin = false


func _update_admin_from_lobby() -> void:
	var you: Variant = lobby.get("you", null)
	if typeof(you) == TYPE_DICTIONARY:
		is_admin = bool((you as Dictionary).get("is_admin", false))
	else:
		is_admin = false


func _mark_replica_connected(pid: int, connected: bool) -> void:
	if replica == null or not replica.has_view():
		return
	var view: Dictionary = replica.get_view()
	var players: Array = view.get("players", [])
	for p in players:
		if typeof(p) == TYPE_DICTIONARY and int(p.get("player_id", -1)) == pid:
			p["connected"] = connected


func _schedule_leave_close() -> void:
	var tree := get_tree()
	if tree == null:
		_on_leave_close_timeout()
		return
	var timer := tree.create_timer(LEAVE_CLOSE_DELAY_SECONDS, true, false, true)
	if timer != null:
		timer.timeout.connect(_on_leave_close_timeout)
	else:
		_on_leave_close_timeout()


func _on_leave_close_timeout() -> void:
	if not _leaving:
		return
	_leaving = false
	if _conn != null:
		_conn.disconnect_local()
