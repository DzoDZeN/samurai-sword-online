extends RefCounted
## Lobby logic: ready flags, start conditions and personal LobbyView
## (see docs/network-protocol.md §5.1). Delegates player data to PlayerRegistry
## and reads session state through its owner (SessionController).

const NetworkProtocol = preload("res://scripts/network/network_protocol.gd")

var _registry = null
var _session = null


func setup(registry, session) -> void:
	_registry = registry
	_session = session


func set_ready(player_id: int, ready: bool) -> bool:
	return _registry.set_ready(player_id, ready)


func reset_ready() -> void:
	_registry.reset_ready()


func all_ready() -> bool:
	return _registry.all_ready()


## Checks whether player_id may start the match right now.
## Returns {ok: bool, code: String, message: String}.
func can_start(player_id: int) -> Dictionary:
	if _session.state == NetworkProtocol.LOBBY_STATE_IN_GAME:
		return _fail(NetworkProtocol.ERR_GAME_ALREADY_RUNNING)
	if _session.state != NetworkProtocol.LOBBY_STATE_LOBBY:
		return _fail(NetworkProtocol.ERR_NOT_IN_LOBBY, "Партия уже завершена. Дождитесь реванша или покиньте комнату.")
	if not _registry.has_player(player_id):
		return _fail(NetworkProtocol.ERR_NOT_IN_SESSION)
	if not _registry.is_owner(player_id):
		return _fail(NetworkProtocol.ERR_NOT_OWNER)
	var n: int = _registry.count()
	var is_admin: bool = _registry.is_admin(player_id)
	if is_admin:
		# Admin may start a test match with any player count (1..MAX) and
		# without waiting for ready flags.
		if n < 1:
			return {
				"ok": false,
				"code": NetworkProtocol.ERR_CANNOT_START,
				"message": "В комнате нет игроков.",
			}
		if n > NetworkProtocol.MAX_PLAYERS:
			return {
				"ok": false,
				"code": NetworkProtocol.ERR_CANNOT_START,
				"message": "Слишком много игроков: максимум %d, сейчас %d." % [NetworkProtocol.MAX_PLAYERS, n],
			}
		return {"ok": true, "code": "", "message": ""}
	if n < NetworkProtocol.MIN_PLAYERS:
		return {
			"ok": false,
			"code": NetworkProtocol.ERR_CANNOT_START,
			"message": "Недостаточно игроков: нужно минимум %d, сейчас %d." % [NetworkProtocol.MIN_PLAYERS, n],
		}
	if n > NetworkProtocol.MAX_PLAYERS:
		return {
			"ok": false,
			"code": NetworkProtocol.ERR_CANNOT_START,
			"message": "Слишком много игроков: максимум %d, сейчас %d." % [NetworkProtocol.MAX_PLAYERS, n],
		}
	if not _registry.all_ready():
		return {
			"ok": false,
			"code": NetworkProtocol.ERR_CANNOT_START,
			"message": "Не все игроки готовы к игре.",
		}
	return {"ok": true, "code": "", "message": ""}


## Checks whether player_id may remove all other players from the lobby.
## Returns {ok: bool, code: String, message: String}.
func can_kick_all(player_id: int) -> Dictionary:
	if _session.state != NetworkProtocol.LOBBY_STATE_LOBBY:
		return _fail(NetworkProtocol.ERR_NOT_IN_LOBBY, "Исключить всех можно только в лобби.")
	if not _registry.has_player(player_id):
		return _fail(NetworkProtocol.ERR_NOT_IN_SESSION)
	if not _registry.is_owner(player_id):
		return _fail(NetworkProtocol.ERR_NOT_OWNER)
	return {"ok": true, "code": "", "message": ""}


## Checks whether player_id (admin) may kick target_player_id.
## Returns {ok: bool, code: String, message: String}.
func can_kick_player(player_id: int, target_player_id: int) -> Dictionary:
	if not _registry.has_player(player_id):
		return _fail(NetworkProtocol.ERR_NOT_IN_SESSION)
	if not _registry.is_admin(player_id):
		return _fail(NetworkProtocol.ERR_NOT_ADMIN)
	if target_player_id <= 0 or not _registry.has_player(target_player_id):
		return {"ok": false, "code": NetworkProtocol.ERR_INVALID_TARGET, "message": "Игрок не найден."}
	if target_player_id == player_id:
		return {"ok": false, "code": NetworkProtocol.ERR_INVALID_TARGET, "message": "Нельзя исключить самого себя."}
	return {"ok": true, "code": "", "message": ""}


## Personal LobbyView for viewer_id (docs/network-protocol.md §5.1).
func build_lobby_view(viewer_id: int) -> Dictionary:
	var owner_id: int = _registry.get_owner_id()
	var players_out: Array = []
	for entry in _registry.get_entries_in_seat_order():
		players_out.append({
			"player_id": int(entry["player_id"]),
			"name": str(entry["name"]),
			"seat": int(entry["seat"]),
			"ready": bool(entry["ready"]),
			"is_owner": int(entry["player_id"]) == owner_id,
			"connected": bool(entry["connected"]),
		})
	var me: Dictionary = _registry.get_entry(viewer_id)
	var you := {
		"player_id": viewer_id,
		"seat": int(me.get("seat", 0)),
		"is_owner": viewer_id > 0 and owner_id == viewer_id,
		"is_admin": _registry.is_admin(viewer_id),
		"ready": bool(me.get("ready", false)),
	}
	var can_start_personal: bool = (
		viewer_id > 0
		and owner_id == viewer_id
		and _session.state == NetworkProtocol.LOBBY_STATE_LOBBY
		and bool(can_start(viewer_id)["ok"])
	)
	return {
		"state": _session.state,
		"session_id": _session.session_id,
		"lobby_revision": _session.lobby_revision,
		"owner_id": owner_id if owner_id > 0 else null,
		"min_players": NetworkProtocol.MIN_PLAYERS,
		"max_players": NetworkProtocol.MAX_PLAYERS,
		"can_start": can_start_personal,
		"players": players_out,
		"you": you,
	}


func _fail(code: String, message: String = "") -> Dictionary:
	return {
		"ok": false,
		"code": code,
		"message": message if message != "" else NetworkProtocol.describe_error(code),
	}
