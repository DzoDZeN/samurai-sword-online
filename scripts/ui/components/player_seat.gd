extends PanelContainer
## Opponent seat panel for the game table: character portrait, name, character,
## role badge, resilience, honor, hand count, weapon counter, status markers
## and in-play properties. Emits clicked(player_id) when a target can be chosen
## by clicking the panel.
## No class_name: use preload("res://scripts/ui/components/player_seat.gd").

signal clicked(player_id: int)

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const UiTexts = preload("res://scripts/ui/ui_texts.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")

## Fits six opponents (6 × 198 + 5 × 6 = 1218 px) inside the 1260 px row.
const SEAT_SIZE := Vector2(198, 112)
const PORTRAIT_SIZE := 40

var player_id: int = 0
var _selectable := false
var _dimmed := false
var _hovered := false
var _glow := 0.0
var _glow_tween: Tween = null
var _built := false
var _box: VBoxContainer = null
var _is_active := false
var _is_defeated := false
var _active_time := 0.0
var _style_accum := 0.0


func _ready() -> void:
	_ensure_built()


func _ensure_built() -> void:
	if _built:
		return
	_built = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = SEAT_SIZE
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", 3)
	add_child(_box)
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)
	_apply_style()


## opts: selectable: bool, dimmed: bool, waiting: bool
func setup(player: Dictionary, opts: Dictionary = {}) -> void:
	_ensure_built()
	player_id = UiTexts.i(player.get("player_id", 0))
	_selectable = UiTexts.b(opts.get("selectable", false))
	_dimmed = UiTexts.b(opts.get("dimmed", false))
	tooltip_text = ""
	if _selectable:
		tooltip_text = "Нажмите, чтобы выбрать целью"
	elif _dimmed:
		tooltip_text = "Сейчас нельзя выбрать целью"
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if _selectable else Control.CURSOR_ARROW
	_is_active = UiTexts.b(player.get("is_active", false))
	_rebuild(player, opts)
	if tooltip_text == "":
		if _is_defeated:
			tooltip_text = "Обескровлен: стойкость 0 — игрок побеждён и беззащитен до начала своего следующего хода."
		elif _is_active:
			tooltip_text = "Сейчас ходит этот игрок."
	_apply_style()
	set_process(_is_active)
	if _selectable:
		_start_glow()
	else:
		_stop_glow()


func _process(delta: float) -> void:
	if not _is_active:
		return
	_active_time += delta
	_style_accum += delta
	if _style_accum >= 0.04:
		_style_accum = 0.0
		_apply_style()


func _rebuild(player: Dictionary, opts: Dictionary) -> void:
	for child in _box.get_children():
		_box.remove_child(child)
		child.queue_free()

	var is_active := UiTexts.b(player.get("is_active", false))
	var is_connected := UiTexts.b(player.get("connected", true))
	var is_harmless := UiTexts.b(player.get("is_harmless", false))
	var max_res := UiTexts.i(player.get("max_resilience", 0))
	var res := UiTexts.i(player.get("resilience", 0))
	var is_defeated := UiTexts.b(player.get("is_defeated", false)) or (max_res > 0 and res <= 0)
	_is_defeated = is_defeated
	var waiting := UiTexts.b(opts.get("waiting", false))
	var name_color := UiTheme.GOLD_LIGHT if is_active else UiTheme.CREAM
	var char_id := UiTexts.s(player.get("character", ""))

	# Block 1: portrait on the left + name / character rows on the right.
	var top := UiKit.hbox(6)
	var art := UiTheme.character_art(char_id)
	if art != null:
		var portrait := TextureRect.new()
		portrait.texture = art
		portrait.custom_minimum_size = Vector2(PORTRAIT_SIZE, PORTRAIT_SIZE)
		portrait.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
		top.add_child(portrait)
	var info_col := UiKit.vbox(2)
	info_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(info_col)

	# Row 1: name + active / offline markers.
	var row1 := UiKit.hbox(4)
	var name_lbl := UiKit.label(UiTexts.s(player.get("name", "?")), 14, name_color, true)
	name_lbl.clip_text = true
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row1.add_child(name_lbl)
	if is_active:
		var active_chip := UiKit.chip("ХОД", UiTheme.GOLD_LIGHT, 10, true)
		active_chip.name = "ActiveChip"
		row1.add_child(active_chip)
	if not is_connected:
		row1.add_child(UiKit.chip("оффлайн", UiTheme.ORANGE, 9))
	info_col.add_child(row1)

	# Row 2: character + role badge (+ ninja stars when revealed).
	var row2 := UiKit.hbox(4)
	var char_lbl := UiKit.label(UiTexts.character_name(char_id, UiTexts.s(player.get("character_name", char_id))), 12, UiTheme.CREAM_DIM)
	char_lbl.clip_text = true
	char_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	char_lbl.tooltip_text = UiTexts.character_tooltip(char_id)
	char_lbl.mouse_filter = Control.MOUSE_FILTER_PASS
	row2.add_child(char_lbl)
	var role := UiTexts.s(player.get("role", "hidden"))
	var revealed := UiTexts.b(player.get("role_revealed", role != "hidden"))
	if revealed and role != "hidden":
		var role_color := UiTheme.role_color(role)
		row2.add_child(UiKit.chip(UiTexts.role_name(role), role_color, 10, role == "shogun"))
		var stars := UiTexts.i(player.get("ninja_stars", 0))
		if role == "ninja" and stars > 0:
			var stars_box := UiKit.hbox(1)
			for k in stars:
				stars_box.add_child(UiTheme.make_icon("res://assets/ui/icon_ninja_star.svg", 11))
			row2.add_child(stars_box)
	else:
		row2.add_child(UiKit.chip("Роль скрыта", UiTheme.MUTED, 10))
	info_col.add_child(row2)
	_box.add_child(top)

	# Row 3: resilience hearts, honor, hand count.
	var row3 := UiKit.hbox(3)
	var hearts := UiKit.hbox(0)
	for k in max_res:
		var icon_path := "res://assets/ui/icon_heart.svg" if k < res else "res://assets/ui/icon_heart_empty.svg"
		hearts.add_child(UiTheme.make_icon(icon_path, 12))
	row3.add_child(hearts)
	row3.add_child(UiKit.label("%d/%d" % [res, max_res], 11, UiTheme.CREAM if res > 0 else UiTheme.RED_BRIGHT, true))
	row3.add_child(UiKit.spacer(false, false, Vector2(2, 0)))
	row3.add_child(UiTheme.make_icon("res://assets/ui/icon_honor.svg", 13))
	row3.add_child(UiKit.label(str(UiTexts.i(player.get("honor", 0))), 11, UiTheme.GOLD_LIGHT, true))
	row3.add_child(UiKit.spacer(true))
	row3.add_child(UiKit.label("Рука: %d" % UiTexts.i(player.get("hand_count", 0)), 11, UiTheme.CREAM_DIM))
	_box.add_child(row3)

	# Row 4: weapon counter + status markers.
	var row4 := UiKit.hbox(4)
	var weapons_text := "Меч: %d/%d" % [UiTexts.i(player.get("weapons_played", 0)), UiTexts.i(player.get("weapons_limit", 1))]
	row4.add_child(UiKit.label(weapons_text, 11, UiTheme.CREAM_DIM))
	row4.add_child(UiKit.spacer(true))
	if waiting:
		row4.add_child(UiKit.chip("отвечает…", UiTheme.ORANGE, 9))
	if is_defeated:
		var bleed_chip := UiKit.chip("Обескровлен", UiTheme.RED_BRIGHT, 9, true)
		bleed_chip.name = "BleedChip"
		bleed_chip.mouse_filter = Control.MOUSE_FILTER_PASS
		bleed_chip.tooltip_text = "Стойкость 0: игрок побеждён и беззащитен до начала своего следующего хода."
		row4.add_child(bleed_chip)
	elif is_harmless:
		row4.add_child(UiKit.chip("Беззащитен", UiTheme.BLUE, 9))
	_box.add_child(row4)

	# Row 5: in-play properties.
	var in_play: Array = UiTexts.a(player.get("in_play", []))
	if not in_play.is_empty():
		var flow := HFlowContainer.new()
		flow.add_theme_constant_override("h_separation", 4)
		flow.add_theme_constant_override("v_separation", 3)
		flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		for entry in in_play:
			if typeof(entry) != TYPE_DICTIONARY:
				continue
			var def_id := UiTexts.s(entry.get("def", ""))
			var prop_color := UiTheme.GOLD if def_id == "bushido" else UiTheme.type_color("property")
			var chip := UiKit.chip(UiTexts.property_chip_name(def_id), prop_color, 9)
			chip.tooltip_text = UiTexts.card_tooltip(def_id)
			chip.mouse_filter = Control.MOUSE_FILTER_PASS
			flow.add_child(chip)
		_box.add_child(flow)


func _apply_style() -> void:
	var border := Color("4d3c2a")
	var border_width := 1
	var bg := Color(0.105, 0.08, 0.068, 0.94)
	var shadow_color := Color(0, 0, 0, 0.4)
	var shadow_size := 5
	var shadow_offset := Vector2(0, 3)
	if _is_defeated and not _is_active:
		border = Color(0.82, 0.27, 0.2, 0.95)
		bg = Color(0.17, 0.075, 0.065, 0.96)
	if _is_active:
		var pulse := 0.5 + 0.5 * sin(_active_time * 3.4)
		border = UiTheme.GOLD_LIGHT.lerp(Color(1.0, 0.94, 0.74), pulse * 0.85)
		border_width = 3
		bg = Color(0.22, 0.11, 0.07, 0.98) if _is_defeated else Color(0.20, 0.15, 0.075, 0.98)
		shadow_color = Color(UiTheme.GOLD_LIGHT.r, UiTheme.GOLD_LIGHT.g, UiTheme.GOLD_LIGHT.b, 0.3 + 0.35 * pulse)
		shadow_size = 9 + int(round(5.0 * pulse))
		shadow_offset = Vector2.ZERO
	elif _selectable:
		var t := 0.55 + 0.45 * _glow
		border = Color(UiTheme.GOLD_LIGHT.r, UiTheme.GOLD_LIGHT.g, UiTheme.GOLD_LIGHT.b, t)
		border_width = 2
		bg = Color(0.17, 0.125, 0.075, 0.96)
	var sb := UiTheme.flat(bg, border, border_width, 10, 8, 6, shadow_size)
	sb.shadow_color = shadow_color
	sb.shadow_offset = shadow_offset
	add_theme_stylebox_override("panel", sb)
	modulate = Color(0.62, 0.6, 0.58, 0.9) if _dimmed and not _is_active else Color.WHITE


func _start_glow() -> void:
	if _glow_tween != null and _glow_tween.is_valid():
		return
	_glow_tween = create_tween().set_loops()
	_glow_tween.tween_method(_set_glow, 0.0, 1.0, 0.7).set_trans(Tween.TRANS_SINE)
	_glow_tween.tween_method(_set_glow, 1.0, 0.0, 0.7).set_trans(Tween.TRANS_SINE)


func _stop_glow() -> void:
	if _glow_tween != null and _glow_tween.is_valid():
		_glow_tween.kill()
	_glow_tween = null
	_glow = 0.0


func _set_glow(value: float) -> void:
	_glow = value
	_apply_style()


func _on_mouse_entered() -> void:
	_hovered = true
	if _selectable:
		_apply_style()


func _on_mouse_exited() -> void:
	_hovered = false
	if _selectable:
		_apply_style()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse_event := event as InputEventMouseButton
		if mouse_event.button_index == MOUSE_BUTTON_LEFT and mouse_event.pressed:
			accept_event()
			if _selectable:
				clicked.emit(player_id)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if _glow_tween != null and _glow_tween.is_valid():
			_glow_tween.kill()
