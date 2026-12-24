extends RefCounted
## Low-level ENet transport wrapper.
## Owns a dedicated SceneMultiplayer instance and installs it for /root so that
## every node in the tree (including the Net autoload) uses it for RPC.

signal peer_connected(peer_id: int)
signal peer_disconnected(peer_id: int)
signal connected_to_server
signal connection_failed
signal server_disconnected

## ENet channels for game traffic (RPC_C2S_CHANNEL, RPC_S2C_CHANNEL and spare).
## Godot adds its 2 system channels on top; explicit value avoids allocating 255.
const CHANNEL_COUNT := 8

var _tree: SceneTree = null
var _mp: SceneMultiplayer = null
var _peer: ENetMultiplayerPeer = null
var _server_mode := false


func setup(tree: SceneTree) -> void:
	_tree = tree
	if _mp == null:
		_mp = SceneMultiplayer.new()
		# Classic client-server: the server never relays broadcasts between clients.
		_mp.set_server_relay_enabled(false)
		_mp.peer_connected.connect(_on_peer_connected)
		_mp.peer_disconnected.connect(_on_peer_disconnected)
		_mp.connected_to_server.connect(_on_connected_to_server)
		_mp.connection_failed.connect(_on_connection_failed)
		_mp.server_disconnected.connect(_on_server_disconnected)
	if _tree != null:
		_tree.set_multiplayer(_mp, ^"/root")


func host(port: int, max_clients: int) -> Error:
	close()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, max_clients, CHANNEL_COUNT)
	if err != OK:
		return err
	_server_mode = true
	_peer = peer
	_mp.multiplayer_peer = peer
	return OK


func join(address: String, port: int) -> Error:
	close()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, port, CHANNEL_COUNT)
	if err != OK:
		return err
	_server_mode = false
	_peer = peer
	_mp.multiplayer_peer = peer
	return OK


func close() -> void:
	if _mp != null and _mp.multiplayer_peer != null:
		if _mp.multiplayer_peer is ENetMultiplayerPeer:
			_mp.multiplayer_peer.close()
		_mp.multiplayer_peer = null
	_peer = null
	_server_mode = false


func disconnect_peer(peer_id: int, now: bool = false) -> void:
	if _peer != null and _mp != null and _mp.multiplayer_peer == _peer:
		_peer.disconnect_peer(peer_id, now)


func is_server() -> bool:
	return _server_mode and _peer != null


func has_peer() -> bool:
	return _peer != null and _mp != null and _mp.multiplayer_peer == _peer


func is_online() -> bool:
	return has_peer() and _peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func get_peers() -> PackedInt32Array:
	if _mp == null or not has_peer():
		return PackedInt32Array()
	return _mp.get_peers()


func get_multiplayer() -> SceneMultiplayer:
	return _mp


## True when ENet peer exists and its state is CONNECTED (not yet disconnecting).
func is_peer_connected(peer_id: int) -> bool:
	if _peer == null or _mp == null or _mp.multiplayer_peer != _peer or peer_id <= 0:
		return false
	var packet_peer: ENetPacketPeer = _peer.get_peer(peer_id)
	return packet_peer != null and packet_peer.get_state() == ENetPacketPeer.STATE_CONNECTED


func _on_peer_connected(peer_id: int) -> void:
	peer_connected.emit(peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	peer_disconnected.emit(peer_id)


func _on_connected_to_server() -> void:
	connected_to_server.emit()


func _on_connection_failed() -> void:
	connection_failed.emit()


func _on_server_disconnected() -> void:
	server_disconnected.emit()
