extends PanelContainer
## Pending response prompt shown on the game table when another player's card or
## effect requires this player's decision (parry, battle_cry, jujutsu, bushido, ieyasu_draw).
## Emits option_chosen(decision) and cancel_requested (back to options / abort card pick).
## No class_name: use preload("res://scripts/ui/components/pending_prompt.gd").

signal option_chosen(decision: String)
signal cancel_requested

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const UiTexts = preload("res://scripts/ui/ui_texts.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")

## Decisions that require choosing a card from hand after pressing the option.
## "parry" is normally resolved automatically in game_table_screen; it stays
## here only as a manual fallback if no Parry card could be picked.
const CARD_DECISIONS := ["parry", "weapon_parry", "discard_weapon"]

var _box: VBoxContainer = null
var _built := false


func _ready() -> void:
	_ensure_built()


func _ensure_built() -> void:
	if _built:
		return
	_built = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(640, 0)
	_box = UiKit.vbox(5)
	add_child(_box)
	_apply_panel_style(UiTheme.GOLD, false)


func _apply_panel_style(accent: Color, alert: bool) -> void:
	var bg := Color("211613") if alert else Color("1c1512")
	var sb := UiTheme.flat(Color(bg.r, bg.g, bg.b, 0.985), accent, 2, 12, 16, 10, 10)
	sb.shadow_color = Color(0, 0, 0, 0.55)
	add_theme_stylebox_override("panel", sb)


static func option_needs_card(decision: String) -> bool:
	return CARD_DECISIONS.has(decision)


static func option_label(decision: String, you: Dictionary, player_count: int) -> String:
	match decision:
		"parry":
			return "Парировать (Parry)"
		"weapon_parry":
			return "Парировать оружием (Хандзо)"
		"decline":
			return "Пропустить удар"
		"take_wound":
			return "Получить ранение"
		"discard_weapon":
			return "Сбросить оружие"
		"lose_honor":
			if player_count == 3 and UiTexts.s(you.get("role", "")) == "shogun":
				return "Сбросить Bushido (без потери чести)"
			return "Потерять 1 честь и сбросить Bushido"
		"take_discard":
			return "Взять верхнюю карту сброса"
		"draw_deck":
			return "Взять из колоды"
	return decision


## Hints are kept to a single line next to the option button.
static func option_hint(decision: String, pending: Dictionary) -> String:
	var pub := UiTexts.d(pending.get("public", {}))
	match decision:
		"parry":
			return "Автоматически сыграть «Парирование»."
		"weapon_parry":
			return "Хандзо: выбрать Оружие в руке для парирования."
		"decline":
			return "Не тратить карту — получить ранение."
		"take_wound":
			return "Принять удар: 1 ранение (стойкость −1)."
		"discard_weapon":
			return "Выберите Оружие в руке и сбросьте его."
		"lose_honor":
			return "Bushido в сброс, вы теряете 1 честь."
		"take_discard":
			var top := UiTexts.d(pub.get("discard_top", {}))
			var top_def := UiTexts.s(top.get("def", ""))
			if top_def != "":
				return "«%s» — первой картой добора." % UiTexts.card_name_ru(top_def)
			return "Верхняя карта сброса — первой в добор."
		"draw_deck":
			return "Взять все карты добора из колоды."
	return ""


## Describes the pending situation. Returns {title, text, alert}.
static func describe(pending: Dictionary, names: Dictionary) -> Dictionary:
	var pending_type := UiTexts.s(pending.get("type", ""))
	var pub := UiTexts.d(pending.get("public", {}))
	var name_of := func(pid: int) -> String:
		return UiTexts.s(names.get(pid, "Игрок %d" % pid))
	match pending_type:
		"parry":
			var attacker_id := UiTexts.i(pub.get("attacker_id", -1), -1)
			var card_def := UiTexts.s(UiTexts.d(pub.get("card", {})).get("def", ""))
			var damage := UiTexts.i(pub.get("weapon_damage", 0))
			return {
				"title": "Вас атакуют!",
				"text": "%s атакует вас оружием «%s». Ранений при попадании: %d." % [name_of.call(attacker_id), UiTexts.card_name_ru(card_def), damage],
				"alert": true,
			}
		"battle_cry":
			var source_id := UiTexts.i(pub.get("source_id", -1), -1)
			return {
				"title": "Боевой клич!",
				"text": "%s играет «Боевой клич». Каждый не беззащитный (кроме Тиёмэ): сыграть Парирование (Хандзо может Оружием) или получить 1 ранение." % name_of.call(source_id),
				"alert": true,
			}
		"jujutsu":
			var source_id := UiTexts.i(pub.get("source_id", -1), -1)
			return {
				"title": "Дзюдзюцу!",
				"text": "%s играет «Дзюдзюцу». Каждый не беззащитный (кроме Тиёмэ): сбросить Оружие из руки или получить 1 ранение." % name_of.call(source_id),
				"alert": true,
			}
		"bushido":
			var flipped_def := UiTexts.s(UiTexts.d(pub.get("flipped", {})).get("def", ""))
			return {
				"title": "Бусидо!",
				"text": "В начале вашего хода открыта верхняя карта колоды: «%s». Это Оружие — сбросьте Оружие из руки и передайте Бусидо следующему игроку или потеряйте 1 честь и сбросьте Бусидо." % UiTexts.card_name_ru(flipped_def),
				"alert": false,
			}
		"ieyasu_draw":
			var draws := UiTexts.i(pub.get("draws", 0))
			var top_def := UiTexts.s(UiTexts.d(pub.get("discard_top", {})).get("def", ""))
			return {
				"title": "Первый добор Иэясу",
				"text": "Вы — Иэясу. В фазе добора (%d карт) можно взять верхнюю карту сброса «%s» как первую карту, а остальные взять из колоды — или взять все карты из колоды." % [draws, UiTexts.card_name_ru(top_def)],
				"alert": false,
			}
	return {"title": "Требуется ваш ответ", "text": "Игра ожидает вашего решения.", "alert": false}


## Renders the prompt. choosing == true shows the card-pick hint with a Back button.
func setup(
		pending: Dictionary,
		you: Dictionary,
		options: Array,
		player_count: int,
		names: Dictionary,
		choosing: bool = false,
		choosing_decision: String = ""
) -> void:
	_ensure_built()
	for child in _box.get_children():
		_box.remove_child(child)
		child.queue_free()
	var info := describe(pending, names)
	_apply_panel_style(UiTheme.RED_BRIGHT if UiTexts.b(info.get("alert", false)) else UiTheme.GOLD, UiTexts.b(info.get("alert", false)))

	if choosing:
		var title_lbl := UiKit.title("Выберите карту в руке", 20, UiTheme.GOLD_LIGHT)
		_box.add_child(title_lbl)
		var pick_text := "Нажмите на подходящую карту в руке."
		if choosing_decision == "parry":
			pick_text = "Нажмите на карту «Парирование» в руке — она примет удар на себя."
		elif choosing_decision == "weapon_parry":
			pick_text = "Нажмите на карту Оружия в руке — способность Хандзо позволит парировать ею."
		elif choosing_decision == "discard_weapon":
			pick_text = "Нажмите на карту Оружия в руке, чтобы сбросить её."
		_box.add_child(UiKit.wrap_label(pick_text, 13, UiTheme.CREAM))
		var back_row := UiKit.hbox(8)
		var back_btn := UiKit.button("← Назад к вариантам ответа", "PromptButton", 0.0, 34.0)
		back_btn.add_theme_font_size_override("font_size", 13)
		back_btn.pressed.connect(func() -> void: cancel_requested.emit())
		back_row.add_child(back_btn)
		back_row.add_child(UiKit.label("Esc — отмена выбора", 12, UiTheme.MUTED))
		_box.add_child(back_row)
		return

	var head := UiKit.hbox(10)
	var title_lbl := UiKit.title(UiTexts.s(info.get("title", "Требуется ответ")), 20, UiTheme.RED_BRIGHT if UiTexts.b(info.get("alert", false)) else UiTheme.GOLD_LIGHT)
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title_lbl)
	head.add_child(UiKit.chip("ВАШ ОТВЕТ", UiTheme.GOLD_LIGHT, 10, true))
	_box.add_child(head)
	_box.add_child(UiKit.wrap_label(UiTexts.s(info.get("text", "")), 13, UiTheme.CREAM))
	_box.add_child(UiKit.divider(Color(0.85, 0.66, 0.29, 0.28), 1))

	if options.is_empty():
		_box.add_child(UiKit.wrap_label("Доступных вариантов ответа нет — игра продолжит ход автоматически.", 12, UiTheme.MUTED))
		return

	for raw_decision in options:
		var decision := UiTexts.s(raw_decision)
		var row := UiKit.hbox(10)
		var btn := UiKit.button(option_label(decision, you, player_count), "PromptButton", 268.0, 34.0)
		btn.add_theme_font_size_override("font_size", 14)
		btn.pressed.connect(func() -> void: option_chosen.emit(decision))
		row.add_child(btn)
		var hint_lbl := UiKit.wrap_label(option_hint(decision, pending), 12, UiTheme.CREAM_DIM)
		hint_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(hint_lbl)
		_box.add_child(row)
