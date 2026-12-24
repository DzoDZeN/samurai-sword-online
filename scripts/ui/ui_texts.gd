extends RefCounted
## Russian texts and safe catalog lookups for the UI.
## Card / character / role data comes from CardCatalog at runtime; fallbacks keep
## the interface readable even if a catalog key is missing or renamed.
## No class_name: use const UiTexts = preload("res://scripts/ui/ui_texts.gd").

const CardCatalog = preload("res://scripts/game/core/card_catalog.gd")
const NetworkProtocol = preload("res://scripts/network/network_protocol.gd")

const ROLE_NAMES := {
	"shogun": "Сёгун",
	"samurai": "Самурай",
	"ninja": "Ниндзя",
	"ronin": "Ронин",
	"hidden": "Роль скрыта",
}

const TEAM_NAMES := {
	"shogun_samurai": "Сёгун и Самураи",
	"ninja": "Ниндзя",
	"ronin": "Ронин",
	"hidden": "—",
}

const REASON_NAMES := {
	"victory_of_honor": "Победа Чести",
	"victory_of_swordmaster": "Победа Мастера Меча",
}

const PHASE_NAMES := {
	"recover": "Восстановление",
	"draw": "Добор",
	"play": "Игра",
	"discard": "Сброс",
}

const PHASE_COLORS := {
	"recover": Color("7fb8a4"),
	"draw": Color("6f9fd8"),
	"play": Color("f0c86a"),
	"discard": Color("e08a5a"),
}

const FALLBACK_CARDS := {
	"bo": {"name": "Bō", "name_ru": "Бо", "type": "weapon", "difficulty": 1, "damage": 1},
	"wakizashi": {"name": "Wakizashi", "name_ru": "Вакидзаси", "type": "weapon", "difficulty": 2, "damage": 1},
	"shuriken": {"name": "Shuriken", "name_ru": "Сюрикэн", "type": "weapon", "difficulty": 2, "damage": 1},
	"kusarigama": {"name": "Kusarigama", "name_ru": "Кусаригама", "type": "weapon", "difficulty": 2, "damage": 2},
	"naginata": {"name": "Naginata", "name_ru": "Нагината", "type": "weapon", "difficulty": 3, "damage": 2},
	"daikyu": {"name": "Daikyū", "name_ru": "Дайкю", "type": "weapon", "difficulty": 4, "damage": 2},
	"nodachi": {"name": "Nodachi", "name_ru": "Нодати", "type": "weapon", "difficulty": 3, "damage": 3},
	"armor": {"name": "Armor", "name_ru": "Броня", "type": "property"},
	"focus": {"name": "Focus", "name_ru": "Сосредоточение", "type": "property"},
	"fast_draw": {"name": "Fast Draw", "name_ru": "Быстрое выхватывание", "type": "property"},
	"bushido": {"name": "Bushido", "name_ru": "Бусидо", "type": "property"},
	"parry": {"name": "Parry", "name_ru": "Парирование", "type": "action"},
	"battle_cry": {"name": "Battle Cry", "name_ru": "Боевой клич", "type": "action"},
	"breathing": {"name": "Breathing", "name_ru": "Дыхание", "type": "action"},
	"jujutsu": {"name": "Jujutsu", "name_ru": "Дзюдзюцу", "type": "action"},
	"tea_ceremony": {"name": "Tea Ceremony", "name_ru": "Чайная церемония", "type": "action"},
	"daimyo": {"name": "Daimyo", "name_ru": "Даймё", "type": "action"},
	"diversion": {"name": "Diversion", "name_ru": "Отвлечение", "type": "action"},
	"geisha": {"name": "Geisha", "name_ru": "Гейша", "type": "action"},
}

## Concise card-face texts (full rules text lives in CardCatalog.text_ru / tooltip).
## Keep each line short: the hand card face shows up to 2 lines at 10 px.
const FACE_TEXTS := {
	"bo": "Атака оружием.",
	"wakizashi": "Атака оружием.",
	"shuriken": "Атака оружием.",
	"kusarigama": "Атака оружием.",
	"naginata": "Атака оружием.",
	"daikyu": "Атака оружием.",
	"nodachi": "Атака оружием.",
	"armor": "Атаки по вам сложнее на 1.",
	"focus": "+1 атака оружием за ход.",
	"fast_draw": "+1 ранение оружием.",
	"bushido": "Проверка колоды в начале хода.",
	"parry": "Ответ на атаку или Боевой клич.",
	"battle_cry": "Парирование или 1 ранение.",
	"breathing": "Вернуть стойкость; враг берёт 1.",
	"jujutsu": "Сбросить Оружие или 1 ранение.",
	"tea_ceremony": "Вы 3 карты, остальные по 1.",
	"daimyo": "Взять 2 карты. В конце +1 честь.",
	"diversion": "Случайная карта из чужой руки.",
	"geisha": "Сбросить свойство или карту.",
}

const SHORT_PROPERTY_NAMES := {
	"armor": "Броня",
	"focus": "Фокус",
	"fast_draw": "Fast Draw",
	"bushido": "Bushido",
}

const FALLBACK_CHARACTERS := {
	"benkei": {"name": "Benkei", "name_ru": "Бэнкэй", "resilience": 5},
	"chiyome": {"name": "Chiyome", "name_ru": "Тиёмэ", "resilience": 4},
	"ginchiyo": {"name": "Ginchiyo", "name_ru": "Гинтиё", "resilience": 4},
	"goemon": {"name": "Goemon", "name_ru": "Гоэмон", "resilience": 5},
	"hanzo": {"name": "Hanzō", "name_ru": "Хандзо", "resilience": 4},
	"hideyoshi": {"name": "Hideyoshi", "name_ru": "Хидэёси", "resilience": 4},
	"ieyasu": {"name": "Ieyasu", "name_ru": "Иэясу", "resilience": 5},
	"kojiro": {"name": "Kojirō", "name_ru": "Кодзиро", "resilience": 5},
	"musashi": {"name": "Musashi", "name_ru": "Мусаси", "resilience": 5},
	"nobunaga": {"name": "Nobunaga", "name_ru": "Нобунага", "resilience": 5},
	"tomoe": {"name": "Tomoe", "name_ru": "Томоэ", "resilience": 5},
	"ushiwaka": {"name": "Ushiwaka", "name_ru": "Усивака", "resilience": 4},
}

const JOIN_ERROR_HINTS := {
	"PASSWORD_REQUIRED": "Введите пароль сервера в поле «Пароль» и попробуйте снова.",
	"PASSWORD_INCORRECT": "Проверьте пароль: он чувствителен к регистру.",
	"GAME_IN_PROGRESS": "Новые игроки смогут войти после окончания партии. Если вы уже были в этой партии — переподключение восстановит ваше место.",
	"NAME_TAKEN": "Выберите другое имя — оно должно быть уникальным на сервере.",
	"NAME_INVALID": "Имя должно содержать от 2 до 20 символов без управляющих символов.",
	"SERVER_FULL": "Подождите, пока кто-нибудь выйдет из лобби, и попробуйте снова.",
	"RATE_LIMITED": "Подождите около минуты и повторите подключение.",
	"RESUME_FAILED": "Не удалось восстановить прежнее место. Попробуйте войти заново с тем же именем.",
	"PROTOCOL_MISMATCH": "Обновите игру до актуальной версии.",
	"SERVER_SHUTTING_DOWN": "Сервер скоро снова будет доступен — попробуйте чуть позже.",
}


# --- Safe value accessors ----------------------------------------------------

static func d(value: Variant) -> Dictionary:
	if typeof(value) == TYPE_DICTIONARY:
		return value
	return {}


static func a(value: Variant) -> Array:
	if typeof(value) == TYPE_ARRAY:
		return value
	return []


static func i(value: Variant, fallback: int = 0) -> int:
	match typeof(value):
		TYPE_INT:
			return value
		TYPE_FLOAT:
			return int(value)
		TYPE_BOOL:
			return 1 if value else 0
		TYPE_STRING:
			return int(String(value)) if String(value).is_valid_int() else fallback
	return fallback


static func s(value: Variant, fallback: String = "") -> String:
	if typeof(value) == TYPE_STRING:
		return value
	if value == null:
		return fallback
	return str(value)


static func b(value: Variant, fallback: bool = false) -> bool:
	if typeof(value) == TYPE_BOOL:
		return value
	return fallback


# --- Cards -------------------------------------------------------------------

static func card(def_id: String) -> Dictionary:
	var fallback: Dictionary = FALLBACK_CARDS.get(def_id, {})
	var entry: Dictionary = {}
	if CardCatalog.CARDS.has(def_id) and typeof(CardCatalog.CARDS[def_id]) == TYPE_DICTIONARY:
		entry = CardCatalog.CARDS[def_id]
	var out := {
		"id": def_id,
		"name": s(entry.get("name", fallback.get("name", def_id)), def_id),
		"name_ru": s(entry.get("name_ru", fallback.get("name_ru", fallback.get("name", def_id))), def_id),
		"type": s(entry.get("type", fallback.get("type", "action")), "action"),
		"effect": s(entry.get("effect", def_id), def_id),
		"difficulty": i(entry.get("difficulty", fallback.get("difficulty", 0))),
		"damage": i(entry.get("damage", fallback.get("damage", 0))),
		"text_ru": s(entry.get("text_ru", "")),
	}
	return out


static func card_type(def_id: String) -> String:
	return s(card(def_id).get("type", "action"), "action")


static func card_name_ru(def_id: String) -> String:
	return s(card(def_id).get("name_ru", def_id), def_id)


static func card_name_en(def_id: String) -> String:
	return s(card(def_id).get("name", def_id), def_id)


static func card_face_text(def_id: String) -> String:
	return s(FACE_TEXTS.get(def_id, ""), "")


static func card_tooltip(def_id: String) -> String:
	var info := card(def_id)
	var lines: Array[String] = []
	lines.append("%s (%s)" % [s(info.get("name_ru", def_id)), s(info.get("name", def_id))])
	var card_type_id := s(info.get("type", "action"))
	lines.append("Тип: %s" % type_name(card_type_id))
	if card_type_id == "weapon":
		lines.append("Макс. сложность: %d · Ранения: %d" % [i(info.get("difficulty", 0)), i(info.get("damage", 0))])
	var full_text := s(info.get("text_ru", ""))
	var face := card_face_text(def_id)
	if full_text != "" and full_text != face:
		lines.append(full_text)
	elif face != "":
		lines.append(face)
	return "\n".join(lines)


static func type_name(card_type_id: String) -> String:
	match card_type_id:
		"weapon":
			return "Оружие"
		"action":
			return "Действие"
		"property":
			return "Свойство"
	return "Карта"


static func property_chip_name(def_id: String) -> String:
	if SHORT_PROPERTY_NAMES.has(def_id):
		return SHORT_PROPERTY_NAMES[def_id]
	var info := card(def_id)
	var ru := s(info.get("name_ru", def_id), def_id)
	if ru.length() > 13:
		return s(info.get("name", def_id), def_id)
	return ru


## Hand display order: 0 = blue properties, 1 = red attacks (weapons),
## 2 = yellow actions, 3 = defensive Parry cards.
static func card_sort_group(def_id: String) -> int:
	if def_id == "parry":
		return 3
	match card_type(def_id):
		"property":
			return 0
		"weapon":
			return 1
	return 2


static func _card_catalog_order(def_id: String) -> int:
	var idx := CardCatalog.CARD_ORDER.find(def_id)
	return idx if idx >= 0 else 999


## Returns a new array with cards ordered for the hand view (does not mutate
## the server-provided hand order). Within a group: catalog order, then uid.
static func sort_cards_for_display(cards: Array) -> Array:
	var indexed: Array = []
	for idx in cards.size():
		if typeof(cards[idx]) != TYPE_DICTIONARY:
			continue
		var ref: Dictionary = cards[idx]
		var def_id := s(ref.get("def", ""))
		indexed.append({
			"ref": ref,
			"group": card_sort_group(def_id),
			"order": _card_catalog_order(def_id),
			"uid": i(ref.get("uid", 0)),
			"idx": idx,
		})
	indexed.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["group"]) != int(b["group"]):
			return int(a["group"]) < int(b["group"])
		if int(a["order"]) != int(b["order"]):
			return int(a["order"]) < int(b["order"])
		if int(a["uid"]) != int(b["uid"]):
			return int(a["uid"]) < int(b["uid"])
		return int(a["idx"]) < int(b["idx"])
	)
	var out: Array = []
	for entry in indexed:
		out.append(entry["ref"])
	return out


# --- Characters / roles / teams ---------------------------------------------

static func character(char_id: String) -> Dictionary:
	var fallback: Dictionary = FALLBACK_CHARACTERS.get(char_id, {})
	var entry: Dictionary = {}
	if CardCatalog.CHARACTERS.has(char_id) and typeof(CardCatalog.CHARACTERS[char_id]) == TYPE_DICTIONARY:
		entry = CardCatalog.CHARACTERS[char_id]
	return {
		"id": char_id,
		"name": s(entry.get("name", fallback.get("name", char_id)), char_id),
		"name_ru": s(entry.get("name_ru", fallback.get("name_ru", fallback.get("name", char_id))), char_id),
		"resilience": i(entry.get("resilience", fallback.get("resilience", 4)), 4),
		"text_ru": s(entry.get("text_ru", "")),
	}


static func character_name(char_id: String, fallback_name: String = "") -> String:
	var info := character(char_id)
	var name_ru := s(info.get("name_ru", ""))
	if name_ru == "" or name_ru == char_id:
		return fallback_name if fallback_name != "" else char_id
	return name_ru


static func character_name_en(char_id: String) -> String:
	return s(character(char_id).get("name", char_id), char_id)


static func character_tooltip(char_id: String) -> String:
	var info := character(char_id)
	var text := s(info.get("text_ru", ""))
	return "%s (%s) · Стойкость %d\n%s" % [s(info.get("name_ru", char_id)), s(info.get("name", char_id)), i(info.get("resilience", 4), 4), text]


static func role_name(role: String) -> String:
	if ROLE_NAMES.has(role):
		return ROLE_NAMES[role]
	if CardCatalog.ROLES.has(role) and typeof(CardCatalog.ROLES[role]) == TYPE_DICTIONARY:
		return s(CardCatalog.ROLES[role].get("name_ru", role), role)
	return role


static func team_name(team: String) -> String:
	if TEAM_NAMES.has(team):
		return TEAM_NAMES[team]
	if CardCatalog.TEAMS.has(team) and typeof(CardCatalog.TEAMS[team]) == TYPE_DICTIONARY:
		return s(CardCatalog.TEAMS[team].get("name_ru", team), team)
	return team


static func reason_name(reason: String) -> String:
	return s(REASON_NAMES.get(reason, reason), reason)


static func phase_name(phase: String) -> String:
	return s(PHASE_NAMES.get(phase, phase), phase)


static func phase_color(phase: String) -> Color:
	return PHASE_COLORS.get(phase, Color("f0c86a"))


# --- Errors ------------------------------------------------------------------

static func error_message(code: String, message: String = "") -> String:
	var msg := message.strip_edges()
	if msg != "":
		return msg
	if code != "":
		return NetworkProtocol.describe_error(code)
	return "Не удалось выполнить действие."


static func join_error_hint(code: String) -> String:
	return s(JOIN_ERROR_HINTS.get(code, ""), "")
