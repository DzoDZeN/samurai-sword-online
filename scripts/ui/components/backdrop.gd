extends Control
## Procedural dark Japanese backdrop: warm ink gradient, faint seigaiha wave arcs
## and a slowly breathing red sun glow. Decorative only (mouse-transparent).
## No class_name: use preload("res://scripts/ui/components/backdrop.gd").

const UiTheme = preload("res://scripts/ui/ui_theme.gd")

var glow_center := Vector2(0.82, 0.34)
var glow_radius := 240.0
var show_waves := true
var glow_strength := 1.0

var _glow_t := 0.0
var _tween: Tween = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	resized.connect(queue_redraw)
	_tween = create_tween().set_loops()
	_tween.tween_method(_set_glow, 0.0, 1.0, 3.2).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_tween.tween_method(_set_glow, 1.0, 0.0, 3.2).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


func _set_glow(value: float) -> void:
	_glow_t = value
	queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	if w <= 1.0 or h <= 1.0:
		return
	# Warm ink gradient in bands.
	var bands := 28
	var top_color := Color("0f0b0a")
	var bottom_color := Color("1e1512")
	for band in bands:
		var t := float(band) / float(bands - 1)
		var color := top_color.lerp(bottom_color, t * t * 0.85)
		draw_rect(Rect2(0.0, floorf(h * float(band) / float(bands)), w, ceilf(h / float(bands)) + 1.0), color)

	# Breathing sun glow.
	var pulse := 0.75 + 0.25 * _glow_t
	var center := Vector2(w * glow_center.x, h * glow_center.y)
	for i in 5:
		var radius := glow_radius * (1.0 - float(i) * 0.16)
		var alpha := (0.035 + 0.012 * float(i)) * pulse * glow_strength
		draw_circle(center, radius, Color(UiTheme.RED.r, UiTheme.RED.g, UiTheme.RED.b, alpha))

	# Faint seigaiha wave arcs across the whole backdrop.
	if show_waves:
		var step_x := 96.0
		var step_y := 34.0
		var wave_color := Color(UiTheme.GOLD.r, UiTheme.GOLD.g, UiTheme.GOLD.b, 0.05)
		var wave_color_soft := Color(UiTheme.GOLD.r, UiTheme.GOLD.g, UiTheme.GOLD.b, 0.032)
		var row_index := 0
		var y := h + 18.0
		while y > -40.0:
			var offset := 0.0 if row_index % 2 == 0 else step_x * 0.5
			var x := -step_x + offset
			while x < w + step_x:
				for ring in 3:
					var radius := 46.0 - float(ring) * 12.0
					draw_arc(Vector2(x, y), radius, PI, TAU, 20, wave_color if ring == 0 else wave_color_soft, 1.3, true)
				x += step_x
			y -= step_y
			row_index += 1

	# Soft vignette at the very top and bottom.
	for i in 4:
		var alpha := 0.16 - float(i) * 0.035
		draw_rect(Rect2(0, i * 9.0, w, 9.0), Color(0, 0, 0, alpha))
		draw_rect(Rect2(0, h - (i + 1) * 9.0, w, 9.0), Color(0, 0, 0, alpha * 0.8))
