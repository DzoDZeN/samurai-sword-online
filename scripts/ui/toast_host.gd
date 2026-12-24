extends Control
## Non-blocking toast notifications (top-center stack). Purely decorative:
## toasts never capture mouse input and never affect game state.
## No class_name: preloaded by scripts/ui/ui_manager.gd.

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")

const MAX_VISIBLE := 4
const KIND_COLORS := {
	"info": Color("d8a84a"),
	"success": Color("74b25e"),
	"warn": Color("e59a3c"),
	"error": Color("e0543c"),
}

var _stack: VBoxContainer = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stack = UiKit.vbox(8)
	_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stack.alignment = BoxContainer.ALIGNMENT_BEGIN
	_stack.anchor_left = 0.0
	_stack.anchor_right = 1.0
	_stack.anchor_top = 0.0
	_stack.offset_left = 200.0
	_stack.offset_right = -200.0
	_stack.offset_top = 14.0
	_stack.offset_bottom = 400.0
	add_child(_stack)


## Vertical offset of the toast stack (e.g. below the game table top bar).
func set_top_offset(offset: float) -> void:
	if _stack != null:
		_stack.offset_top = offset


func show_toast(text: String, kind: String = "info", duration: float = 4.0) -> void:
	if _stack == null or text.strip_edges() == "":
		return
	while _stack.get_child_count() >= MAX_VISIBLE:
		var oldest := _stack.get_child(0)
		_stack.remove_child(oldest)
		oldest.queue_free()
	var accent: Color = KIND_COLORS.get(kind, KIND_COLORS["info"])
	var toast := PanelContainer.new()
	toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toast.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var wrapped_width := clampf(float(text.length()) * 8.6 + 40.0, 200.0, 640.0)
	var sb := UiTheme.flat_left_accent(Color(0.075, 0.055, 0.05, 0.96), accent, 5)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 9
	sb.content_margin_bottom = 9
	sb.shadow_color = Color(0, 0, 0, 0.5)
	sb.shadow_size = 6
	sb.shadow_offset = Vector2(0, 2)
	toast.add_theme_stylebox_override("panel", sb)
	var lbl := UiKit.label(text, 15, UiTheme.CREAM, false)
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.custom_minimum_size.x = wrapped_width
	toast.add_child(lbl)
	toast.modulate.a = 0.0
	_stack.add_child(toast)
	var tween := toast.create_tween()
	tween.tween_property(toast, "modulate:a", 1.0, 0.16)
	tween.tween_interval(maxf(duration, 0.5))
	tween.tween_property(toast, "modulate:a", 0.0, 0.28)
	tween.tween_callback(toast.queue_free)


func clear_toasts() -> void:
	if _stack == null:
		return
	for child in _stack.get_children():
		_stack.remove_child(child)
		child.queue_free()
