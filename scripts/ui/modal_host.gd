extends Control
## Modal dialogs (info / confirm / choice / custom content) rendered above everything.
## Blocks input to the screens below while open; Esc triggers the cancel button.
## No class_name: preloaded by scripts/ui/ui_manager.gd.

signal closed

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")

var _backdrop: ColorRect = null
var _center: CenterContainer = null
var _panel: PanelContainer = null
var _body: VBoxContainer = null
var _scroll_holder: Control = null
var _scroll: ScrollContainer = null
var _scroll_content: Control = null
var _open := false
var _on_button: Callable = Callable()
var _buttons: Array = []
var _cancel_value: Variant = null
var _has_cancel := false
var _tween: Tween = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visible = false

	_backdrop = ColorRect.new()
	_backdrop.color = Color(0.02, 0.015, 0.015, 0.74)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_backdrop)

	_center = CenterContainer.new()
	_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_center)

	_panel = PanelContainer.new()
	_panel.custom_minimum_size = Vector2(520, 0)
	_panel.add_theme_stylebox_override("panel", UiTheme.panel_box(14, 24, UiTheme.GOLD_DIM, Color("1c1512")))
	_center.add_child(_panel)

	_body = UiKit.vbox(12)
	_body.custom_minimum_size.x = 472
	_panel.add_child(_body)


func is_open() -> bool:
	return _open


func _input(event: InputEvent) -> void:
	if not _open:
		return
	if event is InputEventKey:
		var key_event := event as InputEventKey
		if key_event.pressed and not key_event.echo and key_event.keycode == KEY_ESCAPE:
			get_viewport().set_input_as_handled()
			_handle_escape()


func _handle_escape() -> void:
	if _has_cancel:
		_finish(_cancel_value)
	else:
		_finish(null)


# --- Public API --------------------------------------------------------------

func open_info(title_text: String, text: String, ok_text: String = "Понятно") -> void:
	open_custom(title_text, _make_text_body(text), [
		{"text": ok_text, "variation": "PrimaryButton", "value": "ok", "role": "cancel", "default": true},
	], Callable(), 560.0)


func open_confirm(title_text: String, text: String, confirm_text: String, on_confirm: Callable, cancel_text: String = "Отмена", danger: bool = true) -> void:
	open_custom(title_text, _make_text_body(text), [
		{"text": cancel_text, "variation": "", "value": "cancel", "role": "cancel"},
		{"text": confirm_text, "variation": "DangerButton" if danger else "PrimaryButton", "value": "confirm", "default": true},
	], func(value: Variant) -> void:
		if str(value) == "confirm":
			on_confirm.call()
	, 560.0)


## options: Array of {text: String, hint: String (optional), value: Variant}.
func open_choice(title_text: String, text: String, options: Array, on_choose: Callable, cancel_text: String = "Отмена") -> void:
	var content := UiKit.vbox(10)
	if text.strip_edges() != "":
		content.add_child(UiKit.wrap_label(text, 16, UiTheme.CREAM))
	for option in options:
		if typeof(option) != TYPE_DICTIONARY:
			continue
		var opt: Dictionary = option
		var btn := UiKit.button(UiTextsSafe.s(opt.get("text", "—")), "PromptButton", 0.0, 44.0)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var hint := UiTextsSafe.s(opt.get("hint", ""))
		if hint != "":
			btn.tooltip_text = hint
		var value: Variant = opt.get("value", opt.get("text", ""))
		btn.pressed.connect(func() -> void: _finish(value))
		content.add_child(btn)
	open_custom(title_text, content, [
		{"text": cancel_text, "variation": "", "value": null, "role": "cancel"},
	], on_choose, 620.0)


## buttons: Array of {text, variation, value, role ("cancel" optional), default (bool)}.
## on_button is called with the pressed button's value after the dialog closes.
func open_custom(title_text: String, content: Control, buttons: Array, on_button: Callable = Callable(), min_width: float = 560.0) -> void:
	_clear_body()
	_on_button = on_button
	_buttons = buttons
	_cancel_value = null
	_has_cancel = false
	var width := clampf(min_width, 360.0, 860.0)
	_panel.custom_minimum_size = Vector2(width, 0)
	_body.custom_minimum_size.x = width - 48.0

	var title_lbl := UiKit.title(title_text, 26, UiTheme.GOLD_LIGHT)
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.add_child(title_lbl)
	_body.add_child(UiKit.divider(Color(0.85, 0.66, 0.29, 0.35), 1))
	if content != null:
		content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		# Long content (e.g. the rules) scrolls inside a bounded viewport so the
		# dialog never grows past the screen and its buttons stay reachable.
		_scroll_holder = Control.new()
		_scroll_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_scroll_holder.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		_scroll_holder.custom_minimum_size = Vector2(0, 40)
		_scroll_holder.clip_contents = true
		_scroll_holder.mouse_filter = Control.MOUSE_FILTER_PASS
		_scroll = ScrollContainer.new()
		_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
		_scroll_holder.add_child(_scroll)
		_scroll.add_child(content)
		_body.add_child(_scroll_holder)
		_scroll_content = content
		content.resized.connect(_fit_scroll)

	var btn_row := UiKit.hbox(10)
	btn_row.alignment = BoxContainer.ALIGNMENT_END
	for entry in buttons:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var spec: Dictionary = entry
		var btn := UiKit.button(UiTextsSafe.s(spec.get("text", "ОК")), UiTextsSafe.s(spec.get("variation", "")), 0.0, 42.0)
		var value: Variant = spec.get("value", null)
		if UiTextsSafe.s(spec.get("role", "")) == "cancel":
			_has_cancel = true
			_cancel_value = value
		btn.pressed.connect(func() -> void: _finish(value))
		btn_row.add_child(btn)
		if UiTextsSafe.b(spec.get("default", false)):
			btn.call_deferred("grab_focus")
	_body.add_child(btn_row)

	_open = true
	visible = true
	move_to_front()
	if _scroll != null:
		_scroll.scroll_vertical = 0
		call_deferred("_fit_scroll")
	_panel.modulate.a = 0.0
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = _panel.create_tween()
	_tween.tween_property(_panel, "modulate:a", 1.0, 0.14)


func close() -> void:
	if not _open:
		return
	_open = false
	visible = false
	_on_button = Callable()
	_buttons = []
	_clear_body()
	closed.emit()


func _finish(value: Variant) -> void:
	var callback := _on_button
	close()
	if callback.is_valid():
		callback.call(value)


func _clear_body() -> void:
	_scroll_holder = null
	_scroll = null
	_scroll_content = null
	if _body == null:
		return
	for child in _body.get_children():
		_body.remove_child(child)
		child.queue_free()


## Sizes the scroll viewport to its content, capped so the whole dialog fits
## vertically inside the 720 px reference viewport (buttons always visible).
func _fit_scroll() -> void:
	if not _open or _scroll_holder == null or not is_instance_valid(_scroll_holder):
		return
	if _scroll_content == null or not is_instance_valid(_scroll_content):
		return
	var content_h := maxf(_scroll_content.size.y, _scroll_content.get_combined_minimum_size().y)
	var max_h := maxf(160.0, get_viewport_rect().size.y - 220.0)
	var target_h := clampf(content_h, 40.0, max_h)
	if absf(_scroll_holder.custom_minimum_size.y - target_h) > 0.5:
		_scroll_holder.custom_minimum_size.y = target_h


func _make_text_body(text: String) -> Control:
	var lbl := UiKit.wrap_label(text, 16, UiTheme.CREAM)
	lbl.custom_minimum_size.x = 460.0
	return lbl


## Local alias so this script does not need another preload cycle at parse time.
const UiTextsSafe = preload("res://scripts/ui/ui_texts.gd")
