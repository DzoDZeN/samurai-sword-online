extends Node
## Transport-level server state: connected peers, JOIN timeout, per-IP JOIN rate
## limiting, envelope routing, violation counting, sending helpers and timers.
## Owns the single SessionController.

const NetworkProtocol = preload("res://scripts/network/network_protocol.gd")
const SessionController = preload("res://scripts/server/session_controller.gd")

var _config: Dictionary = {}
var _controller = null
var _peers: Dictionary = {}       # peer_id:int -> {ip, connected_at_ms, joined, violations, player_id, kicked}
var _ip_attempts: Dictionary = {} # ip:String -> Array[int] (ticks msec)
var _verbose: bool = false
var _shutting_down: bool = false
var _signals_connected: bool = false


func setup(config: Dictionary) -> void:
	_config = config.duplicate(true)
	_verbose = bool(_config.get("verbose", false))
	_shutting_down = false
	_peers.clear()
	_ip_attempts.clear()
	_controller = SessionController.new()
	_controller.setup(self, _config)
	if not _signals_connected:
		Net.peer_connected.connect(_on_peer_connected)
		Net.peer_disconnected.connect(_on_peer_disconnected)
		Net.envelope_received_from_peer.connect(_on_envelope)
		Net.envelope_rejected.connect(_on_envelope_rejected)
		_signals_connected = true


func is_shutting_down() -> bool:
	return _shutting_down


func get_controller():
	return _controller


func get_peer_ip(peer_id: int) -> String:
	if _peers.has(peer_id):
		return str(_peers[peer_id].get("ip", "unknown"))
	return _get_remote_ip(peer_id)


## Stops reacting to Net signals (called before Net.close() on shutdown).
func shutdown() -> void:
	if _shutting_down:
		return
	_shutting_down = true
	if _signals_connected:
		if Net.peer_connected.is_connected(_on_peer_connected):
			Net.peer_connected.disconnect(_on_peer_connected)
		if Net.peer_disconnected.is_connected(_on_peer_disconnected):
			Net.peer_disconnected.disconnect(_on_peer_disconnected)
		if Net.envelope_received_from_peer.is_connected(_on_envelope):
			Net.envelope_received_from_peer.disconnect(_on_envelope)
		if Net.envelope_rejected.is_connected(_on_envelope_rejected):
			Net.envelope_rejected.disconnect(_on_envelope_rejected)
		_signals_connected = false


# ---------------------------------------------------------------------------
# Net signal handlers
# ---------------------------------------------------------------------------

func _on_peer_connected(peer_id: int) -> void:
	if _shutting_down:
		return
	var ip := _get_remote_ip(peer_id)
	_peers[peer_id] = {
		"ip": ip,
		"connected_at_ms": Time.get_ticks_msec(),
		"joined": false,
		"violations": 0,
		"player_id": 0,
		"kicked": false,
	}
	log_verbose("peer подключился: peer_id=%d ip=%s" % [peer_id, ip])
	var timeout := float(_config.get("join_timeout", NetworkProtocol.JOIN_TIMEOUT_SECONDS))
	create_timer(maxf(timeout, 0.01), _on_join_timeout.bind(peer_id))


func _on_join_timeout(peer_id: int) -> void:
	if _shutting_down:
		return
	var peer: Variant = _peers.get(peer_id, null)
	if peer == null:
		return
	if bool(peer["joined"]) or bool(peer["kicked"]):
		return
	peer["kicked"] = true
	log_info("peer не вошёл за отведённое время: peer_id=%d ip=%s — отключение" % [peer_id, str(peer["ip"])])
	Net.disconnect_peer(peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	var peer: Variant = _peers.get(peer_id, null)
	_peers.erase(peer_id)
	if _shutting_down:
		return
	var was_joined := peer != null and bool(peer["joined"]) and not bool(peer["kicked"])
	if peer != null:
		log_verbose("peer отключился: peer_id=%d ip=%s joined=%s" % [peer_id, str(peer["ip"]), str(bool(peer["joined"]))])
	if was_joined and _controller != null:
		_controller.handle_disconnect(peer_id)


func _on_envelope_rejected(peer_id: int, code: String, message: String, request_id: int) -> void:
	if _shutting_down:
		return
	var peer: Variant = _peers.get(peer_id, null)
	if peer != null and bool(peer["kicked"]):
		return
	var rid := int(request_id)
	send_error(peer_id, code, message, rid if rid > 0 else 0)
	log_info("Конверт отклонён: peer_id=%d ip=%s code=%s (%s)" % [peer_id, get_peer_ip(peer_id), code, message])
	add_violation(peer_id)


func _on_envelope(peer_id: int, request: Dictionary) -> void:
	if _shutting_down:
		return
	var peer: Variant = _peers.get(peer_id, null)
	if peer == null:
		peer = {
			"ip": _get_remote_ip(peer_id),
			"connected_at_ms": Time.get_ticks_msec(),
			"joined": false,
			"violations": 0,
			"player_id": 0,
			"kicked": false,
		}
		_peers[peer_id] = peer
	if bool(peer["kicked"]):
		return
	var mtype := str(request.get("type", ""))
	if mtype == NetworkProtocol.C2S_JOIN_REQUEST:
		if bool(peer["joined"]):
			# Already joined: controller replies ERROR BAD_REQUEST and counts a violation.
			_controller.handle_join_request(peer_id, request)
			return
		var ip := str(peer["ip"])
		if not _allow_join_attempt(ip):
			log_info("JOIN отклонён: peer_id=%d ip=%s code=%s" % [peer_id, ip, NetworkProtocol.ERR_RATE_LIMITED])
			reject_join(peer_id, NetworkProtocol.ERR_RATE_LIMITED, NetworkProtocol.describe_error(NetworkProtocol.ERR_RATE_LIMITED))
			return
		log_verbose("JOIN_REQUEST: peer_id=%d ip=%s request_id=%d" % [peer_id, ip, int(request.get("request_id", 0))])
		_controller.handle_join_request(peer_id, request)
		return
	if not bool(peer["joined"]):
		var rid := int(request.get("request_id", 0))
		send_error(peer_id, NetworkProtocol.ERR_NOT_IN_SESSION, NetworkProtocol.describe_error(NetworkProtocol.ERR_NOT_IN_SESSION), rid)
		log_verbose("Сообщение %s от не вошедшего peer_id=%d — NOT_IN_SESSION" % [mtype, peer_id])
		add_violation(peer_id)
		return
	_controller.handle_message(peer_id, request)


# ---------------------------------------------------------------------------
# State helpers used by SessionController
# ---------------------------------------------------------------------------

func mark_joined(peer_id: int, player_id: int) -> void:
	var peer: Variant = _peers.get(peer_id, null)
	if peer == null:
		peer = {"ip": _get_remote_ip(peer_id), "connected_at_ms": Time.get_ticks_msec(), "joined": false, "violations": 0, "player_id": 0, "kicked": false}
		_peers[peer_id] = peer
	peer["joined"] = true
	peer["player_id"] = player_id


func add_violation(peer_id: int) -> void:
	if _shutting_down:
		return
	var peer: Variant = _peers.get(peer_id, null)
	if peer == null or bool(peer["kicked"]):
		return
	peer["violations"] = int(peer["violations"]) + 1
	if int(peer["violations"]) >= NetworkProtocol.MAX_VIOLATIONS:
		peer["kicked"] = true
		log_info("Слишком много нарушений: peer_id=%d ip=%s — отключение" % [peer_id, str(peer["ip"])])
		send_error(peer_id, NetworkProtocol.ERR_TOO_MANY_VIOLATIONS, NetworkProtocol.describe_error(NetworkProtocol.ERR_TOO_MANY_VIOLATIONS), 0)
		# Delay the ENet disconnect so the reliable error envelope is delivered first.
		create_timer(maxf(NetworkProtocol.KICK_DELAY_SECONDS, 0.01), _kick_if_kicked.bind(peer_id))


## Sends JOIN_REJECTED, ignores further messages from this peer and disconnects it
## after a short delay (so the reliable reject message is delivered).
func reject_join(peer_id: int, code: String, message: String) -> void:
	var peer: Variant = _peers.get(peer_id, null)
	if peer == null:
		peer = {"ip": _get_remote_ip(peer_id), "connected_at_ms": Time.get_ticks_msec(), "joined": false, "violations": 0, "player_id": 0, "kicked": false}
		_peers[peer_id] = peer
	if bool(peer["kicked"]):
		return
	peer["kicked"] = true
	Net.send_to_peer(peer_id, NetworkProtocol.S2C_JOIN_REJECTED, {"code": code, "message": message}, 0)
	create_timer(maxf(NetworkProtocol.KICK_DELAY_SECONDS, 0.01), _kick_if_kicked.bind(peer_id))


## Marks peer kicked and disconnects it after KICK_DELAY_SECONDS so queued
## reliable messages (e.g. PLAYER_LEFT reason "kicked") are delivered first.
func kick_peer_delayed(peer_id: int) -> void:
	if peer_id <= 0:
		return
	var peer: Variant = _peers.get(peer_id, null)
	if peer == null:
		peer = {
			"ip": _get_remote_ip(peer_id),
			"connected_at_ms": Time.get_ticks_msec(),
			"joined": false,
			"violations": 0,
			"player_id": 0,
			"kicked": false,
		}
		_peers[peer_id] = peer
	if bool(peer["kicked"]):
		return
	peer["kicked"] = true
	create_timer(maxf(NetworkProtocol.KICK_DELAY_SECONDS, 0.01), _kick_if_kicked.bind(peer_id))


## Immediately disconnects a peer (left session / replaced by a new resume connection).
func kick_peer(peer_id: int) -> void:
	if peer_id <= 0:
		return
	if _peers.has(peer_id):
		_peers[peer_id]["kicked"] = true
	Net.disconnect_peer(peer_id)


func _kick_if_kicked(peer_id: int) -> void:
	if _shutting_down:
		return
	if not _peers.has(peer_id):
		return
	if not bool(_peers[peer_id]["kicked"]):
		return
	Net.disconnect_peer(peer_id)


# ---------------------------------------------------------------------------
# Sending helpers
# ---------------------------------------------------------------------------

func send_to_peer(peer_id: int, msg_type: String, payload: Dictionary, state_revision: int = 0) -> int:
	if _shutting_down or peer_id <= 0:
		return 0
	return Net.send_to_peer(peer_id, msg_type, payload, state_revision)


func send_error(peer_id: int, code: String, message: String, request_id: int = 0) -> int:
	var payload := {"code": code, "message": message}
	if request_id > 0:
		payload["request_id"] = request_id
	return Net.send_to_peer(peer_id, NetworkProtocol.S2C_ERROR, payload, 0)


# ---------------------------------------------------------------------------
# Timers / logging / peers
# ---------------------------------------------------------------------------

## One-shot SceneTree timer (ignore_time_scale = true).
func create_timer(seconds: float, callback: Callable) -> void:
	var tree := get_tree()
	if tree == null or not callback.is_valid():
		return
	var timer := tree.create_timer(maxf(seconds, 0.001), true, false, true)
	if timer != null:
		timer.timeout.connect(callback)


func log_info(msg: String) -> void:
	print("[server] " + msg)


func log_verbose(msg: String) -> void:
	if _verbose:
		print("[server] " + msg)


func _allow_join_attempt(ip: String) -> bool:
	var now := Time.get_ticks_msec()
	var window_ms := int(float(_config.get("join_rate_window", NetworkProtocol.JOIN_RATE_WINDOW_SECONDS)) * 1000.0)
	var max_attempts := int(_config.get("join_rate_max", NetworkProtocol.JOIN_RATE_MAX))
	var list: Array = _ip_attempts.get(ip, [])
	while not list.is_empty() and now - int(list[0]) > window_ms:
		list.pop_front()
	list.append(now)
	_ip_attempts[ip] = list
	if max_attempts <= 0:
		return true
	return list.size() <= max_attempts


func _get_remote_ip(peer_id: int) -> String:
	var mp := multiplayer
	if mp == null:
		return "unknown"
	var peer = mp.multiplayer_peer
	if peer is ENetMultiplayerPeer:
		var enet_peer: ENetPacketPeer = (peer as ENetMultiplayerPeer).get_peer(peer_id)
		if enet_peer != null:
			var addr: String = enet_peer.get_remote_address()
			if addr != "":
				return addr
	return "unknown"
