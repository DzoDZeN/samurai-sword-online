extends RefCounted
## Registry of room participants: player_id (monotonic from 1) <-> peer_id,
## name, seat, ready, connected, owner, resume token (never logged) and expiry.
## Seats are stable while a player stays in the registry; they are compacted
## in seat order after departures outside of a running game.

const NetworkProtocol = preload("res://scripts/network/network_protocol.gd")

var _players: Dictionary = {}   # player_id:int -> entry Dictionary
var _next_player_id: int = 1
var _owner_id: int = 0
var _crypto: Crypto = null


func _init() -> void:
	_crypto = Crypto.new()


## Drops all players and resets state (used on session shutdown/tests).
func clear() -> void:
	_players.clear()
	_next_player_id = 1
	_owner_id = 0


func count() -> int:
	return _players.size()


func is_empty() -> bool:
	return _players.is_empty()


## Creates a player entry, assigns player_id/seat/token and binds peer_id.
## Admin players always become the owner while connected.
## Returns the entry (Dictionary reference; do not expose resume_token to clients).
func add_player(player_name: String, peer_id: int, is_admin: bool = false) -> Dictionary:
	var pid := _next_player_id
	_next_player_id += 1
	var entry := {
		"player_id": pid,
		"peer_id": peer_id,
		"name": player_name,
		"name_lower": player_name.to_lower(),
		"seat": _lowest_free_seat(),
		"ready": false,
		"connected": true,
		"is_owner": false,
		"is_admin": is_admin,
		"resume_token": _generate_token(),
		"token_expires_ms": 0,
	}
	_players[pid] = entry
	if is_admin:
		_set_owner(pid)
	elif _owner_id <= 0 or not _players.has(_owner_id) or not bool(_players[_owner_id]["connected"]):
		_set_owner(pid)
	return entry


## Removes a player. Returns the removed entry (with resume_token removed) or {}.
func remove_player(player_id: int) -> Dictionary:
	if not _players.has(player_id):
		return {}
	var entry: Dictionary = _players[player_id]
	_players.erase(player_id)
	var copy: Dictionary = entry.duplicate(true)
	copy.erase("resume_token")
	if _owner_id == player_id:
		_owner_id = 0
		reassign_owner()
	return copy


## Removes the player bound to peer_id. Returns removed entry (without token) or {}.
func remove_by_peer(peer_id: int) -> Dictionary:
	var entry := get_by_peer(peer_id)
	if entry.is_empty():
		return {}
	return remove_player(int(entry["player_id"]))


func has_player(player_id: int) -> bool:
	return _players.has(player_id)


func is_admin(player_id: int) -> bool:
	if not _players.has(player_id):
		return false
	return bool(_players[player_id].get("is_admin", false))


func get_entry(player_id: int) -> Dictionary:
	if _players.has(player_id):
		return _players[player_id]
	return {}


## Returns the entry bound to a connected peer ({} if none).
func get_by_peer(peer_id: int) -> Dictionary:
	if peer_id <= 0:
		return {}
	for entry in _players.values():
		if int(entry["peer_id"]) == peer_id and bool(entry["connected"]):
			return entry
	return {}


func get_player_id_by_peer(peer_id: int) -> int:
	var entry := get_by_peer(peer_id)
	if entry.is_empty():
		return 0
	return int(entry["player_id"])


## Case-insensitive name lookup ({}, if free).
func find_by_name(player_name: String, except_player_id: int = 0) -> Dictionary:
	var needle := player_name.strip_edges().to_lower()
	for entry in _players.values():
		if int(entry["player_id"]) == except_player_id:
			continue
		if str(entry["name_lower"]) == needle:
			return entry
	return {}


func is_name_taken(player_name: String, except_player_id: int = 0) -> bool:
	return not find_by_name(player_name, except_player_id).is_empty()


## All entries in seat order (Array of entry references, ascending seat).
func get_entries_in_seat_order() -> Array:
	var list: Array = _players.values().duplicate()
	list.sort_custom(func(a, b): return int(a["seat"]) < int(b["seat"]))
	return list


## Connected entries in seat order.
func get_connected_entries() -> Array:
	var out: Array = []
	for entry in get_entries_in_seat_order():
		if bool(entry["connected"]) and int(entry["peer_id"]) > 0:
			out.append(entry)
	return out


## Attaches a (possibly new) peer connection to an existing player.
func attach_peer(player_id: int, peer_id: int) -> void:
	if not _players.has(player_id):
		return
	var entry: Dictionary = _players[player_id]
	entry["peer_id"] = peer_id
	entry["connected"] = true
	entry["token_expires_ms"] = 0


## Marks player disconnected: drops peer binding, stores token expiry (0 = none).
func mark_disconnected(player_id: int, token_expires_ms: int = 0) -> void:
	if not _players.has(player_id):
		return
	var entry: Dictionary = _players[player_id]
	entry["peer_id"] = 0
	entry["connected"] = false
	entry["token_expires_ms"] = token_expires_ms


func set_connected(player_id: int, connected: bool, peer_id: int = 0) -> void:
	if not _players.has(player_id):
		return
	var entry: Dictionary = _players[player_id]
	entry["connected"] = connected
	if connected:
		if peer_id > 0:
			entry["peer_id"] = peer_id
		entry["token_expires_ms"] = 0
	else:
		entry["peer_id"] = 0


func set_ready(player_id: int, ready: bool) -> bool:
	if not _players.has(player_id):
		return false
	var entry: Dictionary = _players[player_id]
	if bool(entry["ready"]) == ready:
		return false
	entry["ready"] = ready
	return true


func reset_ready() -> void:
	for entry in _players.values():
		entry["ready"] = false


func get_ready_count() -> int:
	var n := 0
	for entry in _players.values():
		if bool(entry["ready"]):
			n += 1
	return n


## True when every registry player is connected and ready.
func all_ready() -> bool:
	if _players.is_empty():
		return false
	for entry in _players.values():
		if not bool(entry["ready"]) or not bool(entry["connected"]):
			return false
	return true


# --- Owner ---

func get_owner_id() -> int:
	if _owner_id > 0 and _players.has(_owner_id):
		return _owner_id
	return 0


func is_owner(player_id: int) -> bool:
	return player_id > 0 and get_owner_id() == player_id


func set_owner(player_id: int) -> void:
	if player_id > 0 and not _players.has(player_id):
		return
	_set_owner(player_id)


## A connected admin always has priority for ownership; otherwise keeps the
## current owner when still connected; otherwise elects the first connected
## player in seat order. Returns the (possibly new) owner id, 0 if none.
func reassign_owner() -> int:
	var admin_id := _connected_admin_id()
	if admin_id > 0:
		_set_owner(admin_id)
		return _owner_id
	if _owner_id > 0 and _players.has(_owner_id) and bool(_players[_owner_id]["connected"]):
		_set_owner(_owner_id)
		return _owner_id
	_set_owner(0)
	for entry in get_entries_in_seat_order():
		if bool(entry["connected"]):
			_set_owner(int(entry["player_id"]))
			break
	return _owner_id


func _connected_admin_id() -> int:
	for entry in get_entries_in_seat_order():
		if bool(entry.get("is_admin", false)) and bool(entry["connected"]):
			return int(entry["player_id"])
	return 0


func _set_owner(player_id: int) -> void:
	_owner_id = player_id if player_id > 0 and _players.has(player_id) else 0
	for entry in _players.values():
		entry["is_owner"] = int(entry["player_id"]) == _owner_id


# --- Resume tokens ---

## True when player exists and token matches (never log tokens).
func verify_token(player_id: int, token: String) -> bool:
	var entry := get_entry(player_id)
	if entry.is_empty():
		return false
	var expected := str(entry.get("resume_token", ""))
	if expected.length() != NetworkProtocol.RESUME_TOKEN_LENGTH or token.length() != expected.length():
		return false
	var diff := 0
	for i in expected.length():
		diff |= expected.unicode_at(i) ^ token.unicode_at(i)
	return diff == 0


static func token_not_expired(entry: Dictionary, now_ms: int) -> bool:
	var expires := int(entry.get("token_expires_ms", 0))
	return expires <= 0 or now_ms <= expires


# --- Seats ---

func _lowest_free_seat() -> int:
	var used: Dictionary = {}
	for entry in _players.values():
		used[int(entry["seat"])] = true
	var seat := 0
	while used.has(seat):
		seat += 1
	return seat


## Compacts seats to 0..N-1 preserving current seat order (lobby/finished only).
func compact_seats() -> void:
	var ordered := get_entries_in_seat_order()
	for i in ordered.size():
		ordered[i]["seat"] = i


# --- Internal ---

func _generate_token() -> String:
	var bytes := _crypto.generate_random_bytes(NetworkProtocol.RESUME_TOKEN_LENGTH / 2)
	return bytes.hex_encode()
