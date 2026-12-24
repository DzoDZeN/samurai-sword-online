extends RefCounted
## Small builders for consistent Control trees (labels, buttons, panels, chips).
## No class_name: use const UiKit = preload("res://scripts/ui/ui_kit.gd").

const UiTheme = preload("res://scripts/ui/ui_theme.gd")


static func label(
		text: String,
		size: int = 16,
		color: Color = UiTheme.CREAM,
		bold: bool = false,
		align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT
) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", size)
	lbl.add_theme_color_override("font_color", color)
	if bold:
		lbl.add_theme_font_override("font", UiTheme.bold_font())
	lbl.horizontal_alignment = align
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return lbl


static func title(text: String, size: int = 32, color: Color = UiTheme.GOLD_LIGHT, align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var lbl := label(text, size, color, false, align)
	lbl.add_theme_font_override("font", UiTheme.title_font())
	lbl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.75))
	lbl.add_theme_constant_override("shadow_offset_x", 0)
	lbl.add_theme_constant_override("shadow_offset_y", 3)
	lbl.add_theme_constant_override("shadow_outline_size", 2)
	return lbl


static func wrap_label(
		text: String,
		size: int = 15,
		color: Color = UiTheme.CREAM,
		bold: bool = false,
		align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT
) -> Label:
	var lbl := label(text, size, color, bold, align)
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return lbl


static func button(text: String, variation: String = "", min_width: float = 0.0, min_height: float = 0.0) -> Button:
	var btn := Button.new()
	btn.text = text
	if variation != "":
		btn.theme_type_variation = StringName(variation)
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if min_width > 0.0:
		btn.custom_minimum_size.x = min_width
	if min_height > 0.0:
		btn.custom_minimum_size.y = min_height
	return btn


static func panel(
		pad: int = 16,
		radius: int = 12,
		bg: Color = UiTheme.PANEL_BG,
		border: Color = UiTheme.PANEL_BORDER,
		border_width: int = 1,
		shadow: bool = true
) -> PanelContainer:
	var pnl := PanelContainer.new()
	var sb := UiTheme.flat(Color(bg.r, bg.g, bg.b, bg.a), border, border_width, radius, pad, pad, 8 if shadow else 0)
	if shadow:
		sb.shadow_color = Color(0, 0, 0, 0.45)
	pnl.add_theme_stylebox_override("panel", sb)
	return pnl


static func hbox(sep: int = 8) -> HBoxContainer:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", sep)
	return box


static func vbox(sep: int = 8) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", sep)
	return box


static func spacer(expand_h: bool = true, expand_v: bool = false, min_size: Vector2 = Vector2.ZERO) -> Control:
	var c := Control.new()
	c.custom_minimum_size = min_size
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if expand_h:
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if expand_v:
		c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return c


static func chip(text: String, color: Color, font_size: int = 11, filled: bool = false) -> PanelContainer:
	var chip_panel := PanelContainer.new()
	var bg := Color(color.r, color.g, color.b, 0.24 if not filled else 0.85)
	var sb := UiTheme.flat(bg, color, 1, 6, 6, 1)
	chip_panel.add_theme_stylebox_override("panel", sb)
	chip_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var lbl := label(text, font_size, UiTheme.CREAM if not filled else Color("140f0d"), true)
	lbl.name = "ChipLabel"
	chip_panel.add_child(lbl)
	return chip_panel


static func divider(color: Color = Color(0.85, 0.66, 0.29, 0.35), height: int = 1) -> ColorRect:
	var rect := ColorRect.new()
	rect.color = color
	rect.custom_minimum_size = Vector2(0, height)
	rect.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rect


## Decorative divider with the divider.svg texture when available, else a plain line.
static func ornament_divider(width: float = 360.0) -> Control:
	var tex := UiTheme.texture("res://assets/ui/divider.svg")
	if tex != null:
		var rect := TextureRect.new()
		rect.texture = tex
		rect.custom_minimum_size = Vector2(width, 22)
		rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return rect
	var line := divider()
	line.custom_minimum_size = Vector2(width, 2)
	return line


static func set_label_text(node: Node, text: String) -> void:
	if node is Label:
		(node as Label).text = text


static func clear_children(node: Node) -> void:
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()


## Formats a float volume (0..1) as a percentage string.
static func percent_text(value: float) -> String:
	return "%d%%" % int(round(clampf(value, 0.0, 1.0) * 100.0))
