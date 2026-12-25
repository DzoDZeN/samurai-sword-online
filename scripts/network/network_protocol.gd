extends RefCounted
## Wire protocol constants and envelope helpers for Samurai Sword Online.
## Canonical definition for docs/network-protocol.md.
## No class_name on purpose: use preload("res://scripts/network/network_protocol.gd").

# --- Version / limits ---
const PROTOCOL_VERSION := 1
const DEFAULT_PORT := 24500
const MAX_MESSAGE_BYTES := 32768
const MAX_PAYLOAD_DEPTH := 8
const MAX_DATA_NODES := 4096
const MAX_STRING_LENGTH := 1024
const MIN_PLAYERS := 3
const MAX_PLAYERS := 7
const MAX_CLIENTS := MAX_PLAYERS + 2
const REQUEST_CACHE_SIZE := 64
const JOIN_TIMEOUT_SECONDS := 10.0
const JOIN_RATE_MAX := 5
const JOIN_RATE_WINDOW_SECONDS := 60.0
const MAX_VIOLATIONS := 3
const DEFAULT_RECONNECT_GRACE_SECONDS := 120.0
const NAME_MIN_LENGTH := 2
const NAME_MAX_LENGTH := 20
const RESUME_TOKEN_LENGTH := 32
const SERVER_PEER_ID := 1
const RPC_C2S_CHANNEL := 0
const RPC_S2C_CHANNEL := 1
const KICK_DELAY_SECONDS := 0.5

# --- Session states (LobbyView.state) ---
const LOBBY_STATE_LOBBY := "lobby"
const LOBBY_STATE_IN_GAME := "in_game"
const LOBBY_STATE_FINISHED := "finished"

# --- Client -> Server message types ---
const C2S_JOIN_REQUEST := "JOIN_REQUEST"
const C2S_PLAYER_READY := "PLAYER_READY"
const C2S_PLAYER_NOT_READY := "PLAYER_NOT_READY"
const C2S_START_GAME := "START_GAME"
const C2S_PLAY_CARD := "PLAY_CARD"
const C2S_USE_ABILITY := "USE_ABILITY"
const C2S_END_TURN := "END_TURN"
const C2S_DISCARD_CARD := "DISCARD_CARD"
const C2S_RESPOND := "RESPOND"
const C2S_REQUEST_GAME_STATE := "REQUEST_GAME_STATE"
const C2S_REMATCH_REQUEST := "REMATCH_REQUEST"
const C2S_KICK_ALL := "KICK_ALL"
const C2S_KICK_PLAYER := "KICK_PLAYER"
const C2S_LEAVE_SESSION := "LEAVE_SESSION"

const C2S_TYPES := [
	C2S_JOIN_REQUEST,
	C2S_PLAYER_READY,
	C2S_PLAYER_NOT_READY,
	C2S_START_GAME,
	C2S_PLAY_CARD,
	C2S_USE_ABILITY,
	C2S_END_TURN,
	C2S_DISCARD_CARD,
	C2S_RESPOND,
	C2S_REQUEST_GAME_STATE,
	C2S_REMATCH_REQUEST,
	C2S_KICK_ALL,
	C2S_KICK_PLAYER,
	C2S_LEAVE_SESSION,
]

# --- Server -> Client message types ---
const S2C_JOIN_ACCEPTED := "JOIN_ACCEPTED"
const S2C_JOIN_REJECTED := "JOIN_REJECTED"
const S2C_LOBBY_UPDATED := "LOBBY_UPDATED"
const S2C_PLAYER_JOINED := "PLAYER_JOINED"
const S2C_PLAYER_LEFT := "PLAYER_LEFT"
const S2C_PLAYER_DISCONNECTED := "PLAYER_DISCONNECTED"
const S2C_PLAYER_CONNECTED := "PLAYER_CONNECTED"
const S2C_GAME_STARTED := "GAME_STARTED"
const S2C_GAME_STATE_UPDATED := "GAME_STATE_UPDATED"
const S2C_GAME_STATE := "GAME_STATE"
const S2C_GAME_FINISHED := "GAME_FINISHED"
const S2C_GAME_ABORTED := "GAME_ABORTED"
const S2C_SESSION_RESET := "SESSION_RESET"
const S2C_ACTION_REJECTED := "ACTION_REJECTED"
const S2C_ERROR := "ERROR"

const S2C_TYPES := [
	S2C_JOIN_ACCEPTED,
	S2C_JOIN_REJECTED,
	S2C_LOBBY_UPDATED,
	S2C_PLAYER_JOINED,
	S2C_PLAYER_LEFT,
	S2C_PLAYER_DISCONNECTED,
	S2C_PLAYER_CONNECTED,
	S2C_GAME_STARTED,
	S2C_GAME_STATE_UPDATED,
	S2C_GAME_STATE,
	S2C_GAME_FINISHED,
	S2C_GAME_ABORTED,
	S2C_SESSION_RESET,
	S2C_ACTION_REJECTED,
	S2C_ERROR,
]

# --- Error codes ---
# JOIN_REJECTED / ERROR
const ERR_SERVER_FULL := "SERVER_FULL"
const ERR_GAME_IN_PROGRESS := "GAME_IN_PROGRESS"
const ERR_NAME_INVALID := "NAME_INVALID"
const ERR_NAME_TAKEN := "NAME_TAKEN"
const ERR_PASSWORD_REQUIRED := "PASSWORD_REQUIRED"
const ERR_PASSWORD_INCORRECT := "PASSWORD_INCORRECT"
const ERR_ADMIN_PASSWORD_INCORRECT := "ADMIN_PASSWORD_INCORRECT"
const ERR_ADMIN_DISABLED := "ADMIN_DISABLED"
const ERR_PROTOCOL_MISMATCH := "PROTOCOL_MISMATCH"
const ERR_RATE_LIMITED := "RATE_LIMITED"
const ERR_RESUME_FAILED := "RESUME_FAILED"
const ERR_BAD_REQUEST := "BAD_REQUEST"
const ERR_SERVER_SHUTTING_DOWN := "SERVER_SHUTTING_DOWN"

# ACTION_REJECTED
const ERR_NOT_IN_SESSION := "NOT_IN_SESSION"
const ERR_NOT_IN_LOBBY := "NOT_IN_LOBBY"
const ERR_NOT_OWNER := "NOT_OWNER"
const ERR_NOT_ADMIN := "NOT_ADMIN"
const ERR_CANNOT_START := "CANNOT_START"
const ERR_GAME_NOT_RUNNING := "GAME_NOT_RUNNING"
const ERR_GAME_ALREADY_RUNNING := "GAME_ALREADY_RUNNING"
const ERR_GAME_OVER := "GAME_OVER"
const ERR_NOT_YOUR_TURN := "NOT_YOUR_TURN"
const ERR_PENDING_RESPONSE := "PENDING_RESPONSE"
const ERR_NOT_PENDING_ACTOR := "NOT_PENDING_ACTOR"
const ERR_STALE_REVISION := "STALE_REVISION"
const ERR_DUPLICATE_REQUEST := "DUPLICATE_REQUEST"
const ERR_UNKNOWN_ACTION := "UNKNOWN_ACTION"
const ERR_UNKNOWN_MESSAGE := "UNKNOWN_MESSAGE"
const ERR_INVALID_PAYLOAD := "INVALID_PAYLOAD"
const ERR_CARD_NOT_IN_HAND := "CARD_NOT_IN_HAND"
const ERR_CARD_NOT_IN_PLAY := "CARD_NOT_IN_PLAY"
const ERR_INVALID_TARGET := "INVALID_TARGET"
const ERR_TARGET_HARMLESS := "TARGET_HARMLESS"
const ERR_TARGET_TOO_FAR := "TARGET_TOO_FAR"
const ERR_WEAPON_LIMIT_REACHED := "WEAPON_LIMIT_REACHED"
const ERR_BUSHIDO_ALREADY_IN_PLAY := "BUSHIDO_ALREADY_IN_PLAY"
const ERR_PARRY_NOT_ACTIVE := "PARRY_NOT_ACTIVE"
const ERR_ABILITY_UNAVAILABLE := "ABILITY_UNAVAILABLE"
const ERR_HAND_TOO_LARGE := "HAND_TOO_LARGE"
const ERR_INVALID_DISCARD := "INVALID_DISCARD"
const ERR_INVALID_DECISION := "INVALID_DECISION"
const ERR_NOT_APPLICABLE := "NOT_APPLICABLE"
const ERR_TOO_MANY_VIOLATIONS := "TOO_MANY_VIOLATIONS"

# Russian user-facing messages for every error code.
const ERROR_MESSAGES := {
	ERR_SERVER_FULL: "Сервер заполнен: в лобби уже максимум игроков.",
	ERR_GAME_IN_PROGRESS: "Идёт партия. Новые игроки могут войти только после её окончания.",
	ERR_NAME_INVALID: "Недопустимое имя: нужно от 2 до 20 символов без управляющих символов.",
	ERR_NAME_TAKEN: "Это имя уже занято. Выберите другое.",
	ERR_PASSWORD_REQUIRED: "Для входа на сервер нужен пароль.",
	ERR_PASSWORD_INCORRECT: "Неверный пароль.",
	ERR_ADMIN_PASSWORD_INCORRECT: "Неверный пароль администратора.",
	ERR_ADMIN_DISABLED: "Вход администратора отключён на сервере.",
	ERR_PROTOCOL_MISMATCH: "Версия клиента несовместима с сервером. Обновите игру.",
	ERR_RATE_LIMITED: "Слишком много попыток входа. Подождите минуту и попробуйте снова.",
	ERR_RESUME_FAILED: "Не удалось восстановить место в партии. Войдите заново.",
	ERR_BAD_REQUEST: "Некорректное сообщение.",
	ERR_SERVER_SHUTTING_DOWN: "Сервер завершает работу.",
	ERR_NOT_IN_SESSION: "Вы ещё не вошли в игровую сессию.",
	ERR_NOT_IN_LOBBY: "Это действие доступно только в лобби.",
	ERR_NOT_OWNER: "Это действие может выполнить только владелец лобби.",
	ERR_NOT_ADMIN: "Это действие доступно только администратору.",
	ERR_CANNOT_START: "Нельзя начать игру: нужно от 3 до 7 игроков, и все должны быть готовы.",
	ERR_GAME_NOT_RUNNING: "Партия сейчас не идёт.",
	ERR_GAME_ALREADY_RUNNING: "Партия уже идёт.",
	ERR_GAME_OVER: "Партия уже закончилась.",
	ERR_NOT_YOUR_TURN: "Сейчас не ваш ход.",
	ERR_PENDING_RESPONSE: "Сейчас нужно дождаться ответа другого игрока.",
	ERR_NOT_PENDING_ACTOR: "Сейчас ожидается ответ другого игрока.",
	ERR_STALE_REVISION: "Состояние игры уже изменилось. Отправьте действие ещё раз.",
	ERR_DUPLICATE_REQUEST: "Этот запрос уже был обработан.",
	ERR_UNKNOWN_ACTION: "Неизвестное игровое действие.",
	ERR_UNKNOWN_MESSAGE: "Неизвестный тип сообщения.",
	ERR_INVALID_PAYLOAD: "Некорректные параметры запроса.",
	ERR_CARD_NOT_IN_HAND: "Этой карты нет у вас в руке.",
	ERR_CARD_NOT_IN_PLAY: "Этой карты нет в игре перед вами.",
	ERR_INVALID_TARGET: "Недопустимая цель.",
	ERR_TARGET_HARMLESS: "Нельзя атаковать беззащитного игрока.",
	ERR_TARGET_TOO_FAR: "Цель слишком далеко для этого оружия.",
	ERR_WEAPON_LIMIT_REACHED: "Лимит атак оружием в этом ходу исчерпан.",
	ERR_BUSHIDO_ALREADY_IN_PLAY: "«Бусидо» уже лежит в игре.",
	ERR_PARRY_NOT_ACTIVE: "Сейчас нельзя парировать.",
	ERR_ABILITY_UNAVAILABLE: "Способность сейчас недоступна.",
	ERR_HAND_TOO_LARGE: "Сначала сбросьте лишние карты до 7.",
	ERR_INVALID_DISCARD: "Эту карту нельзя сбросить.",
	ERR_INVALID_DECISION: "Недопустимый вариант ответа.",
	ERR_NOT_APPLICABLE: "Действие сейчас неприменимо.",
	ERR_TOO_MANY_VIOLATIONS: "Слишком много некорректных сообщений. Соединение закрыто.",
}

# C2S message type -> GameEngine action type (for game action messages).
const ACTION_BY_MESSAGE := {
	C2S_PLAY_CARD: "play_card",
	C2S_USE_ABILITY: "use_ability",
	C2S_END_TURN: "end_turn",
	C2S_DISCARD_CARD: "discard_card",
	C2S_RESPOND: "respond",
}

# --- Envelope builders ---

static func make_request(msg_type: String, payload: Dictionary, request_id: int, session_id: String = "", expected_state_revision: int = 0) -> Dictionary:
	return {
		"protocol_version": PROTOCOL_VERSION,
		"type": msg_type,
		"request_id": request_id,
		"session_id": session_id,
		"expected_state_revision": expected_state_revision,
		"payload": payload,
	}


static func make_event(msg_type: String, payload: Dictionary, event_id: int, sequence_id: int, state_revision: int) -> Dictionary:
	return {
		"protocol_version": PROTOCOL_VERSION,
		"type": msg_type,
		"event_id": event_id,
		"sequence_id": sequence_id,
		"state_revision": state_revision,
		"payload": payload,
	}


# --- Validation ---

static func byte_size(value: Variant) -> int:
	return var_to_bytes(value).size()


static func is_c2s_type(msg_type: String) -> bool:
	return C2S_TYPES.has(msg_type)


static func is_s2c_type(msg_type: String) -> bool:
	return S2C_TYPES.has(msg_type)


static func is_game_action_type(msg_type: String) -> bool:
	return ACTION_BY_MESSAGE.has(msg_type)


static func action_type_for_message(msg_type: String) -> String:
	return str(ACTION_BY_MESSAGE.get(msg_type, ""))


static func describe_error(code: String) -> String:
	return str(ERROR_MESSAGES.get(code, "Ошибка: " + code))


## Checks that a payload contains only JSON-like data (Dictionary with String keys,
## Array, String, int, float, bool, null) within depth/node/string limits.
## Returns "" when valid, otherwise a human-readable reason.
static func check_data_tree(root_value: Variant, max_depth: int = MAX_PAYLOAD_DEPTH) -> String:
	var stack: Array = [[root_value, 1]]
	var nodes := 0
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var value: Variant = item[0]
		var depth: int = item[1]
		nodes += 1
		if nodes > MAX_DATA_NODES:
			return "Слишком сложные данные сообщения."
		match typeof(value):
			TYPE_NIL, TYPE_BOOL, TYPE_INT:
				pass
			TYPE_FLOAT:
				var f: float = value
				if is_nan(f) or is_inf(f):
					return "Недопустимое числовое значение."
			TYPE_STRING:
				var s: String = value
				if s.length() > MAX_STRING_LENGTH:
					return "Слишком длинная строка в сообщении."
			TYPE_ARRAY:
				if depth >= max_depth:
					return "Слишком большая вложенность данных."
				var arr: Array = value
				if arr.size() > MAX_DATA_NODES:
					return "Слишком большой массив в сообщении."
				for element in arr:
					stack.append([element, depth + 1])
			TYPE_DICTIONARY:
				if depth >= max_depth:
					return "Слишком большая вложенность данных."
				var dict: Dictionary = value
				if dict.size() > MAX_DATA_NODES:
					return "Слишком большая структура в сообщении."
				for key in dict.keys():
					if typeof(key) != TYPE_STRING:
						return "Ключи данных должны быть строками."
					stack.append([dict[key], depth + 1])
			_:
				return "Недопустимый тип данных в сообщении."
	return ""


static func _fail(code: String, message: String, request_id: int = 0) -> Dictionary:
	return {"ok": false, "code": code, "message": message, "request_id": request_id}


## Validates a client -> server request envelope.
## On success returns a normalized request:
## {ok:true, type, request_id, session_id, expected_state_revision, payload, size}
## On failure: {ok:false, code:"BAD_REQUEST"|"PROTOCOL_MISMATCH", message, request_id}.
static func validate_request(envelope: Dictionary, size_bytes: int = -1) -> Dictionary:
	var size := size_bytes if size_bytes >= 0 else byte_size(envelope)
	if size > MAX_MESSAGE_BYTES:
		return _fail(ERR_BAD_REQUEST, "Слишком большое сообщение.")
	if not envelope.has("protocol_version") or typeof(envelope["protocol_version"]) != TYPE_INT:
		return _fail(ERR_BAD_REQUEST, "Не указана версия протокола.")
	if int(envelope["protocol_version"]) != PROTOCOL_VERSION:
		return _fail(ERR_PROTOCOL_MISMATCH, describe_error(ERR_PROTOCOL_MISMATCH))
	var rid_raw: Variant = envelope.get("request_id", null)
	if typeof(rid_raw) != TYPE_INT or int(rid_raw) <= 0:
		return _fail(ERR_BAD_REQUEST, "Некорректный идентификатор запроса.")
	var rid: int = rid_raw
	var msg_type_raw: Variant = envelope.get("type", null)
	if typeof(msg_type_raw) != TYPE_STRING:
		return _fail(ERR_BAD_REQUEST, "Не указан тип сообщения.", rid)
	var msg_type: String = msg_type_raw
	if not is_c2s_type(msg_type):
		return _fail(ERR_UNKNOWN_MESSAGE, describe_error(ERR_UNKNOWN_MESSAGE), rid)
	var session_raw: Variant = envelope.get("session_id", null)
	if typeof(session_raw) != TYPE_STRING:
		return _fail(ERR_BAD_REQUEST, "Некорректный идентификатор сессии.", rid)
	var rev_raw: Variant = envelope.get("expected_state_revision", null)
	if typeof(rev_raw) != TYPE_INT or int(rev_raw) < 0:
		return _fail(ERR_BAD_REQUEST, "Некорректная ревизия состояния.", rid)
	var payload_raw: Variant = envelope.get("payload", null)
	if typeof(payload_raw) != TYPE_DICTIONARY:
		return _fail(ERR_BAD_REQUEST, "Тело сообщения должно быть объектом.", rid)
	var payload: Dictionary = payload_raw
	var tree_error := check_data_tree(payload)
	if tree_error != "":
		return _fail(ERR_BAD_REQUEST, tree_error, rid)
	return {
		"ok": true,
		"code": "",
		"message": "",
		"type": msg_type,
		"request_id": rid,
		"session_id": session_raw,
		"expected_state_revision": int(rev_raw),
		"payload": payload,
		"size": size,
	}


## Validates a server -> client event envelope.
## On success: {ok:true, type, event_id, sequence_id, state_revision, payload, size}.
## On failure: {ok:false, code, message, request_id: 0}.
static func validate_event(envelope: Dictionary, size_bytes: int = -1) -> Dictionary:
	var size := size_bytes if size_bytes >= 0 else byte_size(envelope)
	if size > MAX_MESSAGE_BYTES:
		return _fail(ERR_BAD_REQUEST, "Слишком большое сообщение.")
	if not envelope.has("protocol_version") or typeof(envelope["protocol_version"]) != TYPE_INT:
		return _fail(ERR_BAD_REQUEST, "Не указана версия протокола.")
	if int(envelope["protocol_version"]) != PROTOCOL_VERSION:
		return _fail(ERR_PROTOCOL_MISMATCH, describe_error(ERR_PROTOCOL_MISMATCH))
	var msg_type_raw: Variant = envelope.get("type", null)
	if typeof(msg_type_raw) != TYPE_STRING or not is_s2c_type(str(msg_type_raw)):
		return _fail(ERR_BAD_REQUEST, "Неизвестный тип сообщения сервера.")
	var event_raw: Variant = envelope.get("event_id", null)
	var seq_raw: Variant = envelope.get("sequence_id", null)
	var rev_raw: Variant = envelope.get("state_revision", null)
	if typeof(event_raw) != TYPE_INT or int(event_raw) <= 0:
		return _fail(ERR_BAD_REQUEST, "Некорректный идентификатор события.")
	if typeof(seq_raw) != TYPE_INT or int(seq_raw) <= 0:
		return _fail(ERR_BAD_REQUEST, "Некорректный порядковый номер события.")
	if typeof(rev_raw) != TYPE_INT or int(rev_raw) < 0:
		return _fail(ERR_BAD_REQUEST, "Некорректная ревизия состояния.")
	var payload_raw: Variant = envelope.get("payload", null)
	if typeof(payload_raw) != TYPE_DICTIONARY:
		return _fail(ERR_BAD_REQUEST, "Тело сообщения должно быть объектом.")
	var payload: Dictionary = payload_raw
	var tree_error := check_data_tree(payload)
	if tree_error != "":
		return _fail(ERR_BAD_REQUEST, tree_error)
	return {
		"ok": true,
		"code": "",
		"message": "",
		"type": str(msg_type_raw),
		"event_id": int(event_raw),
		"sequence_id": int(seq_raw),
		"state_revision": int(rev_raw),
		"payload": payload,
		"size": size,
	}


## Validates a player name. Returns {ok, code, message, name} (name is trimmed).
static func validate_player_name(player_name: Variant) -> Dictionary:
	if typeof(player_name) != TYPE_STRING:
		return {"ok": false, "code": ERR_NAME_INVALID, "message": describe_error(ERR_NAME_INVALID), "name": ""}
	var raw: String = player_name
	var cleaned := raw.strip_edges()
	var length := cleaned.length()
	if length < NAME_MIN_LENGTH or length > NAME_MAX_LENGTH:
		return {"ok": false, "code": ERR_NAME_INVALID, "message": describe_error(ERR_NAME_INVALID), "name": cleaned}
	for i in length:
		var code := cleaned.unicode_at(i)
		if code < 32 or code == 127:
			return {"ok": false, "code": ERR_NAME_INVALID, "message": describe_error(ERR_NAME_INVALID), "name": ""}
	return {"ok": true, "code": "", "message": "", "name": cleaned}


## Validates JOIN_REQUEST payload.
## Returns {ok, code, message, player_name, password, admin_password, resume}
## where resume is null or {player_id:int, token:String}.
static func validate_join_payload(payload: Dictionary) -> Dictionary:
	var name_result := validate_player_name(payload.get("player_name", null))
	if not name_result["ok"]:
		return {"ok": false, "code": name_result["code"], "message": name_result["message"]}
	var password_raw: Variant = payload.get("password", "")
	if typeof(password_raw) != TYPE_STRING:
		return {"ok": false, "code": ERR_BAD_REQUEST, "message": describe_error(ERR_BAD_REQUEST)}
	var password: String = password_raw
	if password.length() > MAX_STRING_LENGTH:
		return {"ok": false, "code": ERR_BAD_REQUEST, "message": describe_error(ERR_BAD_REQUEST)}
	var admin_password_raw: Variant = payload.get("admin_password", "")
	if typeof(admin_password_raw) != TYPE_STRING:
		return {"ok": false, "code": ERR_BAD_REQUEST, "message": describe_error(ERR_BAD_REQUEST)}
	var admin_password: String = admin_password_raw
	if admin_password.length() > MAX_STRING_LENGTH:
		return {"ok": false, "code": ERR_BAD_REQUEST, "message": describe_error(ERR_BAD_REQUEST)}
	var resume_out: Variant = null
	var resume_raw: Variant = payload.get("resume", null)
	if resume_raw != null:
		if typeof(resume_raw) != TYPE_DICTIONARY:
			return {"ok": false, "code": ERR_BAD_REQUEST, "message": describe_error(ERR_BAD_REQUEST)}
		var resume: Dictionary = resume_raw
		var pid_raw: Variant = resume.get("player_id", null)
		var token_raw: Variant = resume.get("token", null)
		if typeof(pid_raw) != TYPE_INT or int(pid_raw) <= 0 or typeof(token_raw) != TYPE_STRING:
			return {"ok": false, "code": ERR_BAD_REQUEST, "message": describe_error(ERR_BAD_REQUEST)}
		resume_out = {"player_id": int(pid_raw), "token": str(token_raw)}
	return {
		"ok": true,
		"code": "",
		"message": "",
		"player_name": name_result["name"],
		"password": password,
		"admin_password": admin_password,
		"resume": resume_out,
	}
