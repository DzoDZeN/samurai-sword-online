extends RefCounted
## Builds the scrollable "Персонажи и множители" reference shown from the main menu.
## All numbers come from CardCatalog (single source of truth) so the reference
## stays in sync with the rules engine.
## No class_name: use preload("res://scripts/ui/components/reference_content.gd").

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const UiTexts = preload("res://scripts/ui/ui_texts.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")
const CardCatalog = preload("res://scripts/game/core/card_catalog.gd")

const PLAYER_COUNTS := [3, 4, 5, 6, 7]
const ROLE_ORDER := ["shogun", "samurai", "ninja", "ronin"]


static func build() -> Control:
	var root := UiKit.vbox(12)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.mouse_filter = Control.MOUSE_FILTER_PASS

	root.add_child(UiKit.label("Множители чести ролей", 17, UiTheme.GOLD_LIGHT, true))
	root.add_child(_multiplier_table())
	root.add_child(UiKit.wrap_label(
		"Личный счёт = очки чести × множитель роли + бонус «Даймё» (по 1 за каждую карту «Даймё» в руке; не умножается, у Ронина — 0).\n"
		+ "* В игре на 4 игроков Ниндзя с большим числом звёзд получает ×2, с меньшим — ×1.",
		12, UiTheme.CREAM_DIM))

	root.add_child(UiKit.spacer(false, false, Vector2(0, 2)))
	root.add_child(UiKit.label("Персонажи", 17, UiTheme.GOLD_LIGHT, true))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 8)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.mouse_filter = Control.MOUSE_FILTER_PASS
	for raw_id in CardCatalog.CHARACTER_IDS:
		grid.add_child(_character_entry(UiTexts.s(raw_id)))
	root.add_child(grid)
	return root


## Cell text for the role multiplier table (docs/game-rules.md §10.1).
static func multiplier_text(role: String, player_count: int) -> String:
	var role_set_raw: Variant = CardCatalog.ROLE_SETS.get(player_count, {})
	if typeof(role_set_raw) != TYPE_DICTIONARY:
		return "—"
	var role_set: Dictionary = role_set_raw
	if UiTexts.i(role_set.get(role, 0)) <= 0:
		return "—"
	if role == "ninja" and player_count == 4:
		return "×1 / ×2*"
	return "×%d" % CardCatalog.multiplier(role, player_count)


static func _character_entry(char_id: String) -> Control:
	var info := UiTexts.character(char_id)
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	panel.add_theme_stylebox_override("panel", UiTheme.flat(Color("241b17"), Color(0.85, 0.66, 0.29, 0.25), 1, 8, 8, 6))
	var row := UiKit.hbox(8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(row)

	var art := UiTheme.character_art(char_id)
	if art != null:
		var portrait := TextureRect.new()
		portrait.texture = art
		portrait.custom_minimum_size = Vector2(36, 36)
		portrait.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(portrait)

	var col := UiKit.vbox(2)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(col)

	var head := UiKit.hbox(6)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(UiKit.label(UiTexts.s(info.get("name_ru", char_id)), 14, UiTheme.CREAM, true))
	head.add_child(UiKit.spacer(true))
	var res_lbl := UiKit.label("Стойкость %d" % UiTexts.i(info.get("resilience", 4), 4), 11, UiTheme.GOLD, true)
	res_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(res_lbl)
	col.add_child(head)

	var text_lbl := UiKit.wrap_label(UiTexts.s(info.get("text_ru", "")), 12, UiTheme.CREAM_DIM)
	text_lbl.custom_minimum_size.x = 280.0
	text_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(text_lbl)
	return panel


static func _multiplier_table() -> Control:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_theme_stylebox_override("panel", UiTheme.flat(Color("1d1714"), Color(0.85, 0.66, 0.29, 0.28), 1, 8, 10, 8))
	var grid := GridContainer.new()
	grid.columns = 1 + PLAYER_COUNTS.size()
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 6)
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(grid)

	grid.add_child(_cell("Роль", 12, UiTheme.MUTED, true, HORIZONTAL_ALIGNMENT_LEFT, 88.0))
	for raw_count in PLAYER_COUNTS:
		var count := UiTexts.i(raw_count)
		grid.add_child(_cell("%d игроков" % count, 12, UiTheme.MUTED, true, HORIZONTAL_ALIGNMENT_CENTER, 96.0))
	for role in ROLE_ORDER:
		grid.add_child(_cell(UiTexts.role_name(role), 13, UiTheme.role_color(role), true, HORIZONTAL_ALIGNMENT_LEFT, 88.0))
		for raw_count in PLAYER_COUNTS:
			var count := UiTexts.i(raw_count)
			var cell_text := multiplier_text(role, count)
			var color := UiTheme.GOLD_LIGHT if cell_text != "—" else UiTheme.MUTED
			grid.add_child(_cell(cell_text, 13, color, cell_text != "—", HORIZONTAL_ALIGNMENT_CENTER, 96.0))
	return panel


static func _cell(text: String, size: int, color: Color, bold: bool, align: HorizontalAlignment, min_width: float) -> Label:
	var lbl := UiKit.label(text, size, color, bold, align)
	lbl.custom_minimum_size.x = min_width
	return lbl
