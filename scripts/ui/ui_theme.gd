extends RefCounted
## Visual language of Samurai Sword Online: dark Japanese palette, generated Theme.
## No class_name: use const UiTheme = preload("res://scripts/ui/ui_theme.gd").
## Every helper tolerates missing optional assets so the UI never crashes.

# --- Palette -----------------------------------------------------------------
const BG_DARK := Color("0b0908")
const BG_WARM := Color("15100f")
const BG_SOFT := Color("1f1815")
const PANEL_BG := Color("1b1411")
const PANEL_BG_LIGHT := Color("2a1f1a")
const PANEL_BORDER := Color("4d3c2a")
const RED := Color("c0392b")
const RED_DARK := Color("8e1b12")
const RED_BRIGHT := Color("e0543c")
const GOLD := Color("d8a84a")
const GOLD_LIGHT := Color("f0c86a")
const GOLD_DIM := Color("9c7226")
const CREAM := Color("f3e6c8")
const CREAM_DIM := Color("c4b498")
const MUTED := Color("8f7f6c")
const GREEN := Color("74b25e")
const GREEN_DARK := Color("2f4a26")
const BLUE := Color("5a8fd0")
const BLUE_DARK := Color("1f3350")
const ORANGE := Color("e59a3c")
const TEAM_SHOGUN := Color("e0b45a")
const TEAM_NINJA := Color("8fa7c4")
const TEAM_RONIN := Color("b48ad6")

const TYPE_COLORS := {
	"weapon": Color("c0392b"),
	"action": Color("d8a84a"),
	"property": Color("4f86c6"),
}

static var _bold_font: Font = null
static var _bold_font_strong: Font = null
static var _title_font: Font = null
static var _cached_theme: Theme = null


# --- Fonts (built-in Godot font with synthetic weights; no external files) ---

static func _variation(embolden: float, spacing: int = 0) -> Font:
	var fv := FontVariation.new()
	fv.base_font = ThemeDB.fallback_font
	fv.variation_embolden = embolden
	fv.spacing_glyph = spacing
	return fv


static func bold_font() -> Font:
	if _bold_font == null:
		_bold_font = _variation(0.55)
	return _bold_font


static func strong_font() -> Font:
	if _bold_font_strong == null:
		_bold_font_strong = _variation(1.0)
	return _bold_font_strong


static func title_font() -> Font:
	if _title_font == null:
		_title_font = _variation(1.15, 3)
	return _title_font


# --- Style boxes -------------------------------------------------------------

static func flat(
		bg: Color,
		border: Color = Color.TRANSPARENT,
		border_width: int = 0,
		radius: int = 8,
		pad_h: int = 0,
		pad_v: int = 0,
		shadow_size: int = 0
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_width)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad_h
	sb.content_margin_right = pad_h
	sb.content_margin_top = pad_v
	sb.content_margin_bottom = pad_v
	if shadow_size > 0:
		sb.shadow_color = Color(0, 0, 0, 0.45)
		sb.shadow_size = shadow_size
		sb.shadow_offset = Vector2(0, 3)
	return sb


static func flat_left_accent(bg: Color, accent: Color, accent_width: int = 5) -> StyleBoxFlat:
	var sb := flat(bg, Color(accent.r, accent.g, accent.b, 0.75), 0, 8)
	sb.border_width_left = accent_width
	sb.border_color = accent
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	return sb


static func panel_box(radius: int = 12, pad: int = 16, border: Color = PANEL_BORDER, bg: Color = PANEL_BG) -> StyleBoxFlat:
	var sb := flat(Color(bg.r, bg.g, bg.b, 0.94), border, 1, radius, pad, pad, 8)
	sb.shadow_color = Color(0, 0, 0, 0.5)
	return sb


# --- Theme -------------------------------------------------------------------

static func get_theme() -> Theme:
	if _cached_theme == null:
		_cached_theme = build_theme()
	return _cached_theme


static func build_theme() -> Theme:
	var theme := Theme.new()
	theme.default_font = ThemeDB.fallback_font
	theme.default_font_size = 16

	# Default button: dark lacquer plate with a thin gold border.
	theme.set_stylebox("normal", "Button", flat(PANEL_BG_LIGHT, PANEL_BORDER, 1, 8, 18, 9))
	theme.set_stylebox("hover", "Button", flat(Color("3b2a20"), GOLD, 1, 8, 18, 9))
	theme.set_stylebox("pressed", "Button", flat(Color("171110"), GOLD_DIM, 1, 8, 18, 9))
	theme.set_stylebox("disabled", "Button", flat(Color("161211"), Color("352b25"), 1, 8, 18, 9))
	theme.set_stylebox("focus", "Button", flat(Color.TRANSPARENT, GOLD_LIGHT, 2, 8))
	theme.set_color("font_color", "Button", CREAM)
	theme.set_color("font_hover_color", "Button", GOLD_LIGHT)
	theme.set_color("font_pressed_color", "Button", GOLD)
	theme.set_color("font_disabled_color", "Button", Color("7a6c5e"))
	theme.set_color("font_focus_color", "Button", GOLD_LIGHT)
	theme.set_font_size("font_size", "Button", 16)

	# Primary action: crimson with gold trim.
	theme.set_type_variation("PrimaryButton", "Button")
	theme.set_stylebox("normal", "PrimaryButton", flat(Color("a02c22"), GOLD, 2, 9, 24, 11))
	theme.set_stylebox("hover", "PrimaryButton", flat(RED, GOLD_LIGHT, 2, 9, 24, 11))
	theme.set_stylebox("pressed", "PrimaryButton", flat(RED_DARK, GOLD_DIM, 2, 9, 24, 11))
	theme.set_stylebox("disabled", "PrimaryButton", flat(Color("2a1c19"), Color("4a3a30"), 2, 9, 24, 11))
	theme.set_stylebox("focus", "PrimaryButton", flat(Color.TRANSPARENT, GOLD_LIGHT, 2, 9))
	theme.set_color("font_color", "PrimaryButton", Color("fff3dc"))
	theme.set_color("font_hover_color", "PrimaryButton", Color.WHITE)
	theme.set_color("font_pressed_color", "PrimaryButton", Color("f0d9b5"))
	theme.set_color("font_disabled_color", "PrimaryButton", Color("7a6c5e"))
	theme.set_font("font", "PrimaryButton", bold_font())
	theme.set_font_size("font_size", "PrimaryButton", 18)

	# Danger / destructive action.
	theme.set_type_variation("DangerButton", "Button")
	theme.set_stylebox("normal", "DangerButton", flat(Color("321614"), Color("a5473b"), 1, 8, 18, 9))
	theme.set_stylebox("hover", "DangerButton", flat(Color("53201b"), RED_BRIGHT, 1, 8, 18, 9))
	theme.set_stylebox("pressed", "DangerButton", flat(Color("26110f"), RED, 1, 8, 18, 9))
	theme.set_stylebox("disabled", "DangerButton", flat(Color("1a1413"), Color("3a2a26"), 1, 8, 18, 9))
	theme.set_color("font_color", "DangerButton", Color("f3d3c6"))
	theme.set_color("font_hover_color", "DangerButton", Color.WHITE)
	theme.set_color("font_disabled_color", "DangerButton", Color("7a6c5e"))

	# Ghost / quiet action.
	theme.set_type_variation("GhostButton", "Button")
	theme.set_stylebox("normal", "GhostButton", flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 8, 14, 8))
	theme.set_stylebox("hover", "GhostButton", flat(Color(0.85, 0.66, 0.29, 0.14), GOLD_DIM, 1, 8, 14, 8))
	theme.set_stylebox("pressed", "GhostButton", flat(Color(0.85, 0.66, 0.29, 0.08), GOLD, 1, 8, 14, 8))
	theme.set_stylebox("disabled", "GhostButton", flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 8, 14, 8))
	theme.set_color("font_color", "GhostButton", CREAM_DIM)
	theme.set_color("font_hover_color", "GhostButton", GOLD_LIGHT)
	theme.set_color("font_pressed_color", "GhostButton", GOLD)
	theme.set_color("font_disabled_color", "GhostButton", Color("6c6052"))
	theme.set_font_size("font_size", "GhostButton", 15)

	# Main menu navigation button.
	theme.set_type_variation("NavButton", "Button")
	theme.set_stylebox("normal", "NavButton", flat(Color(0.09, 0.07, 0.06, 0.86), Color(0.85, 0.66, 0.29, 0.55), 1, 10, 26, 12))
	theme.set_stylebox("hover", "NavButton", flat(Color(0.33, 0.13, 0.11, 0.94), GOLD_LIGHT, 2, 10, 26, 12))
	theme.set_stylebox("pressed", "NavButton", flat(Color(0.24, 0.08, 0.07, 0.96), GOLD, 2, 10, 26, 12))
	theme.set_stylebox("focus", "NavButton", flat(Color.TRANSPARENT, GOLD_LIGHT, 2, 10))
	theme.set_font("font", "NavButton", bold_font())
	theme.set_font_size("font_size", "NavButton", 22)
	theme.set_color("font_color", "NavButton", CREAM)
	theme.set_color("font_hover_color", "NavButton", Color.WHITE)
	theme.set_color("font_pressed_color", "NavButton", GOLD_LIGHT)

	# Compact buttons (chips, prompt options, dialog buttons).
	theme.set_type_variation("SmallButton", "Button")
	theme.set_stylebox("normal", "SmallButton", flat(PANEL_BG_LIGHT, PANEL_BORDER, 1, 7, 12, 6))
	theme.set_stylebox("hover", "SmallButton", flat(Color("3b2a20"), GOLD, 1, 7, 12, 6))
	theme.set_stylebox("pressed", "SmallButton", flat(Color("171110"), GOLD_DIM, 1, 7, 12, 6))
	theme.set_stylebox("disabled", "SmallButton", flat(Color("161211"), Color("352b25"), 1, 7, 12, 6))
	theme.set_stylebox("focus", "SmallButton", flat(Color.TRANSPARENT, GOLD_LIGHT, 2, 7))
	theme.set_font_size("font_size", "SmallButton", 13)

	# Option buttons inside the pending prompt: wider, left aligned.
	theme.set_type_variation("PromptButton", "Button")
	theme.set_stylebox("normal", "PromptButton", flat(Color("2c211b"), GOLD_DIM, 1, 8, 16, 9))
	theme.set_stylebox("hover", "PromptButton", flat(Color("4a2b20"), GOLD_LIGHT, 2, 8, 16, 9))
	theme.set_stylebox("pressed", "PromptButton", flat(Color("221713"), GOLD, 2, 8, 16, 9))
	theme.set_stylebox("disabled", "PromptButton", flat(Color("1a1412"), Color("3a2f28"), 1, 8, 16, 9))
	theme.set_stylebox("focus", "PromptButton", flat(Color.TRANSPARENT, GOLD_LIGHT, 2, 8))
	theme.set_font("font", "PromptButton", bold_font())
	theme.set_font_size("font_size", "PromptButton", 15)
	theme.set_color("font_color", "PromptButton", CREAM)
	theme.set_color("font_hover_color", "PromptButton", Color.WHITE)
	theme.set_color("font_disabled_color", "PromptButton", MUTED)

	# Panels.
	theme.set_stylebox("panel", "PanelContainer", panel_box(12, 16))
	theme.set_stylebox("panel", "Panel", panel_box(12, 0))

	# LineEdit.
	theme.set_stylebox("normal", "LineEdit", flat(Color("130f0e"), PANEL_BORDER, 1, 7, 12, 9))
	theme.set_stylebox("focus", "LineEdit", flat(Color("1a1412"), GOLD, 2, 7, 12, 9))
	theme.set_stylebox("read_only", "LineEdit", flat(Color("100d0c"), Color("332a24"), 1, 7, 12, 9))
	theme.set_color("font_color", "LineEdit", CREAM)
	theme.set_color("font_placeholder_color", "LineEdit", Color("7d6f60"))
	theme.set_color("caret_color", "LineEdit", GOLD_LIGHT)
	theme.set_color("selection_color", "LineEdit", Color(0.75, 0.22, 0.17, 0.55))
	theme.set_font_size("font_size", "LineEdit", 17)
	theme.set_constant("minimum_character_width", "LineEdit", 4)

	# CheckButton / CheckBox colors (icons fall back to the engine defaults).
	for type_name in ["CheckButton", "CheckBox"]:
		theme.set_color("font_color", type_name, CREAM)
		theme.set_color("font_hover_color", type_name, GOLD_LIGHT)
		theme.set_color("font_pressed_color", type_name, GOLD_LIGHT)
		theme.set_color("font_hover_pressed_color", type_name, GOLD_LIGHT)
		theme.set_color("font_focus_color", type_name, GOLD_LIGHT)
		theme.set_font_size("font_size", type_name, 16)
		theme.set_stylebox("focus", type_name, flat(Color.TRANSPARENT, GOLD_LIGHT, 2, 6))

	# HSlider.
	theme.set_stylebox("slider", "HSlider", flat(Color("130f0e"), PANEL_BORDER, 1, 4, 0, 4))
	theme.set_stylebox("grabber_area", "HSlider", flat(GOLD_DIM, Color.TRANSPARENT, 0, 4, 0, 4))
	theme.set_stylebox("grabber_area_highlight", "HSlider", flat(GOLD, Color.TRANSPARENT, 0, 4, 0, 4))

	# Scrollbars.
	theme.set_stylebox("panel", "ScrollContainer", flat(Color(0, 0, 0, 0), Color.TRANSPARENT, 0, 0, 0, 0))
	theme.set_stylebox("scroll", "VScrollBar", flat(Color(0.08, 0.06, 0.06, 0.6), Color.TRANSPARENT, 0, 4, 4, 4))
	theme.set_stylebox("grabber", "VScrollBar", flat(Color(0.85, 0.66, 0.29, 0.45), Color.TRANSPARENT, 0, 4, 4, 4))
	theme.set_stylebox("grabber_highlight", "VScrollBar", flat(Color(0.85, 0.66, 0.29, 0.75), Color.TRANSPARENT, 0, 4, 4, 4))
	theme.set_stylebox("grabber_pressed", "VScrollBar", flat(GOLD, Color.TRANSPARENT, 0, 4, 4, 4))
	theme.set_stylebox("scroll", "HScrollBar", flat(Color(0.08, 0.06, 0.06, 0.6), Color.TRANSPARENT, 0, 4, 4, 4))
	theme.set_stylebox("grabber", "HScrollBar", flat(Color(0.85, 0.66, 0.29, 0.45), Color.TRANSPARENT, 0, 4, 4, 4))
	theme.set_stylebox("grabber_highlight", "HScrollBar", flat(Color(0.85, 0.66, 0.29, 0.75), Color.TRANSPARENT, 0, 4, 4, 4))
	theme.set_stylebox("grabber_pressed", "HScrollBar", flat(GOLD, Color.TRANSPARENT, 0, 4, 4, 4))

	# Tooltips.
	theme.set_stylebox("panel", "TooltipPanel", flat(Color("120e0d"), GOLD_DIM, 1, 6, 10, 8))
	theme.set_color("font_color", "TooltipLabel", CREAM)
	theme.set_font_size("font_size", "TooltipLabel", 14)

	# RichTextLabel defaults.
	theme.set_color("default_color", "RichTextLabel", CREAM)
	theme.set_font_size("normal_font_size", "RichTextLabel", 16)

	# ProgressBar (used by nothing critical, themed for completeness).
	theme.set_stylebox("background", "ProgressBar", flat(Color("130f0e"), PANEL_BORDER, 1, 5))
	theme.set_stylebox("fill", "ProgressBar", flat(GOLD, Color.TRANSPARENT, 0, 5))
	theme.set_color("font_color", "ProgressBar", CREAM)
	return theme


# --- Asset helpers -----------------------------------------------------------

static func texture(res_path: String) -> Texture2D:
	if not ResourceLoader.exists(res_path):
		return null
	var res: Resource = load(res_path)
	if res is Texture2D:
		return res
	return null


static func make_icon(res_path: String, px: int) -> TextureRect:
	var rect := TextureRect.new()
	rect.texture = texture(res_path)
	rect.custom_minimum_size = Vector2(px, px)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rect


## Original card / character art (generated SVG, see tools/generate_ui_art.py).
static func card_art_path(def_id: String) -> String:
	if def_id == "":
		return ""
	return "res://assets/ui/cards/%s.svg" % def_id


static func character_art_path(char_id: String) -> String:
	if char_id == "":
		return ""
	return "res://assets/ui/characters/%s.svg" % char_id


static func card_art(def_id: String) -> Texture2D:
	return texture(card_art_path(def_id))


static func character_art(char_id: String) -> Texture2D:
	return texture(character_art_path(char_id))


static func type_color(card_type: String) -> Color:
	return TYPE_COLORS.get(card_type, GOLD)


static func team_color(team: String) -> Color:
	match team:
		"shogun_samurai":
			return TEAM_SHOGUN
		"ninja":
			return TEAM_NINJA
		"ronin":
			return TEAM_RONIN
	return CREAM_DIM


static func role_color(role: String) -> Color:
	match role:
		"shogun":
			return RED_BRIGHT
		"samurai":
			return TEAM_SHOGUN
		"ninja":
			return TEAM_NINJA
		"ronin":
			return TEAM_RONIN
	return CREAM_DIM


static func crest_path(role: String) -> String:
	match role:
		"shogun":
			return "res://assets/ui/crest_shogun.svg"
		"samurai":
			return "res://assets/ui/crest_samurai.svg"
		"ninja":
			return "res://assets/ui/crest_ninja.svg"
		"ronin":
			return "res://assets/ui/crest_ronin.svg"
	return "res://assets/ui/crest_samurai.svg"
