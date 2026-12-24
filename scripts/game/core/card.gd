extends RefCounted
## One physical card instance in a game (definition id + unique instance uid).

const CardCatalog = preload("res://scripts/game/core/card_catalog.gd")
const Enums = preload("res://scripts/shared/enums/game_enums.gd")

var uid: int = 0
var def: String = ""


func _init(card_uid: int = 0, def_id: String = "") -> void:
	uid = card_uid
	def = def_id


func def_data() -> Dictionary:
	return CardCatalog.get_card(def)


func card_type() -> String:
	return str(def_data().get("type", ""))


func effect() -> String:
	return str(def_data().get("effect", ""))


func is_weapon() -> bool:
	return card_type() == Enums.CARD_WEAPON


func is_property() -> bool:
	return card_type() == Enums.CARD_PROPERTY


func is_action() -> bool:
	return card_type() == Enums.CARD_ACTION


func difficulty() -> int:
	return int(def_data().get("difficulty", 0))


func damage() -> int:
	return int(def_data().get("damage", 0))


## Public card reference used in events and views.
func ref() -> Dictionary:
	return {"uid": uid, "def": def}
