extends RefCounted
## Read-only adapter over the client's game replica (ClientGameReplica).
## The UI never mutates state: it only reads the latest personal PlayerGameView
## and the public event log. Both the real replica and the mock replica are
## supported through guarded helper calls and plain view field fallbacks.
## No class_name: use const GameView = preload("res://scripts/ui/game_view.gd").

const UiTexts = preload("res://scripts/ui/ui_texts.gd")


static func _is_object(obj: Variant) -> bool:
	if obj == null:
		return false
	if typeof(obj) == TYPE_OBJECT:
		return is_instance_valid(obj)
	return true


static func _prop(obj: Variant, prop_name: String) -> Variant:
	if obj == null:
		return null
	if typeof(obj) == TYPE_DICTIONARY:
		return (obj as Dictionary).get(prop_name, null)
	if typeof(obj) != TYPE_OBJECT:
		return null
	if not is_instance_valid(obj):
		return null
	var object: Object = obj
	for info in object.get_property_list():
		if str(info.get("name", "")) == prop_name:
			return object.get(prop_name)
	return null


static func _call(obj: Variant, method_name: String, default_value: Variant = null) -> Variant:
	if obj == null or typeof(obj) != TYPE_OBJECT or not is_instance_valid(obj):
		return default_value
	var object: Object = obj
	if object.has_method(method_name):
		return object.call(method_name)
	return default_value


## Returns the latest personal PlayerGameView (or {} when unavailable).
static func view_of(replica: Variant) -> Dictionary:
	if not _is_object(replica):
		return {}
	for method_name in ["get_view", "get_last_view", "get_current_view", "current_view"]:
		var by_method: Variant = _call(replica, method_name)
		if typeof(by_method) == TYPE_DICTIONARY and (by_method as Dictionary).has("you"):
			return by_method
	for prop_name in ["view", "last_view", "game_view", "current_view", "latest_view"]:
		var by_prop: Variant = _prop(replica, prop_name)
		if typeof(by_prop) == TYPE_DICTIONARY and (by_prop as Dictionary).has("you"):
			return by_prop
	if typeof(replica) == TYPE_DICTIONARY and (replica as Dictionary).has("you"):
		return replica
	return {}


static func you(replica: Variant) -> Dictionary:
	var view := view_of(replica)
	var from_view: Variant = view.get("you", null)
	if typeof(from_view) == TYPE_DICTIONARY:
		return from_view
	var from_method: Variant = _call(replica, "get_you")
	if typeof(from_method) == TYPE_DICTIONARY:
		return from_method
	return {}


static func players(replica: Variant) -> Array:
	var from_method: Variant = _call(replica, "get_players")
	if typeof(from_method) == TYPE_ARRAY:
		return from_method
	var view := view_of(replica)
	if typeof(view.get("players", null)) == TYPE_ARRAY:
		return view["players"]
	return []


static func _normalize_card_ref(entry: Variant) -> Dictionary:
	if typeof(entry) == TYPE_DICTIONARY:
		var card_dict: Dictionary = entry
		return {
			"uid": UiTexts.i(card_dict.get("uid", 0)),
			"def": UiTexts.s(card_dict.get("def", card_dict.get("def_id", ""))),
		}
	if typeof(entry) == TYPE_INT or typeof(entry) == TYPE_FLOAT:
		return {"uid": int(entry), "def": ""}
	return {}


static func _normalize_card_list(list: Array) -> Array:
	var out: Array = []
	for entry in list:
		var ref := _normalize_card_ref(entry)
		if not ref.is_empty():
			out.append(ref)
	return out


## Own hand: Array of {uid:int, def:String}.
static func hand(replica: Variant) -> Array:
	var from_method: Variant = _call(replica, "get_hand")
	if typeof(from_method) == TYPE_ARRAY:
		var normalized := _normalize_card_list(from_method)
		# Resolve def ids for uid-only lists through the view's own hand.
		var view_hand: Variant = you(replica).get("hand", null)
		if typeof(view_hand) == TYPE_ARRAY:
			for ref in normalized:
				if s_def_empty(ref):
					for view_ref in view_hand:
						if typeof(view_ref) == TYPE_DICTIONARY and UiTexts.i(view_ref.get("uid", -1), -1) == int(ref["uid"]):
							ref["def"] = UiTexts.s(view_ref.get("def", ""))
							break
		return normalized
	var view_you := you(replica)
	if typeof(view_you.get("hand", null)) == TYPE_ARRAY:
		return _normalize_card_list(view_you["hand"])
	return []


static func s_def_empty(ref: Dictionary) -> bool:
	return UiTexts.s(ref.get("def", "")) == ""


## Pending response request: {} when none, else {type, actor_id, public}.
static func pending(replica: Variant) -> Dictionary:
	if _is_object(replica) and typeof(replica) == TYPE_OBJECT and (replica as Object).has_method("get_pending"):
		var from_method: Variant = (replica as Object).call("get_pending")
		if typeof(from_method) == TYPE_DICTIONARY and (from_method as Dictionary).has("type"):
			return from_method
		return {}
	var from_prop: Variant = _prop(replica, "pending")
	if typeof(from_prop) == TYPE_DICTIONARY and (from_prop as Dictionary).has("type"):
		return from_prop
	var view := view_of(replica)
	var from_view: Variant = view.get("pending", null)
	if typeof(from_view) == TYPE_DICTIONARY and (from_view as Dictionary).has("type"):
		return from_view
	return {}


## Public discard pile: Array of {uid, def}, oldest first, last is the top card.
static func discard(replica: Variant) -> Array:
	var from_method: Variant = _call(replica, "get_discard")
	if typeof(from_method) == TYPE_ARRAY:
		return _normalize_card_list(from_method)
	var from_prop: Variant = _prop(replica, "discard")
	if typeof(from_prop) == TYPE_ARRAY:
		return _normalize_card_list(from_prop)
	var view := view_of(replica)
	if typeof(view.get("discard", null)) == TYPE_ARRAY:
		return _normalize_card_list(view["discard"])
	return []


## Public event log (oldest first).
static func events(replica: Variant) -> Array:
	var from_method: Variant = _call(replica, "get_events")
	if typeof(from_method) == TYPE_ARRAY:
		return from_method
	for prop_name in ["events", "event_log", "game_events"]:
		var from_prop: Variant = _prop(replica, prop_name)
		if typeof(from_prop) == TYPE_ARRAY:
			return from_prop
	var view := view_of(replica)
	if typeof(view.get("events", null)) == TYPE_ARRAY:
		return view["events"]
	return []


static func discard_top(replica: Variant) -> Dictionary:
	var pile := discard(replica)
	if pile.is_empty():
		return {}
	return pile[pile.size() - 1]


static func find_player(list: Array, player_id: int) -> Dictionary:
	for entry in list:
		if typeof(entry) == TYPE_DICTIONARY and UiTexts.i(entry.get("player_id", -1), -1) == player_id:
			return entry
	return {}


static func player(replica: Variant, player_id: int) -> Dictionary:
	return find_player(players(replica), player_id)


static func is_valid(replica: Variant) -> bool:
	return _is_object(replica) and not view_of(replica).is_empty()


## Reads a top-level scalar field of the latest PlayerGameView with a fallback
## (turn_number, active_player_id, phase, deck_count, player_count, status, ...).
static func view_field(replica: Variant, key: String, default_value: Variant = null) -> Variant:
	var view := view_of(replica)
	if view.has(key):
		return view[key]
	return default_value


static func turn_number(replica: Variant) -> int:
	return UiTexts.i(view_field(replica, "turn_number", 0))


static func active_player_id(replica: Variant) -> int:
	return UiTexts.i(view_field(replica, "active_player_id", -1), -1)


static func phase(replica: Variant) -> String:
	return UiTexts.s(view_field(replica, "phase", ""))


static func deck_count(replica: Variant) -> int:
	return UiTexts.i(view_field(replica, "deck_count", 0))


static func player_count(replica: Variant) -> int:
	var count := UiTexts.i(view_field(replica, "player_count", 0))
	if count <= 0:
		count = players(replica).size()
	return count


static func status(replica: Variant) -> String:
	return UiTexts.s(view_field(replica, "status", ""))


## pending_options of the local player (subset of valid RESPOND decisions).
static func pending_options(replica: Variant) -> Array:
	var opts: Variant = you(replica).get("pending_options", [])
	return opts if typeof(opts) == TYPE_ARRAY else []


## Names map player_id -> name built from the public players list.
static func names(replica: Variant) -> Dictionary:
	var out: Dictionary = {}
	for entry in players(replica):
		if typeof(entry) == TYPE_DICTIONARY:
			out[UiTexts.i(entry.get("player_id", -1), -1)] = UiTexts.s(entry.get("name", "?"), "?")
	return out


## Finds a player entry by id inside an arbitrary players list.
static func find_in(list: Array, player_id: int) -> Dictionary:
	for entry in list:
		if typeof(entry) == TYPE_DICTIONARY and UiTexts.i(entry.get("player_id", -1), -1) == player_id:
			return entry
	return {}
