extends RefCounted
## Read-only local copy of the latest personal PlayerGameView, the public event
## log and the match result. UI reads everything through these helpers; nothing
## here changes authoritative game state.

var state_revision: int = 0

var _view: Dictionary = {}
var _events: Array = []
var _result: Dictionary = {}
var _started_at_ms: int = 0
var _updated_at_ms: int = 0


func has_view() -> bool:
	return not _view.is_empty()


func get_view() -> Dictionary:
	return _view


func get_you() -> Dictionary:
	var y: Variant = _view.get("you", {})
	return y if typeof(y) == TYPE_DICTIONARY else {}


## Replaces the view (silent; does not append events).
func set_view(view: Dictionary) -> void:
	if view.is_empty():
		return
	_view = view.duplicate(true)
	state_revision = int(_view.get("state_revision", 0))
	_updated_at_ms = Time.get_ticks_msec()


## Starts a new match view: resets the event log and result.
func start_view(view: Dictionary, events: Array = []) -> void:
	_events = events.duplicate(true)
	_result = {}
	_view = {}
	_started_at_ms = Time.get_ticks_msec()
	set_view(view)


## Applies GAME_STATE_UPDATED / GAME_FINISHED: appends new public events and replaces the view.
func apply_update(view: Dictionary, events: Array = []) -> void:
	for ev in events:
		if typeof(ev) == TYPE_DICTIONARY:
			_events.append((ev as Dictionary).duplicate(true))
	if _events.size() > 2000:
		_events = _events.slice(_events.size() - 2000)
	set_view(view)


func set_result(result: Dictionary) -> void:
	_result = result.duplicate(true) if not result.is_empty() else {}


func get_result() -> Dictionary:
	return _result


## Full reset (match aborted / session reset / disconnect).
func clear() -> void:
	_view = {}
	_events = []
	_result = {}
	state_revision = 0
	_started_at_ms = 0
	_updated_at_ms = 0


# --- View accessors ---

func get_status() -> String:
	return str(_view.get("status", ""))


func get_players() -> Array:
	var p: Variant = _view.get("players", [])
	return p if typeof(p) == TYPE_ARRAY else []


func get_player(player_id: int) -> Dictionary:
	for p in get_players():
		if typeof(p) == TYPE_DICTIONARY and int((p as Dictionary).get("player_id", -1)) == player_id:
			return p
	return {}


func get_me() -> Dictionary:
	return get_you()


func get_self_player() -> Dictionary:
	var you := get_you()
	return get_player(int(you.get("player_id", 0)))


func get_my_player_id() -> int:
	return int(get_you().get("player_id", 0))


## Own hand as array of card refs {uid, def}.
func get_hand() -> Array:
	var h: Variant = get_you().get("hand", [])
	return h if typeof(h) == TYPE_ARRAY else []


func get_pending() -> Variant:
	var p: Variant = _view.get("pending", null)
	if typeof(p) == TYPE_DICTIONARY and not (p as Dictionary).is_empty():
		return p
	return null


func get_pending_options() -> Array:
	var o: Variant = get_you().get("pending_options", [])
	return o if typeof(o) == TYPE_ARRAY else []


func get_active_player_id() -> int:
	return int(_view.get("active_player_id", 0))


func get_active_player() -> Dictionary:
	return get_player(get_active_player_id())


func get_phase() -> String:
	return str(_view.get("phase", ""))


func get_turn_number() -> int:
	return int(_view.get("turn_number", 0))


func get_discard() -> Array:
	var d: Variant = _view.get("discard", [])
	return d if typeof(d) == TYPE_ARRAY else []


func get_deck_count() -> int:
	return int(_view.get("deck_count", 0))


func is_finished() -> bool:
	return get_status() == "finished"


func is_my_turn() -> bool:
	if is_finished():
		return false
	return bool(get_you().get("can_act", false))


func can_act() -> bool:
	if is_finished():
		return false
	return bool(get_you().get("can_act", false))


func is_pending_actor() -> bool:
	var p: Variant = get_pending()
	if p == null:
		return false
	return int((p as Dictionary).get("actor_id", 0)) == get_my_player_id()


func get_events() -> Array:
	return _events


## Finds a card definition by uid in own hand, in-play areas, discard or pending public card.
func get_card_def(uid: int) -> String:
	for c in get_hand():
		if typeof(c) == TYPE_DICTIONARY and int(c.get("uid", -1)) == uid:
			return str(c.get("def", ""))
	for p in get_players():
		if typeof(p) != TYPE_DICTIONARY:
			continue
		for c in p.get("in_play", []):
			if typeof(c) == TYPE_DICTIONARY and int(c.get("uid", -1)) == uid:
				return str(c.get("def", ""))
	for c in get_discard():
		if typeof(c) == TYPE_DICTIONARY and int(c.get("uid", -1)) == uid:
			return str(c.get("def", ""))
	var pending: Variant = get_pending()
	if pending != null:
		var pub: Dictionary = (pending as Dictionary).get("public", {})
		for key in ["card", "flipped", "discard_top"]:
			var ref: Variant = pub.get(key, null)
			if typeof(ref) == TYPE_DICTIONARY and int(ref.get("uid", -1)) == uid:
				return str(ref.get("def", ""))
	return ""


func get_started_at_ms() -> int:
	return _started_at_ms


func get_updated_at_ms() -> int:
	return _updated_at_ms
