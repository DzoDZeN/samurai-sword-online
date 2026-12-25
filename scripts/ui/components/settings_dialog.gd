extends Control
## Settings modal panel opened from the main menu and from the game table.
## Persists player_name, fullscreen, vsync, master_volume, sfx_enabled and
## sfx_volume through the Settings autoload.
## Emits preview_requested when a sound control changes so the owner screen can
## play a short confirmation effect at the new volume.
## No class_name: use preload("res://scripts/ui/components/settings_dialog.gd").

signal closed
signal preview_requested(snd_name: String)

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const UiTexts = preload("res://scripts/ui/ui_texts.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")
const PREVIEW_INTERVAL_MS := 140

var _built := false
var _name_edit: LineEdit = null
var _fullscreen_check: CheckButton = null
var _vsync_check: CheckButton = null
var _volume_slider: HSlider = null
var _volume_value: Label = null
var _sfx_enabled_check: CheckButton = null
var _sfx_volume_slider: HSlider = null
var _sfx_volume_value: Label = null
var _name_dirty := false
var _last_preview_ms := -100000


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ensure_built()
	visible = false


func _ensure_built() -> void:
	if _built:
		return
	_built = true
	mouse_filter = Control.MOUSE_FILTER_STOP

	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.015, 0.015, 0.74)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UiTheme.panel_box(14, 24, UiTheme.GOLD_DIM, Color("1c1512")))
	center.add_child(panel)

	var root := UiKit.vbox(12)
	root.custom_minimum_size.x = 520
	panel.add_child(root)

	var title := UiKit.title("Настройки", 26, UiTheme.GOLD_LIGHT)
	root.add_child(title)
	root.add_child(UiKit.divider(Color(0.85, 0.66, 0.29, 0.35), 1))

	# --- Player name ---
	var name_lbl := UiKit.label("Имя игрока", 15, UiTheme.GOLD_LIGHT, true)
	root.add_child(name_lbl)
	_name_edit = LineEdit.new()
	_name_edit.placeholder_text = "От 2 до 20 символов"
	_name_edit.max_length = 20
	_name_edit.text_changed.connect(_on_name_changed)
	_name_edit.text_submitted.connect(_on_name_submitted)
	_name_edit.focus_exited.connect(_commit_name)
	root.add_child(_name_edit)

	# --- Display toggles ---
	_fullscreen_check = CheckButton.new()
	_fullscreen_check.text = "Полноэкранный режим"
	_fullscreen_check.toggled.connect(_on_fullscreen_toggled)
	root.add_child(_fullscreen_check)

	_vsync_check = CheckButton.new()
	_vsync_check.text = "Вертикальная синхронизация"
	_vsync_check.toggled.connect(_on_vsync_toggled)
	root.add_child(_vsync_check)

	# --- Sound: master volume, effects toggle and effects volume ---
	var volume_row := UiKit.hbox(12)
	var volume_lbl := UiKit.label("Общая громкость", 15, UiTheme.GOLD_LIGHT, true)
	volume_lbl.custom_minimum_size.x = 170
	volume_row.add_child(volume_lbl)
	_volume_slider = HSlider.new()
	_volume_slider.min_value = 0.0
	_volume_slider.max_value = 100.0
	_volume_slider.step = 1.0
	_volume_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_volume_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_volume_slider.custom_minimum_size = Vector2(220, 24)
	_volume_slider.value_changed.connect(_on_volume_changed)
	volume_row.add_child(_volume_slider)
	_volume_value = UiKit.label("100%", 15, UiTheme.CREAM, true, HORIZONTAL_ALIGNMENT_RIGHT)
	_volume_value.custom_minimum_size.x = 54
	volume_row.add_child(_volume_value)
	root.add_child(volume_row)

	_sfx_enabled_check = CheckButton.new()
	_sfx_enabled_check.text = "Звуки"
	_sfx_enabled_check.toggled.connect(_on_sfx_enabled_toggled)
	root.add_child(_sfx_enabled_check)

	var sfx_row := UiKit.hbox(12)
	var sfx_lbl := UiKit.label("Громкость звуков", 15, UiTheme.GOLD_LIGHT, true)
	sfx_lbl.custom_minimum_size.x = 170
	sfx_row.add_child(sfx_lbl)
	_sfx_volume_slider = HSlider.new()
	_sfx_volume_slider.min_value = 0.0
	_sfx_volume_slider.max_value = 100.0
	_sfx_volume_slider.step = 1.0
	_sfx_volume_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sfx_volume_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_sfx_volume_slider.custom_minimum_size = Vector2(220, 24)
	_sfx_volume_slider.value_changed.connect(_on_sfx_volume_changed)
	sfx_row.add_child(_sfx_volume_slider)
	_sfx_volume_value = UiKit.label("100%", 15, UiTheme.CREAM, true, HORIZONTAL_ALIGNMENT_RIGHT)
	_sfx_volume_value.custom_minimum_size.x = 54
	sfx_row.add_child(_sfx_volume_value)
	root.add_child(sfx_row)

	root.add_child(UiKit.divider(Color(0.85, 0.66, 0.29, 0.25), 1))

	var buttons := UiKit.hbox(10)
	buttons.alignment = BoxContainer.ALIGNMENT_END
	var done_btn := UiKit.button("Готово", "PrimaryButton", 160.0, 42.0)
	done_btn.pressed.connect(close)
	buttons.add_child(done_btn)
	root.add_child(buttons)


func open() -> void:
	_ensure_built()
	_name_dirty = false
	_name_edit.text = UiTexts.s(Settings.get_value("player_name", ""))
	_fullscreen_check.set_pressed_no_signal(UiTexts.b(Settings.get_value("fullscreen", false)))
	_vsync_check.set_pressed_no_signal(UiTexts.b(Settings.get_value("vsync", true)))
	var volume := clampf(float(Settings.get_value("master_volume", 1.0)), 0.0, 1.0)
	_volume_slider.set_value_no_signal(round(volume * 100.0))
	_volume_value.text = UiKit.percent_text(volume)
	var sfx_on := bool(Settings.get_value("sfx_enabled", true))
	_sfx_enabled_check.set_pressed_no_signal(sfx_on)
	var sfx_volume := clampf(float(Settings.get_value("sfx_volume", 1.0)), 0.0, 1.0)
	_sfx_volume_slider.set_value_no_signal(round(sfx_volume * 100.0))
	_sfx_volume_slider.editable = sfx_on
	_sfx_volume_value.text = UiKit.percent_text(sfx_volume)
	_sfx_volume_value.modulate = Color(1, 1, 1, 1.0 if sfx_on else 0.5)
	visible = true
	move_to_front()
	_name_edit.call_deferred("grab_focus")


func close() -> void:
	if not visible:
		return
	_commit_name()
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey:
		var key_event := event as InputEventKey
		if key_event.pressed and not key_event.echo and key_event.keycode == KEY_ESCAPE:
			get_viewport().set_input_as_handled()
			close()


func _on_name_changed(new_text: String) -> void:
	_name_dirty = true
	Settings.set_value("player_name", new_text.strip_edges(), false)


func _on_name_submitted(_text: String) -> void:
	_commit_name()


func _commit_name() -> void:
	if _name_edit == null:
		return
	var cleaned := _name_edit.text.strip_edges()
	if _name_edit.text != cleaned:
		_name_edit.text = cleaned
	if _name_dirty or cleaned != UiTexts.s(Settings.get_value("player_name", "")):
		Settings.set_value("player_name", cleaned)
	_name_dirty = false


func _on_fullscreen_toggled(pressed: bool) -> void:
	Settings.set_value("fullscreen", pressed)


func _on_vsync_toggled(pressed: bool) -> void:
	Settings.set_value("vsync", pressed)


func _on_volume_changed(value: float) -> void:
	var volume := clampf(value / 100.0, 0.0, 1.0)
	_volume_value.text = UiKit.percent_text(volume)
	Settings.set_value("master_volume", volume)


func _on_sfx_enabled_toggled(pressed: bool) -> void:
	Settings.set_value("sfx_enabled", pressed)
	_sfx_volume_slider.editable = pressed
	_sfx_volume_value.modulate = Color(1, 1, 1, 1.0 if pressed else 0.5)
	if pressed:
		_emit_preview("ui_click")


func _on_sfx_volume_changed(value: float) -> void:
	var volume := clampf(value / 100.0, 0.0, 1.0)
	_sfx_volume_value.text = UiKit.percent_text(volume)
	Settings.set_value("sfx_volume", volume)
	_emit_preview("ui_click")


func _emit_preview(snd_name: String) -> void:
	if not bool(Settings.get_value("sfx_enabled", true)):
		return
	if clampf(float(Settings.get_value("sfx_volume", 1.0)), 0.0, 1.0) <= 0.001:
		return
	var now := Time.get_ticks_msec()
	if now - _last_preview_ms < PREVIEW_INTERVAL_MS:
		return
	_last_preview_ms = now
	preview_requested.emit(snd_name)
