extends PanelContainer
## Lobby player row: seat number, name, owner crown, ready state, connection state.
## No class_name: use preload("res://scripts/ui/components/player_list_item.gd").

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const UiTexts = preload("res://scripts/ui/ui_texts.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")


func setup(player: Dictionary, is_you: bool = false) -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(0, 58)
	var is_ready := UiTexts.b(player.get("ready", false))
	var is_owner := UiTexts.b(player.get("is_owner", false))
	var is_connected := UiTexts.b(player.get("connected", true))
	var seat := UiTexts.i(player.get("seat", 0))
	var border := UiTheme.GOLD if is_you else UiTheme.PANEL_BORDER
	var bg := Color("241b16") if is_you else Color("1a1411")
	if not is_connected:
		bg = Color("191413")
	var sb := UiTheme.flat(Color(bg.r, bg.g, bg.b, 0.95), Color(border.r, border.g, border.b, 0.85 if is_you else 0.7), 2 if is_you else 1, 10, 12, 8)
	add_theme_stylebox_override("panel", sb)

	for child in get_children():
		remove_child(child)
		child.queue_free()

	var row := UiKit.hbox(12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)

	# Seat badge.
	var seat_panel := UiKit.panel(4, 8, Color("130f0e"), UiTheme.PANEL_BORDER, 1, false)
	seat_panel.custom_minimum_size = Vector2(40, 40)
	seat_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var seat_lbl := UiKit.label(str(seat + 1), 17, UiTheme.GOLD_LIGHT, true, HORIZONTAL_ALIGNMENT_CENTER)
	seat_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	seat_panel.add_child(seat_lbl)
	row.add_child(seat_panel)

	# Name and sub-line.
	var text_box := UiKit.vbox(1)
	text_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	text_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var name_row := UiKit.hbox(8)
	var name_lbl := UiKit.label(UiTexts.s(player.get("name", "?")), 18, UiTheme.CREAM if is_connected else UiTheme.MUTED, true)
	name_lbl.clip_text = true
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_row.add_child(name_lbl)
	if is_you:
		name_row.add_child(UiKit.chip("это вы", UiTheme.GOLD, 11))
	if is_owner:
		var owner_box := UiKit.hbox(4)
		owner_box.add_child(UiTheme.make_icon("res://assets/ui/icon_crown.svg", 18))
		owner_box.add_child(UiKit.label("Владелец лобби", 12, UiTheme.GOLD_LIGHT, true))
		name_row.add_child(owner_box)
	text_box.add_child(name_row)
	var sub_parts: Array[String] = ["Место %d" % (seat + 1)]
	if not is_connected:
		sub_parts.append("нет связи — место сохранено")
	var sub_lbl := UiKit.label(" · ".join(sub_parts), 12, UiTheme.ORANGE if not is_connected else UiTheme.MUTED)
	text_box.add_child(sub_lbl)
	row.add_child(text_box)

	# Ready state.
	var ready_chip: PanelContainer
	if is_ready:
		ready_chip = UiKit.chip("✓ Готов", UiTheme.GREEN, 14, false)
	else:
		ready_chip = UiKit.chip("… Не готов", UiTheme.MUTED, 14, false)
	ready_chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ready_chip.custom_minimum_size = Vector2(104, 32)
	var ready_lbl := ready_chip.get_node_or_null("ChipLabel") as Label
	if ready_lbl != null:
		ready_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		ready_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(ready_chip)
