extends Control
## Hand card widget: type colour, original art, Russian/English name, weapon numbers,
## short text, hover raise and selection glow. Purely presentational: emits clicked(uid).
## No class_name: use preload("res://scripts/ui/components/card_view.gd").

signal clicked(uid: int)
signal hover_changed(uid: int, hovered: bool)

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const UiTexts = preload("res://scripts/ui/ui_texts.gd")

## Keep in sync with HandView.CARD_SIZE.
const CARD_SIZE := Vector2(112, 160)
const HOVER_LIFT := 16.0

var uid: int = 0
var def_id: String = ""
var info: Dictionary = {}
var interactive := false
var emphasized := false
var dimmed := false
var hover_lift_enabled := true
var home_position := Vector2.ZERO

var _built := false
var _hovered := false
var _pulse := 0.0
var _hover_tween: Tween = null
var _pulse_tween: Tween = null
var _bg_normal: StyleBoxFlat = null
var _bg_hover: StyleBoxFlat = null
var _stripe: StyleBoxFlat = null
var _art: TextureRect = null
var _name_label: Label = null
var _en_label: Label = null
var _text_label: Label = null
var _type_label: Label = null
var _hint_label: Label = null


func _ready() -> void:
	_ensure_built()


func configure(card_ref: Dictionary, base_interactive: bool = false) -> void:
	_ensure_built()
	uid = UiTexts.i(card_ref.get("uid", 0))
	def_id = UiTexts.s(card_ref.get("def", ""))
	info = UiTexts.card(def_id)
	interactive = base_interactive
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if interactive else Control.CURSOR_ARROW
	tooltip_text = UiTexts.card_tooltip(def_id)
	_apply_content()


func _ensure_built() -> void:
	if _built:
		return
	_built = true
	custom_minimum_size = CARD_SIZE
	size = CARD_SIZE
	pivot_offset = CARD_SIZE * 0.5
	clip_contents = false
	_build_styleboxes()
	_build_labels()
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)
	resized.connect(_layout_labels)
	_layout_labels()


func _build_styleboxes() -> void:
	var type_color := UiTheme.type_color(UiTexts.s(info.get("type", "action")))
	_bg_normal = UiTheme.flat(Color("211916"), Color(type_color.r, type_color.g, type_color.b, 0.72), 1, 8, 0, 0, 5)
	_bg_hover = UiTheme.flat(Color("2b211b"), UiTheme.GOLD_LIGHT, 2, 8, 0, 0, 7)
	_stripe = UiTheme.flat(type_color, Color.TRANSPARENT, 0, 3)


func _build_labels() -> void:
	_type_label = Label.new()
	_type_label.add_theme_font_size_override("font_size", 8)
	_type_label.add_theme_font_override("font", UiTheme.bold_font())
	_type_label.clip_text = true
	_type_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_type_label)

	_art = TextureRect.new()
	_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_art.visible = false
	add_child(_art)

	_name_label = Label.new()
	_name_label.add_theme_font_override("font", UiTheme.bold_font())
	_name_label.add_theme_font_size_override("font_size", 11)
	_name_label.add_theme_color_override("font_color", UiTheme.CREAM)
	_name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_name_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_name_label.max_lines_visible = 2
	_name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_name_label)

	_en_label = Label.new()
	_en_label.add_theme_font_size_override("font_size", 8)
	_en_label.add_theme_color_override("font_color", UiTheme.MUTED)
	_en_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_en_label.clip_text = true
	_en_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_en_label)

	_text_label = Label.new()
	_text_label.add_theme_font_size_override("font_size", 10)
	_text_label.add_theme_color_override("font_color", UiTheme.CREAM_DIM)
	_text_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_text_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_text_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text_label.max_lines_visible = 2
	_text_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_text_label)

	_hint_label = Label.new()
	_hint_label.add_theme_font_size_override("font_size", 9)
	_hint_label.add_theme_font_override("font", UiTheme.bold_font())
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_hint_label.clip_text = true
	_hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hint_label)


func _layout_labels() -> void:
	if not _built:
		return
	var w := CARD_SIZE.x
	_type_label.position = Vector2(12, 4)
	_type_label.size = Vector2(50, 11)
	_art.position = Vector2(12, 19)
	_art.size = Vector2(92, 53)
	_name_label.position = Vector2(9, 75)
	_name_label.size = Vector2(w - 17, 29)
	_en_label.position = Vector2(9, 105)
	_en_label.size = Vector2(w - 17, 10)
	_text_label.position = Vector2(9, 119)
	_text_label.size = Vector2(w - 17, 26)
	_hint_label.position = Vector2(9, 146)
	_hint_label.size = Vector2(w - 17, 12)


func _apply_content() -> void:
	if not _built:
		return
	var card_type := UiTexts.s(info.get("type", "action"))
	var type_color := UiTheme.type_color(card_type)
	_build_styleboxes()
	_type_label.text = UiTexts.type_name(card_type).to_upper()
	_type_label.add_theme_color_override("font_color", type_color)
	var art_tex := UiTheme.texture(UiTheme.card_art_path(def_id))
	_art.texture = art_tex
	_art.visible = art_tex != null
	_name_label.text = UiTexts.s(info.get("name_ru", def_id))
	_en_label.text = UiTexts.s(info.get("name", def_id))
	_text_label.text = UiTexts.card_face_text(def_id)
	_hint_label.text = _hint_text()
	_hint_label.add_theme_color_override("font_color", Color(type_color.r, type_color.g, type_color.b, 0.95))
	_create_number_badges()
	queue_redraw()


func _hint_text() -> String:
	var card_type := UiTexts.s(info.get("type", "action"))
	if card_type == "weapon":
		var difficulty := UiTexts.i(info.get("difficulty", 0))
		var damage := UiTexts.i(info.get("damage", 0))
		return "слож. %d · урон %d" % [difficulty, damage]
	if def_id == "parry":
		return "только ответ"
	if def_id == "battle_cry" or def_id == "jujutsu" or def_id == "tea_ceremony" or def_id == "daimyo":
		return "без цели"
	if def_id == "breathing" or def_id == "diversion" or def_id == "geisha" or def_id == "bushido":
		return "нужна цель"
	return ""


func _create_number_badges() -> void:
	for old in get_children():
		if old.has_meta("badge"):
			remove_child(old)
			old.queue_free()
	var card_type := UiTexts.s(info.get("type", "action"))
	if card_type != "weapon":
		return
	var difficulty := UiTexts.i(info.get("difficulty", 0))
	var damage := UiTexts.i(info.get("damage", 0))
	var diff_badge := _make_badge(str(difficulty), Vector2(63, 4), Color("263a52"), UiTheme.BLUE)
	diff_badge.tooltip_text = "Сложность оружия: %d" % difficulty
	add_child(diff_badge)
	var dmg_badge := _make_badge(str(damage), Vector2(85, 4), Color("4c1d17"), UiTheme.RED_BRIGHT)
	dmg_badge.tooltip_text = "Ранения при попадании: %d" % damage
	add_child(dmg_badge)


func _make_badge(text: String, pos: Vector2, bg: Color, border: Color) -> Label:
	var badge := Label.new()
	badge.set_meta("badge", true)
	badge.text = text
	badge.add_theme_font_override("font", UiTheme.bold_font())
	badge.add_theme_font_size_override("font_size", 11)
	badge.add_theme_color_override("font_color", UiTheme.CREAM)
	badge.add_theme_stylebox_override("normal", UiTheme.flat(bg, border, 1, 8, 5, 0))
	badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	badge.position = pos
	badge.size = Vector2(20, 16)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return badge


func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, CARD_SIZE)
	if _hovered and interactive and not dimmed:
		draw_style_box(_bg_hover, rect)
	else:
		draw_style_box(_bg_normal, rect)
	if _stripe != null:
		draw_style_box(_stripe, Rect2(4, 6, 5, CARD_SIZE.y - 12))
	draw_line(Vector2(10, 117), Vector2(CARD_SIZE.x - 9, 117), Color(0.85, 0.66, 0.29, 0.3), 1.0)
	if emphasized:
		var a := 0.5 + 0.5 * _pulse
		draw_rect(rect.grow(1.5), Color(UiTheme.GOLD_LIGHT.r, UiTheme.GOLD_LIGHT.g, UiTheme.GOLD_LIGHT.b, a), false, 2.5)
	if dimmed:
		draw_rect(rect, Color(0.04, 0.032, 0.03, 0.58))
		draw_style_box(_bg_normal, rect)


# --- State setters -----------------------------------------------------------

func set_interactive(value: bool) -> void:
	if interactive == value:
		return
	interactive = value
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if interactive else Control.CURSOR_ARROW
	if _hovered and not interactive:
		_hovered = false
		_apply_hover_position(true)
	queue_redraw()


func set_emphasized(value: bool) -> void:
	if emphasized == value:
		return
	emphasized = value
	if emphasized:
		_start_pulse()
	else:
		_stop_pulse()
	queue_redraw()


func set_dimmed(value: bool) -> void:
	if dimmed == value:
		return
	dimmed = value
	if dimmed and _hovered:
		_hovered = false
		_apply_hover_position(true)
	queue_redraw()


func set_home(pos: Vector2, animate: bool = true) -> void:
	home_position = pos
	if not animate:
		if _hover_tween != null and _hover_tween.is_valid():
			_hover_tween.kill()
		position = _hover_target()
		return
	_apply_hover_position(true)


func set_hovered(hovered: bool) -> void:
	if _hovered == hovered:
		return
	_hovered = hovered
	_apply_hover_position(true)
	queue_redraw()


func is_hovered() -> bool:
	return _hovered


## Position the card should occupy right now: lifted while hovered and usable,
## otherwise exactly its home slot (fixes cards staying raised after mouse exit).
func _hover_target() -> Vector2:
	if _hovered and interactive and hover_lift_enabled and not dimmed:
		return home_position - Vector2(0, HOVER_LIFT)
	return home_position


func _apply_hover_position(animate: bool = true) -> void:
	if _hover_tween != null and _hover_tween.is_valid():
		_hover_tween.kill()
	var target := _hover_target()
	if not animate:
		position = target
		return
	_hover_tween = create_tween()
	_hover_tween.tween_property(self, "position", target, 0.1).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


# --- Input / pulse -----------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse_event := event as InputEventMouseButton
		if mouse_event.button_index == MOUSE_BUTTON_LEFT and mouse_event.pressed:
			accept_event()
			if interactive:
				clicked.emit(uid)


func _on_mouse_entered() -> void:
	hover_changed.emit(uid, true)


func _on_mouse_exited() -> void:
	hover_changed.emit(uid, false)


func _start_pulse() -> void:
	if _pulse_tween != null and _pulse_tween.is_valid():
		_pulse_tween.kill()
	_pulse_tween = create_tween().set_loops()
	_pulse_tween.tween_method(_set_pulse, 0.0, 1.0, 0.7).set_trans(Tween.TRANS_SINE)
	_pulse_tween.tween_method(_set_pulse, 1.0, 0.0, 0.7).set_trans(Tween.TRANS_SINE)


func _stop_pulse() -> void:
	if _pulse_tween != null and _pulse_tween.is_valid():
		_pulse_tween.kill()
	_pulse_tween = null
	_pulse = 0.0


func _set_pulse(value: float) -> void:
	_pulse = value
	queue_redraw()
