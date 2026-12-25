extends RefCounted
## Structural validation and normalization of action dictionaries (docs/architecture.md §3.2).
## Pure: no game rules, no state access.

const Enums = preload("res://scripts/shared/enums/game_enums.gd")
const NetworkProtocol = preload("res://scripts/network/network_protocol.gd")


static func _fail(code: String, message: String) -> Dictionary:
	return {"ok": false, "code": code, "message": message, "action": {}}


static func _is_int(value: Variant) -> bool:
	return typeof(value) == TYPE_INT


## Returns {ok, code, message, action}. On success action is normalized:
## play_card:  {type, card_uid, target_id (default -1), mode? ("hand"|"property"), property_uid?}
## use_ability:{type, ability}
## end_turn:   {type}
## discard_card:{type, card_uid}
## respond:    {type, decision, card_uid (default -1)}
static func parse(action: Variant) -> Dictionary:
	if typeof(action) != TYPE_DICTIONARY:
		return _fail(NetworkProtocol.ERR_INVALID_PAYLOAD, "Действие должно быть объектом.")
	var src: Dictionary = action
	var type_raw: Variant = src.get("type", null)
	if typeof(type_raw) != TYPE_STRING:
		return _fail(NetworkProtocol.ERR_INVALID_PAYLOAD, "Не указан тип действия.")
	var action_type: String = type_raw
	var out: Dictionary = {"type": action_type}
	match action_type:
		Enums.ACTION_PLAY_CARD:
			if not _is_int(src.get("card_uid", null)):
				return _fail(NetworkProtocol.ERR_INVALID_PAYLOAD, "Не указан идентификатор карты.")
			out["card_uid"] = int(src["card_uid"])
			var target_raw: Variant = src.get("target_id", -1)
			if not _is_int(target_raw):
				return _fail(NetworkProtocol.ERR_INVALID_PAYLOAD, "Некорректная цель.")
			out["target_id"] = int(target_raw)
			if src.has("mode") and src["mode"] != null:
				var mode_raw: Variant = src["mode"]
				if typeof(mode_raw) != TYPE_STRING or not (str(mode_raw) in ["hand", "property"]):
					return _fail(NetworkProtocol.ERR_INVALID_PAYLOAD, "Некорректный выбор для «Гейши».")
				out["mode"] = str(mode_raw)
			if src.has("property_uid") and src["property_uid"] != null:
				if not _is_int(src["property_uid"]):
					return _fail(NetworkProtocol.ERR_INVALID_PAYLOAD, "Некорректный идентификатор свойства.")
				out["property_uid"] = int(src["property_uid"])
		Enums.ACTION_USE_ABILITY:
			var ability_raw: Variant = src.get("ability", null)
			if typeof(ability_raw) != TYPE_STRING:
				return _fail(NetworkProtocol.ERR_INVALID_PAYLOAD, "Не указана способность.")
			out["ability"] = str(ability_raw)
		Enums.ACTION_END_TURN:
			pass
		Enums.ACTION_DISCARD_CARD:
			if not _is_int(src.get("card_uid", null)):
				return _fail(NetworkProtocol.ERR_INVALID_PAYLOAD, "Не указан идентификатор карты.")
			out["card_uid"] = int(src["card_uid"])
		Enums.ACTION_RESPOND:
			var decision_raw: Variant = src.get("decision", null)
			if typeof(decision_raw) != TYPE_STRING:
				return _fail(NetworkProtocol.ERR_INVALID_DECISION, "Не указан вариант ответа.")
			out["decision"] = str(decision_raw)
			var uid_raw: Variant = src.get("card_uid", -1)
			if uid_raw == null:
				uid_raw = -1
			if not _is_int(uid_raw):
				return _fail(NetworkProtocol.ERR_INVALID_PAYLOAD, "Некорректный идентификатор карты.")
			out["card_uid"] = int(uid_raw)
		_:
			return _fail(NetworkProtocol.ERR_UNKNOWN_ACTION, NetworkProtocol.describe_error(NetworkProtocol.ERR_UNKNOWN_ACTION))
	return {"ok": true, "code": "", "message": "", "action": out}
