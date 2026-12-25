extends RefCounted
## Client-side connection state machine: idle -> connecting -> joining -> joined.
## Owns Net.connect_to_server, JOIN_REQUEST/JOIN_ACCEPTED/JOIN_REJECTED handling,
## connect/join timeouts and transport-loss detection.
## Used by ClientController; UI never talks to this class directly.

const NetworkProtocol = preload("res://scripts/network/network_protocol.gd")

signal state_changed(state: String, message: String)
signal join_accepted(payload: Dictionary)
signal join_rejected(code: String, message: String)
signal connection_lost(reason: String)

const STATE_IDLE := "idle"
const STATE_CONNECTING := "connecting"
const STATE_JOINING := "joining"
const STATE_JOINED := "joined"

const CONNECT_TIMEOUT_SECONDS := 10.0
const JOIN_TIMEOUT_SECONDS := 10.0

var _state: String = STATE_IDLE
var _generation: int = 0
var _pending_join: Dictionary = {}
var _bound: bool = false


func _init() -> void:
	_bind()


func _bind() -> void:
	if _bound:
		return
	Net.connected_to_server.connect(_on_connected_to_server)
	Net.connection_failed.connect(_on_connection_failed)
	Net.server_disconnected.connect(_on_server_disconnected)
	Net.envelope_received.connect(_on_envelope)
	_bound = true


func dispose() -> void:
	if _bound:
		if Net.connected_to_server.is_connected(_on_connected_to_server):
			Net.connected_to_server.disconnect(_on_connected_to_server)
		if Net.connection_failed.is_connected(_on_connection_failed):
			Net.connection_failed.disconnect(_on_connection_failed)
		if Net.server_disconnected.is_connected(_on_server_disconnected):
			Net.server_disconnected.disconnect(_on_server_disconnected)
		if Net.envelope_received.is_connected(_on_envelope):
			Net.envelope_received.disconnect(_on_envelope)
		_bound = false
	_generation += 1
	_state = STATE_IDLE


func get_state() -> String:
	return _state


## Starts a new connection. resume_info is null or {player_id, token}.
## admin_password is optional: non-empty requests an admin login (bypasses invite password).
func start_connection(address: String, port: int, player_name: String, password: String, resume_info: Variant, admin_password: String = "") -> void:
	if _state != STATE_IDLE:
		disconnect_local()
	_generation += 1
	var gen := _generation
	_pending_join = {
		"player_name": player_name,
		"password": password,
		"resume": resume_info,
		"admin_password": admin_password,
	}
	_state = STATE_CONNECTING
	state_changed.emit(_state, "")
	var err: Error = Net.connect_to_server(address, port)
	if err != OK:
		_fail(gen, "CONNECTION_FAILED", "Не удалось подключиться к серверу.")
		return
	_schedule_timeout(gen, CONNECT_TIMEOUT_SECONDS, STATE_CONNECTING, "CONNECTION_TIMEOUT", "Сервер не отвечает. Проверьте адрес и порт.")


## Local disconnect without emitting connection_lost.
func disconnect_local() -> void:
	_generation += 1
	var was := _state
	_state = STATE_IDLE
	_pending_join = {}
	if was != STATE_IDLE or Net.is_active():
		Net.close()
	if was != STATE_IDLE:
		state_changed.emit(STATE_IDLE, "")


# --- Net signal handlers ---

func _on_connected_to_server() -> void:
	if _state != STATE_CONNECTING:
		return
	var gen := _generation
	_state = STATE_JOINING
	state_changed.emit(STATE_JOINING, "")
	var rid := Net.send_to_server(NetworkProtocol.C2S_JOIN_REQUEST, _pending_join, "", 0)
	if rid <= 0:
		_fail(gen, "CONNECTION_FAILED", "Не удалось отправить запрос на вход.")
		return
	_schedule_timeout(gen, JOIN_TIMEOUT_SECONDS, STATE_JOINING, "JOIN_TIMEOUT", "Сервер не ответил на запрос входа.")


func _on_connection_failed() -> void:
	if _state != STATE_CONNECTING:
		return
	_fail(_generation, "CONNECTION_FAILED", "Не удалось подключиться к серверу.")


func _on_server_disconnected() -> void:
	if _state == STATE_JOINED:
		_generation += 1
		_state = STATE_IDLE
		connection_lost.emit("server_lost")
		return
	if _state == STATE_CONNECTING or _state == STATE_JOINING:
		_fail(_generation, "CONNECTION_FAILED", "Соединение с сервером потеряно.")


func _on_envelope(envelope: Dictionary) -> void:
	if _state != STATE_JOINING:
		return
	var msg_type := str(envelope.get("type", ""))
	var payload: Dictionary = envelope.get("payload", {})
	match msg_type:
		NetworkProtocol.S2C_JOIN_ACCEPTED:
			_generation += 1
			_state = STATE_JOINED
			_pending_join = {}
			state_changed.emit(STATE_JOINED, "")
			join_accepted.emit(payload.duplicate(true))
		NetworkProtocol.S2C_JOIN_REJECTED:
			var code := str(payload.get("code", NetworkProtocol.ERR_BAD_REQUEST))
			var msg := str(payload.get("message", NetworkProtocol.describe_error(code)))
			_fail(_generation, code, msg)
		NetworkProtocol.S2C_ERROR:
			var code2 := str(payload.get("code", NetworkProtocol.ERR_BAD_REQUEST))
			var msg2 := str(payload.get("message", NetworkProtocol.describe_error(code2)))
			_fail(_generation, code2, msg2)


# --- Internals ---

func _fail(gen: int, code: String, message: String) -> void:
	if gen != _generation:
		return
	_generation += 1
	_state = STATE_IDLE
	_pending_join = {}
	Net.close()
	join_rejected.emit(code, message)
	state_changed.emit(STATE_IDLE, message)


func _schedule_timeout(gen: int, seconds: float, expected_state: String, code: String, message: String) -> void:
	var tree := Net.get_tree()
	if tree == null:
		return
	var timer := tree.create_timer(seconds, true, false, true)
	if timer != null:
		timer.timeout.connect(_on_timeout.bind(gen, expected_state, code, message))


func _on_timeout(gen: int, expected_state: String, code: String, message: String) -> void:
	if gen != _generation:
		return
	if _state != expected_state:
		return
	_fail(gen, code, message)
