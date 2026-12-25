extends RefCounted
## The single room state machine: LOBBY -> IN_GAME -> FINISHED -> LOBBY.
## Handles join/resume/leave/disconnect, ready flags, match start, rematch,
## reconnect grace timers and message routing to lobby/game delegates.

const NetworkProtocol = preload("res://scripts/network/network_protocol.gd")
const PlayerRegistry = preload("res://scripts/server/player_registry.gd")
const LobbyController = preload("res://scripts/server/lobby_controller.gd")
const GameServerController = preload("res://scripts/server/game_server_controller.gd")

const MSG_ABORT_PLAYER_LEFT := "Игрок покинул партию. Партия отменена."
const MSG_ABORT_RECONNECT_TIMEOUT := "Игрок не вернулся в партию. Партия отменена."
const MSG_ABORT_PLAYER_KICKED := "Игрок исключён администратором. Партия отменена."

var session_id: String = ""
var state: String = NetworkProtocol.LOBBY_STATE_LOBBY
var lobby_revision: int = 0
var registry = null
var lobby = null
var game = null

var _session = null
var _invite_password: String = ""
var _admin_password: String = ""
var _grace_seconds: float = NetworkProtocol.DEFAULT_RECONNECT_GRACE_SECONDS
var _seed: int = -1
var _removal_timers: Dictionary = {}   # player_id:int -> generation:int
var _timer_counter: int = 0


func setup(session, config: Dictionary) -> void:
	_session = session
	_invite_password = str(config.get("invite_password", ""))
	_admin_password = str(config.get("admin_password", ""))
	_grace_seconds = float(config.get("grace_seconds", NetworkProtocol.DEFAULT_RECONNECT_GRACE_SECONDS))
	_seed = int(config.get("seed", -1))
	session_id = _generate_session_id()
	state = NetworkProtocol.LOBBY_STATE_LOBBY
	lobby_revision = 0
	registry = PlayerRegistry.new()
	lobby = LobbyController.new()
	lobby.setup(registry, self)
	game = GameServerController.new()
	game.setup(self)


func is_shutting_down() -> bool:
	return _session != null and _session.is_shutting_down()


# ---------------------------------------------------------------------------
# JOIN / RESUME
# ---------------------------------------------------------------------------

func handle_join_request(peer_id: int, request: Dictionary) -> void:
	var existing: Dictionary = registry.get_by_peer(peer_id)
	if not existing.is_empty():
		_session.send_error(peer_id, NetworkProtocol.ERR_BAD_REQUEST, "Вы уже вошли в игровую сессию.", int(request.get("request_id", 0)))
		_session.add_violation(peer_id)
		return
	var payload: Dictionary = request.get("payload", {})
	var v: Dictionary = NetworkProtocol.validate_join_payload(payload)
	if not bool(v.get("ok", false)):
		_reject(peer_id, str(v.get("code", NetworkProtocol.ERR_BAD_REQUEST)), str(v.get("message", "")), "некорректный JOIN_REQUEST")
		return
	if v.get("resume", null) != null:
		_handle_resume(peer_id, v)
		return
	_handle_new_join(peer_id, v)


func _handle_new_join(peer_id: int, v: Dictionary) -> void:
	var player_name := str(v.get("player_name", ""))
	var password := str(v.get("password", ""))
	var admin_password := str(v.get("admin_password", ""))
	# Docs order: name validity (done), name uniqueness, password, room state, capacity.
	if registry.is_name_taken(player_name):
		_reject(peer_id, NetworkProtocol.ERR_NAME_TAKEN, "", "имя занято")
		return
	var is_admin := false
	if admin_password != "":
		# Admin login replaces the invite password and grants the admin flag.
		if _admin_password == "":
			_reject(peer_id, NetworkProtocol.ERR_ADMIN_DISABLED, "", "вход администратора отключён")
			return
		if admin_password != _admin_password:
			_reject(peer_id, NetworkProtocol.ERR_ADMIN_PASSWORD_INCORRECT, "", "неверный пароль администратора")
			return
		is_admin = true
	else:
		var pw: Dictionary = _check_password(password)
		if not bool(pw.get("ok", false)):
			var pw_code := str(pw.get("code", NetworkProtocol.ERR_PASSWORD_INCORRECT))
			_reject(peer_id, pw_code, "", "неверный пароль")
			return
	if state == NetworkProtocol.LOBBY_STATE_IN_GAME:
		_reject(peer_id, NetworkProtocol.ERR_GAME_IN_PROGRESS, "", "идёт партия")
		return
	if registry.count() >= NetworkProtocol.MAX_PLAYERS:
		_reject(peer_id, NetworkProtocol.ERR_SERVER_FULL, "", "нет свободных мест")
		return
	var entry: Dictionary = registry.add_player(player_name, peer_id, is_admin)
	var pid := int(entry["player_id"])
	lobby_revision += 1
	_session.mark_joined(peer_id, pid)
	_log("Игрок вошёл: %s (player_id=%d, peer_id=%d, seat=%d, state=%s, admin=%s, ip=%s)" % [player_name, pid, peer_id, int(entry["seat"]), state, str(is_admin), _session.get_peer_ip(peer_id)])
	var accepted := {
		"player_id": pid,
		"token": str(entry["resume_token"]),
		"session_id": session_id,
		"lobby": lobby.build_lobby_view(pid),
	}
	if state == NetworkProtocol.LOBBY_STATE_FINISHED:
		var res: Dictionary = game.get_result()
		if not res.is_empty():
			accepted["result"] = res
		if game.is_active():
			var vw: Dictionary = game.build_current_view(pid)
			if not vw.is_empty():
				accepted["view"] = vw
	_send(peer_id, NetworkProtocol.S2C_JOIN_ACCEPTED, accepted, _revision())
	for e in registry.get_connected_entries():
		if int(e["player_id"]) == pid:
			continue
		_send(int(e["peer_id"]), NetworkProtocol.S2C_PLAYER_JOINED, {
			"player": {"player_id": pid, "name": player_name, "seat": int(entry["seat"])},
			"lobby_revision": lobby_revision,
		}, lobby_revision)
	_broadcast_lobby_updated()


func _handle_resume(peer_id: int, v: Dictionary) -> void:
	var resume: Dictionary = v["resume"]
	var pid := int(resume.get("player_id", 0))
	var token := str(resume.get("token", ""))
	var entry: Dictionary = registry.get_entry(pid)
	if entry.is_empty() or not registry.verify_token(pid, token):
		_reject(peer_id, NetworkProtocol.ERR_RESUME_FAILED, "", "resume: неизвестный player_id или токен")
		return
	var now := Time.get_ticks_msec()
	if not PlayerRegistry.token_not_expired(entry, now):
		_reject(peer_id, NetworkProtocol.ERR_RESUME_FAILED, "Время на восстановление истекло. Войдите заново.", "resume: токен истёк")
		return
	if state == NetworkProtocol.LOBBY_STATE_IN_GAME:
		if bool(entry["connected"]):
			_reject(peer_id, NetworkProtocol.ERR_RESUME_FAILED, "Игрок уже подключён.", "resume: игрок уже подключён")
			return
		_resume_in_game(peer_id, entry)
		return
	# LOBBY or FINISHED: entry still exists in the registry.
	_resume_in_room(peer_id, entry)


func _resume_in_game(peer_id: int, entry: Dictionary) -> void:
	var pid := int(entry["player_id"])
	var player_name := str(entry["name"])
	var old_peer := int(entry["peer_id"])
	registry.attach_peer(pid, peer_id)
	_cancel_removal(pid)
	registry.reassign_owner()
	game.clear_request_cache(pid)
	_session.mark_joined(peer_id, pid)
	if old_peer > 0 and old_peer != peer_id:
		_session.kick_peer(old_peer)
	lobby_revision += 1
	var rev := _revision()
	_log("Игрок восстановил место в партии: %s (player_id=%d, peer_id=%d, ip=%s)" % [player_name, pid, peer_id, _session.get_peer_ip(peer_id)])
	var accepted := {
		"player_id": pid,
		"token": str(entry["resume_token"]),
		"session_id": session_id,
		"lobby": lobby.build_lobby_view(pid),
		"view": game.build_current_view(pid),
	}
	_send(peer_id, NetworkProtocol.S2C_JOIN_ACCEPTED, accepted, rev)
	for e in registry.get_connected_entries():
		if int(e["player_id"]) == pid:
			continue
		_send(int(e["peer_id"]), NetworkProtocol.S2C_PLAYER_CONNECTED, {"player_id": pid, "name": player_name}, rev)
	_broadcast_game_updated([], rev)


func _resume_in_room(peer_id: int, entry: Dictionary) -> void:
	var pid := int(entry["player_id"])
	var old_peer := int(entry["peer_id"])
	registry.attach_peer(pid, peer_id)
	_cancel_removal(pid)
	registry.reassign_owner()
	_session.mark_joined(peer_id, pid)
	if old_peer > 0 and old_peer != peer_id:
		_session.kick_peer(old_peer)
	lobby_revision += 1
	_log("Игрок восстановил место: %s (player_id=%d, peer_id=%d, state=%s, ip=%s)" % [str(entry["name"]), pid, peer_id, state, _session.get_peer_ip(peer_id)])
	var accepted := {
		"player_id": pid,
		"token": str(entry["resume_token"]),
		"session_id": session_id,
		"lobby": lobby.build_lobby_view(pid),
	}
	if state == NetworkProtocol.LOBBY_STATE_FINISHED:
		var res: Dictionary = game.get_result()
		if not res.is_empty():
			accepted["result"] = res
		if game.is_active():
			var vw: Dictionary = game.build_current_view(pid)
			if not vw.is_empty():
				accepted["view"] = vw
	_send(peer_id, NetworkProtocol.S2C_JOIN_ACCEPTED, accepted, _revision())
	_broadcast_lobby_updated()


func _check_password(supplied: String) -> Dictionary:
	if _invite_password == "":
		return {"ok": true, "code": ""}
	if supplied == "":
		return {"ok": false, "code": NetworkProtocol.ERR_PASSWORD_REQUIRED}
	if supplied != _invite_password:
		return {"ok": false, "code": NetworkProtocol.ERR_PASSWORD_INCORRECT}
	return {"ok": true, "code": ""}


func _reject(peer_id: int, code: String, message: String, reason: String) -> void:
	var msg := message if message != "" else NetworkProtocol.describe_error(code)
	_session.reject_join(peer_id, code, msg)
	_log("JOIN отклонён: peer_id=%d ip=%s code=%s (%s)" % [peer_id, _session.get_peer_ip(peer_id), code, reason])


# ---------------------------------------------------------------------------
# Client messages (joined peers)
# ---------------------------------------------------------------------------

func handle_message(peer_id: int, request: Dictionary) -> void:
	var entry: Dictionary = registry.get_by_peer(peer_id)
	if entry.is_empty():
		_session.send_error(peer_id, NetworkProtocol.ERR_NOT_IN_SESSION, NetworkProtocol.describe_error(NetworkProtocol.ERR_NOT_IN_SESSION), int(request.get("request_id", 0)))
		return
	var pid := int(entry["player_id"])
	var mtype := str(request.get("type", ""))
	var rid := int(request.get("request_id", 0))
	var req_session := str(request.get("session_id", ""))
	if req_session != "" and req_session != session_id:
		_session.send_error(peer_id, NetworkProtocol.ERR_NOT_IN_SESSION, "Сессия устарела. Переподключитесь к серверу.", rid)
		return
	match mtype:
		NetworkProtocol.C2S_JOIN_REQUEST:
			_session.send_error(peer_id, NetworkProtocol.ERR_BAD_REQUEST, "Вы уже вошли в игровую сессию.", rid)
			_session.add_violation(peer_id)
		NetworkProtocol.C2S_PLAYER_READY, NetworkProtocol.C2S_PLAYER_NOT_READY:
			_handle_ready(pid, mtype == NetworkProtocol.C2S_PLAYER_READY, rid)
		NetworkProtocol.C2S_START_GAME:
			_handle_start_game(pid, rid)
		NetworkProtocol.C2S_REQUEST_GAME_STATE:
			_handle_request_game_state(pid)
		NetworkProtocol.C2S_REMATCH_REQUEST:
			_handle_rematch(pid, rid)
		NetworkProtocol.C2S_KICK_ALL:
			_handle_kick_all(pid, rid)
		NetworkProtocol.C2S_KICK_PLAYER:
			_handle_kick_player(pid, request, rid)
		NetworkProtocol.C2S_LEAVE_SESSION:
			_handle_leave(pid, entry)
		_:
			if NetworkProtocol.is_game_action_type(mtype):
				_handle_game_action(pid, request, mtype, rid)
			else:
				send_action_rejected(pid, rid, NetworkProtocol.ERR_UNKNOWN_MESSAGE, "")


func _handle_ready(pid: int, ready: bool, _rid: int) -> void:
	if state != NetworkProtocol.LOBBY_STATE_LOBBY:
		send_action_rejected(pid, _rid, NetworkProtocol.ERR_NOT_IN_LOBBY, "Изменить готовность можно только в лобби.")
		return
	if lobby.set_ready(pid, ready):
		lobby_revision += 1
		_broadcast_lobby_updated()


func _handle_start_game(pid: int, rid: int) -> void:
	if state == NetworkProtocol.LOBBY_STATE_IN_GAME:
		send_action_rejected(pid, rid, NetworkProtocol.ERR_GAME_ALREADY_RUNNING, "")
		return
	if state == NetworkProtocol.LOBBY_STATE_FINISHED:
		send_action_rejected(pid, rid, NetworkProtocol.ERR_NOT_IN_LOBBY, "Партия уже завершена. Запросите реванш у владельца.")
		return
	var check: Dictionary = lobby.can_start(pid)
	if not bool(check.get("ok", false)):
		send_action_rejected(pid, rid, str(check.get("code", NetworkProtocol.ERR_CANNOT_START)), str(check.get("message", "")))
		return
	var entries: Array = registry.get_entries_in_seat_order()
	var players: Array = []
	for e in entries:
		if bool(e["connected"]):
			players.append({"player_id": int(e["player_id"]), "name": str(e["name"])})
	var is_admin: bool = registry.is_admin(pid)
	var min_count: int = 1 if is_admin else NetworkProtocol.MIN_PLAYERS
	if players.size() < min_count or players.size() > NetworkProtocol.MAX_PLAYERS:
		send_action_rejected(pid, rid, NetworkProtocol.ERR_CANNOT_START, "Недопустимое число игроков.")
		return
	var rng := RandomNumberGenerator.new()
	if _seed >= 0:
		rng.seed = _seed
	else:
		rng.randomize()
	var res: Dictionary = game.start_match(players, rng, is_admin)
	if not bool(res.get("ok", false)):
		var code := str(res.get("code", NetworkProtocol.ERR_CANNOT_START))
		if code == "":
			code = NetworkProtocol.ERR_CANNOT_START
		_log("Ошибка старта партии: code=%s message=%s" % [code, str(res.get("message", ""))])
		send_action_rejected(pid, rid, code, str(res.get("message", "")))
		return
	state = NetworkProtocol.LOBBY_STATE_IN_GAME
	lobby_revision += 1
	var gstate = game.get_state()
	var rev := int(gstate.revision)
	var events: Array = res.get("events", [])
	_log(_describe_match_start(gstate, entries))
	for e in registry.get_connected_entries():
		var epid := int(e["player_id"])
		var view: Dictionary = game.build_current_view(epid)
		send_to_player(epid, NetworkProtocol.S2C_GAME_STARTED, {"view": view, "events": events}, rev)


func _describe_match_start(gstate, entries: Array) -> String:
	var shogun_id := int(gstate.shogun_id)
	var shogun_name := "?"
	var parts: Array = []
	for e in entries:
		var pid := int(e["player_id"])
		var p = gstate.players.get(pid, null)
		if p == null:
			continue
		if pid == shogun_id:
			shogun_name = str(e["name"])
		parts.append("%s(id=%d)=%s" % [str(e["name"]), pid, str(p.character)])
	return "Матч начат: игроков=%d, сёгун=%s(id=%d), персонажи: %s" % [entries.size(), shogun_name, shogun_id, ", ".join(parts)]


func _handle_request_game_state(pid: int) -> void:
	if state == NetworkProtocol.LOBBY_STATE_IN_GAME and game.is_active():
		game.send_state_to(pid)
		return
	send_to_player(pid, NetworkProtocol.S2C_LOBBY_UPDATED, {"lobby": lobby.build_lobby_view(pid)}, lobby_revision)


func _handle_rematch(pid: int, rid: int) -> void:
	if state != NetworkProtocol.LOBBY_STATE_FINISHED:
		send_action_rejected(pid, rid, NetworkProtocol.ERR_NOT_APPLICABLE, "Реванш можно запросить только после окончания партии.")
		return
	if not registry.is_owner(pid):
		send_action_rejected(pid, rid, NetworkProtocol.ERR_NOT_OWNER, "")
		return
	_do_rematch()


func _handle_kick_all(pid: int, rid: int) -> void:
	var check: Dictionary = lobby.can_kick_all(pid)
	if not bool(check.get("ok", false)):
		send_action_rejected(pid, rid, str(check.get("code", NetworkProtocol.ERR_NOT_OWNER)), str(check.get("message", "")))
		return
	var kicked: Array = []
	for entry in registry.get_entries_in_seat_order():
		var other_id := int(entry["player_id"])
		if other_id == pid:
			continue
		_cancel_removal(other_id)
		var removed: Dictionary = registry.remove_player(other_id)
		if removed.is_empty():
			continue
		kicked.append({
			"player_id": other_id,
			"name": str(removed.get("name", "")),
			"peer_id": int(removed.get("peer_id", 0)),
		})
	var owner_peer := int(registry.get_entry(pid).get("peer_id", 0))
	if kicked.is_empty():
		_log("Владелец запросил исключение всех, но в лобби никого нет (player_id=%d)" % pid)
		_send(owner_peer, NetworkProtocol.S2C_LOBBY_UPDATED, {"lobby": lobby.build_lobby_view(pid)}, lobby_revision)
		return
	registry.compact_seats()
	lobby_revision += 1
	for k in kicked:
		var payload := {
			"player_id": int(k["player_id"]),
			"name": str(k["name"]),
			"reason": "kicked",
		}
		_send(int(k["peer_id"]), NetworkProtocol.S2C_PLAYER_LEFT, payload, lobby_revision)
		_send(owner_peer, NetworkProtocol.S2C_PLAYER_LEFT, payload, lobby_revision)
	_send(owner_peer, NetworkProtocol.S2C_LOBBY_UPDATED, {"lobby": lobby.build_lobby_view(pid)}, lobby_revision)
	for k in kicked:
		_session.kick_peer_delayed(int(k["peer_id"]))
	var names: Array = []
	for k in kicked:
		names.append(str(k["name"]))
	_log("Владелец исключил всех из лобби: player_id=%d, исключено=%d (%s)" % [pid, kicked.size(), ", ".join(names)])


## Admin kicks one player. In LOBBY/FINISHED the player is simply removed;
## in IN_GAME the match is aborted and the room returns to LOBBY.
func _handle_kick_player(pid: int, request: Dictionary, rid: int) -> void:
	var payload: Variant = request.get("payload", {})
	if typeof(payload) != TYPE_DICTIONARY:
		send_action_rejected(pid, rid, NetworkProtocol.ERR_INVALID_PAYLOAD, "")
		return
	var target_raw: Variant = (payload as Dictionary).get("player_id", null)
	if typeof(target_raw) != TYPE_INT:
		send_action_rejected(pid, rid, NetworkProtocol.ERR_INVALID_PAYLOAD, "Не указан игрок для исключения.")
		return
	var target_id := int(target_raw)
	var check: Dictionary = lobby.can_kick_player(pid, target_id)
	if not bool(check.get("ok", false)):
		send_action_rejected(pid, rid, str(check.get("code", NetworkProtocol.ERR_NOT_ADMIN)), str(check.get("message", "")))
		return
	var target_entry: Dictionary = registry.get_entry(target_id)
	var target_name := str(target_entry.get("name", ""))
	var target_peer := int(target_entry.get("peer_id", 0))
	if state == NetworkProtocol.LOBBY_STATE_IN_GAME and game.is_active():
		_kick_player_in_game(pid, target_id, target_name, target_peer)
		return
	_cancel_removal(target_id)
	registry.remove_player(target_id)
	registry.compact_seats()
	registry.reassign_owner()
	lobby_revision += 1
	var left_payload := {
		"player_id": target_id,
		"name": target_name,
		"reason": "kicked",
	}
	if target_peer > 0:
		_send(target_peer, NetworkProtocol.S2C_PLAYER_LEFT, left_payload, lobby_revision)
	for e in registry.get_connected_entries():
		_send(int(e["peer_id"]), NetworkProtocol.S2C_PLAYER_LEFT, left_payload, lobby_revision)
	_broadcast_lobby_updated()
	if target_peer > 0:
		_session.kick_peer_delayed(target_peer)
	_log("Администратор исключил игрока: admin_id=%d, target_id=%d, name=%s, state=%s" % [pid, target_id, target_name, state])


func _kick_player_in_game(pid: int, target_id: int, target_name: String, target_peer: int) -> void:
	var rev := _revision()
	game.abort()
	state = NetworkProtocol.LOBBY_STATE_LOBBY
	_removal_timers.clear()
	_cancel_removal(target_id)
	registry.remove_player(target_id)
	registry.compact_seats()
	registry.reset_ready()
	registry.reassign_owner()
	lobby_revision += 1
	var left_payload := {
		"player_id": target_id,
		"name": target_name,
		"reason": "kicked",
	}
	if target_peer > 0:
		_send(target_peer, NetworkProtocol.S2C_PLAYER_LEFT, left_payload, lobby_revision)
	for e in registry.get_connected_entries():
		var peer := int(e["peer_id"])
		_send(peer, NetworkProtocol.S2C_GAME_ABORTED, {
			"reason": "player_kicked",
			"message": MSG_ABORT_PLAYER_KICKED,
		}, rev)
		_send(peer, NetworkProtocol.S2C_PLAYER_LEFT, left_payload, lobby_revision)
	_broadcast_lobby_updated()
	if target_peer > 0:
		_session.kick_peer_delayed(target_peer)
	_log("Администратор исключил игрока в партии: admin_id=%d, target_id=%d, name=%s — партия отменена" % [pid, target_id, target_name])


func _do_rematch() -> void:
	game.clear()
	registry.reset_ready()
	registry.reassign_owner()
	state = NetworkProtocol.LOBBY_STATE_LOBBY
	lobby_revision += 1
	_log("Реванш: комната возвращена в лобби (игроков=%d)" % registry.count())
	for e in registry.get_connected_entries():
		var pid := int(e["player_id"])
		_send(int(e["peer_id"]), NetworkProtocol.S2C_SESSION_RESET, {
			"lobby": lobby.build_lobby_view(pid),
			"reason": "rematch",
		}, lobby_revision)


func _handle_game_action(pid: int, request: Dictionary, mtype: String, rid: int) -> void:
	if state == NetworkProtocol.LOBBY_STATE_FINISHED:
		send_action_rejected(pid, rid, NetworkProtocol.ERR_GAME_OVER, "")
		return
	if state != NetworkProtocol.LOBBY_STATE_IN_GAME or not game.is_active():
		send_action_rejected(pid, rid, NetworkProtocol.ERR_GAME_NOT_RUNNING, "")
		return
	game.handle_action(pid, request, mtype)


## Callback from GameServerController right before GAME_FINISHED is fanned out.
func on_game_finished(result: Dictionary) -> void:
	state = NetworkProtocol.LOBBY_STATE_FINISHED
	lobby_revision += 1
	_removal_timers.clear()
	registry.reassign_owner()
	_log("Партия завершена: причина=%s, победившая команда=%s, победители=%s" % [
		str(result.get("reason", "")),
		str(result.get("winner_team", "")),
		str(result.get("winner_player_ids", [])),
	])


func _handle_leave(pid: int, entry: Dictionary) -> void:
	var peer_id := int(entry["peer_id"])
	var player_name := str(entry["name"])
	_cancel_removal(pid)
	_log("Игрок покинул сессию: %s (player_id=%d, peer_id=%d, state=%s)" % [player_name, pid, peer_id, state])
	if state == NetworkProtocol.LOBBY_STATE_IN_GAME and game.is_active():
		var rev := _revision()
		game.abort()
		state = NetworkProtocol.LOBBY_STATE_LOBBY
		_removal_timers.clear()
		registry.remove_player(pid)
		registry.compact_seats()
		registry.reset_ready()
		registry.reassign_owner()
		lobby_revision += 1
		for e in registry.get_connected_entries():
			_send(int(e["peer_id"]), NetworkProtocol.S2C_GAME_ABORTED, {
				"reason": "player_left",
				"message": MSG_ABORT_PLAYER_LEFT,
			}, rev)
		_broadcast_lobby_updated()
		if peer_id > 0:
			_session.kick_peer(peer_id)
		return
	# LOBBY or FINISHED
	registry.remove_player(pid)
	registry.compact_seats()
	if registry.is_empty():
		_reset_empty_room()
	else:
		registry.reassign_owner()
		lobby_revision += 1
	for e in registry.get_connected_entries():
		_send(int(e["peer_id"]), NetworkProtocol.S2C_PLAYER_LEFT, {
			"player_id": pid,
			"name": player_name,
			"reason": "left",
		}, lobby_revision)
	_broadcast_lobby_updated()
	if peer_id > 0:
		_session.kick_peer(peer_id)


# ---------------------------------------------------------------------------
# Disconnects / reconnect grace
# ---------------------------------------------------------------------------

func handle_disconnect(peer_id: int) -> void:
	var entry: Dictionary = registry.get_by_peer(peer_id)
	if entry.is_empty():
		return
	var pid := int(entry["player_id"])
	if state == NetworkProtocol.LOBBY_STATE_IN_GAME and game.is_active():
		_handle_disconnect_in_game(pid, entry, peer_id)
	else:
		_handle_disconnect_outside_game(pid, entry, peer_id)


func _handle_disconnect_in_game(pid: int, entry: Dictionary, peer_id: int) -> void:
	var player_name := str(entry["name"])
	var now := Time.get_ticks_msec()
	var grace_ms := int(round(maxf(_grace_seconds, 0.0) * 1000.0))
	var deadline := now + grace_ms
	registry.mark_disconnected(pid, deadline)
	_log("Игрок отключился в партии: %s (player_id=%d, peer_id=%d), тайм-аут %d с" % [player_name, pid, peer_id, _grace_seconds])
	var rev := _revision()
	for e in registry.get_connected_entries():
		_send(int(e["peer_id"]), NetworkProtocol.S2C_PLAYER_DISCONNECTED, {
			"player_id": pid,
			"name": player_name,
			"reconnect_deadline_ms": deadline,
		}, rev)
	_broadcast_game_updated([], rev)
	_start_removal_timer(pid, _grace_seconds)


func _start_removal_timer(pid: int, seconds: float) -> void:
	_timer_counter += 1
	var gen := _timer_counter
	_removal_timers[pid] = gen
	_session.create_timer(maxf(seconds, 0.01), _on_reconnect_timeout.bind(pid, gen))


func _cancel_removal(pid: int) -> void:
	_removal_timers.erase(pid)


func _on_reconnect_timeout(pid: int, gen: int) -> void:
	if is_shutting_down():
		return
	if int(_removal_timers.get(pid, -1)) != gen:
		return
	_removal_timers.erase(pid)
	var entry: Dictionary = registry.get_entry(pid)
	if entry.is_empty() or bool(entry["connected"]):
		return
	if state != NetworkProtocol.LOBBY_STATE_IN_GAME or not game.is_active():
		return
	var now := Time.get_ticks_msec()
	var expires := int(entry.get("token_expires_ms", 0))
	if expires > 0 and now < expires:
		_start_removal_timer(pid, float(expires - now) / 1000.0)
		return
	var player_name := str(entry["name"])
	var rev := _revision()
	_log("Игрок не вернулся в партию: %s (player_id=%d) — партия отменена" % [player_name, pid])
	game.abort()
	state = NetworkProtocol.LOBBY_STATE_LOBBY
	_removal_timers.clear()
	registry.remove_player(pid)
	registry.compact_seats()
	registry.reset_ready()
	registry.reassign_owner()
	lobby_revision += 1
	for e in registry.get_connected_entries():
		_send(int(e["peer_id"]), NetworkProtocol.S2C_GAME_ABORTED, {
			"reason": "reconnect_timeout",
			"message": MSG_ABORT_RECONNECT_TIMEOUT,
		}, rev)
	_broadcast_lobby_updated()


func _handle_disconnect_outside_game(pid: int, entry: Dictionary, peer_id: int) -> void:
	var player_name := str(entry["name"])
	_cancel_removal(pid)
	registry.remove_player(pid)
	registry.compact_seats()
	_log("Игрок отключился: %s (player_id=%d, peer_id=%d, state=%s)" % [player_name, pid, peer_id, state])
	if registry.is_empty():
		_reset_empty_room()
	else:
		registry.reassign_owner()
		lobby_revision += 1
	for e in registry.get_connected_entries():
		_send(int(e["peer_id"]), NetworkProtocol.S2C_PLAYER_LEFT, {
			"player_id": pid,
			"name": player_name,
			"reason": "disconnected",
		}, lobby_revision)
	_broadcast_lobby_updated()


func _reset_empty_room() -> void:
	game.clear()
	state = NetworkProtocol.LOBBY_STATE_LOBBY
	_removal_timers.clear()
	registry.reset_ready()
	registry.compact_seats()
	registry.set_owner(0)
	lobby_revision += 1


# ---------------------------------------------------------------------------
# Sending helpers
# ---------------------------------------------------------------------------

func send_to_player(player_id: int, msg_type: String, payload: Dictionary, state_revision: int) -> int:
	var entry: Dictionary = registry.get_entry(player_id)
	if entry.is_empty() or not bool(entry["connected"]):
		return 0
	var peer_id := int(entry["peer_id"])
	if peer_id <= 0:
		return 0
	return _session.send_to_peer(peer_id, msg_type, payload, state_revision)


func send_action_rejected(player_id: int, request_id: int, code: String, message: String) -> void:
	var msg := message if message != "" else NetworkProtocol.describe_error(code)
	send_to_player(player_id, NetworkProtocol.S2C_ACTION_REJECTED, {
		"request_id": request_id,
		"code": code,
		"message": msg,
	}, _revision())


func _send(peer_id: int, msg_type: String, payload: Dictionary, state_revision: int) -> int:
	if peer_id <= 0:
		return 0
	return _session.send_to_peer(peer_id, msg_type, payload, state_revision)


func _broadcast_lobby_updated() -> void:
	for e in registry.get_connected_entries():
		var pid := int(e["player_id"])
		_send(int(e["peer_id"]), NetworkProtocol.S2C_LOBBY_UPDATED, {"lobby": lobby.build_lobby_view(pid)}, lobby_revision)


func _broadcast_game_updated(events: Array, rev: int) -> void:
	if game.get_state() == null:
		return
	for e in registry.get_connected_entries():
		var pid := int(e["player_id"])
		_send(int(e["peer_id"]), NetworkProtocol.S2C_GAME_STATE_UPDATED, {"view": game.build_current_view(pid), "events": events}, rev)


func _revision() -> int:
	if state == NetworkProtocol.LOBBY_STATE_IN_GAME and game != null and game.get_state() != null:
		return int(game.get_state().revision)
	return lobby_revision


func _log(msg: String) -> void:
	if _session != null:
		_session.log_info(msg)


func _log_verbose(msg: String) -> void:
	if _session != null:
		_session.log_verbose(msg)


## Public verbose log helper for delegates (GameServerController).
func log_verbose(msg: String) -> void:
	_log_verbose(msg)


static func _generate_session_id() -> String:
	var c := Crypto.new()
	return "srv-" + c.generate_random_bytes(4).hex_encode()
