extends Node
## Autoload "Net": transport wrapper and the only RPC endpoint (/root/Net).
## Server side: receives _c2s envelopes, validates them and emits envelope_received_from_peer.
## Client side: receives _s2c envelopes, validates them and emits envelope_received.
## See docs/network-protocol.md.

const NetworkProtocol = preload("res://scripts/network/network_protocol.gd")
const EnetTransport = preload("res://scripts/network/enet_transport.gd")

signal peer_connected(peer_id: int)
signal peer_disconnected(peer_id: int)
signal connected_to_server
signal connection_failed
signal server_disconnected
## Server side: a valid request envelope arrived from peer_id.
signal envelope_received_from_peer(peer_id: int, request: Dictionary)
## A malformed/oversized/incompatible envelope was dropped.
signal envelope_rejected(peer_id: int, code: String, message: String, request_id: int)
## Client side: a valid event envelope arrived from the server.
signal envelope_received(event: Dictionary)
## Client side: sequence_id gap detected (expected vs received).
signal sequence_gap(expected_sequence: int, received_sequence: int)

var _transport: EnetTransport = null
var _server_mode := false
var _active := false
var _next_event_id := 0
var _next_request_id := 0
var _sequence_by_peer: Dictionary = {}
var _last_server_sequence := 0


func _ready() -> void:
	_transport = EnetTransport.new()
	_transport.setup(get_tree())
	_transport.peer_connected.connect(_on_transport_peer_connected)
	_transport.peer_disconnected.connect(_on_transport_peer_disconnected)
	_transport.connected_to_server.connect(_on_transport_connected_to_server)
	_transport.connection_failed.connect(_on_transport_connection_failed)
	_transport.server_disconnected.connect(_on_transport_server_disconnected)


# --- Lifecycle ---

## Starts hosting a server on the given UDP port. Returns OK or an Error.
func host_server(port: int, max_clients: int = NetworkProtocol.MAX_CLIENTS) -> Error:
	if _active:
		close()
	_server_mode = true
	_next_event_id = 0
	_next_request_id = 0
	_sequence_by_peer.clear()
	_last_server_sequence = 0
	var err: Error = _transport.host(port, max_clients)
	if err != OK:
		_server_mode = false
		return err
	_active = true
	return OK


## Starts connecting to a server. connected_to_server / connection_failed follow asynchronously.
func connect_to_server(address: String, port: int) -> Error:
	if _active:
		close()
	_server_mode = false
	_next_request_id = 0
	_last_server_sequence = 0
	var err: Error = _transport.join(address, port)
	if err != OK:
		return err
	_active = true
	return OK


## Closes the peer (server: disconnects all clients, client: disconnects from server).
func close() -> void:
	_transport.close()
	_active = false
	_server_mode = false
	_sequence_by_peer.clear()


func is_server_mode() -> bool:
	return _server_mode


func is_active() -> bool:
	return _active and _transport.has_peer()


func is_online() -> bool:
	return _active and _transport.is_online()


func get_peers() -> PackedInt32Array:
	if not _active:
		return PackedInt32Array()
	return _transport.get_peers()


func get_next_request_id() -> int:
	return _next_request_id


# --- Sending ---

## Client -> server. Returns the assigned request_id, or 0 when not connected.
func send_to_server(msg_type: String, payload: Dictionary, session_id: String = "", expected_revision: int = 0) -> int:
	if _server_mode or not _active or not _transport.is_online():
		return 0
	_next_request_id += 1
	var rid := _next_request_id
	var envelope := NetworkProtocol.make_request(msg_type, payload, rid, session_id, expected_revision)
	rpc_id(NetworkProtocol.SERVER_PEER_ID, "_c2s", envelope)
	return rid


## Server -> one peer. Returns the assigned event_id, or 0 when the peer is not connected.
func send_to_peer(peer_id: int, msg_type: String, payload: Dictionary, state_revision: int = 0) -> int:
	if not _server_mode or not _active or peer_id <= NetworkProtocol.SERVER_PEER_ID:
		return 0
	if not _transport.get_peers().has(peer_id) or not _transport.is_peer_connected(peer_id):
		return 0
	_next_event_id += 1
	var eid := _next_event_id
	var seq: int = int(_sequence_by_peer.get(peer_id, 0)) + 1
	_sequence_by_peer[peer_id] = seq
	var envelope := NetworkProtocol.make_event(msg_type, payload, eid, seq, state_revision)
	rpc_id(peer_id, "_s2c", envelope)
	return eid


## Server -> several peers (same payload, individual sequence ids). Returns number sent.
func broadcast(peer_ids: Array, msg_type: String, payload: Dictionary, state_revision: int = 0) -> int:
	var sent := 0
	for peer_id in peer_ids:
		if send_to_peer(int(peer_id), msg_type, payload, state_revision) > 0:
			sent += 1
	return sent


## Server: disconnects one client. With now=false ENet flushes queued reliable packets first.
func disconnect_peer(peer_id: int, now: bool = false) -> void:
	if _server_mode:
		_transport.disconnect_peer(peer_id, now)


# --- RPC endpoints ---

@rpc("any_peer", "call_remote", "reliable", NetworkProtocol.RPC_C2S_CHANNEL)
func _c2s(envelope: Dictionary) -> void:
	if not _server_mode or not _active:
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender <= NetworkProtocol.SERVER_PEER_ID:
		return
	var size := NetworkProtocol.byte_size(envelope)
	if size > NetworkProtocol.MAX_MESSAGE_BYTES:
		envelope_rejected.emit(sender, NetworkProtocol.ERR_BAD_REQUEST, "Слишком большое сообщение.", 0)
		return
	var result: Dictionary = NetworkProtocol.validate_request(envelope, size)
	if not result["ok"]:
		envelope_rejected.emit(sender, str(result["code"]), str(result["message"]), int(result.get("request_id", 0)))
		return
	envelope_received_from_peer.emit(sender, result)


@rpc("authority", "call_remote", "reliable", NetworkProtocol.RPC_S2C_CHANNEL)
func _s2c(envelope: Dictionary) -> void:
	if _server_mode:
		return
	var size := NetworkProtocol.byte_size(envelope)
	if size > NetworkProtocol.MAX_MESSAGE_BYTES:
		envelope_rejected.emit(NetworkProtocol.SERVER_PEER_ID, NetworkProtocol.ERR_BAD_REQUEST, "Слишком большое сообщение от сервера.", 0)
		return
	var result: Dictionary = NetworkProtocol.validate_event(envelope, size)
	if not result["ok"]:
		envelope_rejected.emit(NetworkProtocol.SERVER_PEER_ID, str(result["code"]), str(result["message"]), 0)
		return
	var seq: int = int(result["sequence_id"])
	if seq != _last_server_sequence + 1:
		sequence_gap.emit(_last_server_sequence + 1, seq)
	_last_server_sequence = seq
	envelope_received.emit(result)


# --- Transport signal forwarding ---

func _on_transport_peer_connected(peer_id: int) -> void:
	peer_connected.emit(peer_id)


func _on_transport_peer_disconnected(peer_id: int) -> void:
	_sequence_by_peer.erase(peer_id)
	peer_disconnected.emit(peer_id)


func _on_transport_connected_to_server() -> void:
	connected_to_server.emit()


func _on_transport_connection_failed() -> void:
	_active = false
	_transport.close()
	connection_failed.emit()


func _on_transport_server_disconnected() -> void:
	_active = false
	_transport.close()
	server_disconnected.emit()
