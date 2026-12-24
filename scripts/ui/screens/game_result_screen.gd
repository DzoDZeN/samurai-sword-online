extends Control
## Game result screen: winner banner, team scores, player scoring breakdown,
## local player's role summary and rematch / leave actions.
## Reads Client.result / Client.lobby / Client.player_id (read-only).

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const UiTexts = preload("res://scripts/ui/ui_texts.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")
const Backdrop = preload("res://scripts/ui/components/backdrop.gd")
const EventFormatter = preload("res://scripts/ui/event_formatter.gd")

const DEADLY_STRIKE_PENALTY := 3
const TEAM_ORDER := ["shogun_samurai", "ninja", "ronin"]

var ui = null
var client = null

var _result: Dictionary = {}
var _lobby: Dictionary = {}
var _player_id: int = 0
var _built := false
var _rematch_requested := false
var _body_box: VBoxContainer = null
var _rematch_btn: Button = null
var _rematch_hint: Label = null


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()


func setup(ui_ref: Variant, client_ref: Variant, args: Dictionary = {}) -> void:
	ui = ui_ref
	client = client_ref
	_result = {}
	var raw: Variant = args.get("result", null)
	if typeof(raw) == TYPE_DICTIONARY and not (raw as Dictionary).is_empty():
		_result = (raw as Dictionary).duplicate(true)
	elif client != null and typeof(client.result) == TYPE_DICTIONARY:
		_result = (client.result as Dictionary).duplicate(true)
	_lobby = {}
	if client != null and typeof(client.lobby) == TYPE_DICTIONARY:
		_lobby = (client.lobby as Dictionary).duplicate(true)
	_player_id = 0
	if client != null:
		_player_id = UiTexts.i(client.player_id, 0)
	_rematch_requested = false
	_rebuild()


func update_lobby(lobby: Dictionary) -> void:
	_lobby = lobby.duplicate(true)
	if _built:
		_refresh_rematch()


# =============================================================================
# Build
# =============================================================================

func _build() -> void:
	if _built:
		return
	_built = true

	var backdrop := Backdrop.new()
	backdrop.glow_center = Vector2(0.5, 0.22)
	backdrop.glow_radius = 340.0
	backdrop.glow_strength = 0.95
	add_child(backdrop)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 30)
	margin.add_theme_constant_override("margin_right", 30)
	margin.add_theme_constant_override("margin_top", 16)
	margin.add_theme_constant_override("margin_bottom", 14)
	add_child(margin)

	_body_box = UiKit.vbox(10)
	margin.add_child(_body_box)


func _rebuild() -> void:
	if not _built:
		return
	UiKit.clear_children(_body_box)
	_rematch_btn = null
	_rematch_hint = null

	var winner_team := UiTexts.s(_result.get("winner_team", ""))
	var winner_color := UiTheme.team_color(winner_team)
	var reason := UiTexts.s(_result.get("reason", ""))
	var reason_text := UiTexts.reason_name(reason) if reason != "" else "Партия завершена"
	var players: Array = _sort_by_seat(UiTexts.a(_result.get("players", [])))
	var teams: Array = UiTexts.a(_result.get("teams", []))
	var names := _names_from_players(players)
	var winner_names: Array = []
	for raw_player in players:
		if typeof(raw_player) != TYPE_DICTIONARY:
			continue
		var pl: Dictionary = raw_player
		if UiTexts.b(pl.get("is_winner", false)):
			winner_names.append(UiTexts.s(pl.get("name", "Игрок"), "Игрок"))

	# --- Header ---
	var header := UiKit.hbox(14)
	header.add_child(UiTheme.make_icon(_team_crest(winner_team), 54))
	var head_text := UiKit.vbox(0)
	head_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head_text.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head_text.add_child(UiKit.title("Партия завершена", 32, UiTheme.GOLD_LIGHT))
	var sub_parts: Array[String] = [reason_text]
	if winner_team != "":
		sub_parts.append("Победа команды «%s»" % UiTexts.team_name(winner_team))
	if not winner_names.is_empty():
		sub_parts.append("· " + ", ".join(winner_names))
	var sub := UiKit.wrap_label("  ".join(sub_parts), 16, winner_color, true)
	head_text.add_child(sub)
	header.add_child(head_text)
	var emblem := UiTheme.make_icon("res://assets/ui/emblem.svg", 44)
	emblem.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(emblem)
	_body_box.add_child(header)
	_body_box.add_child(UiKit.ornament_divider(520))

	# --- Body: left (teams + players) / right (summary + actions) ---
	var body := UiKit.hbox(14)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body_box.add_child(body)

	var left := UiKit.vbox(10)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(left)

	# Winner banner.
	var banner := PanelContainer.new()
	banner.add_theme_stylebox_override("panel", UiTheme.flat(
		Color(winner_color.r * 0.24, winner_color.g * 0.22, winner_color.b * 0.2, 0.92),
		win_color_border(winner_color), 2, 12, 18, 12, 8
	))
	left.add_child(banner)
	var banner_row := UiKit.hbox(12)
	banner.add_child(banner_row)
	var crown := UiTheme.make_icon("res://assets/ui/icon_crown.svg", 34)
	crown.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	banner_row.add_child(crown)
	var banner_text := UiKit.vbox(2)
	banner_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var banner_title := UiKit.title(_winner_title(winner_team), 24, UiTheme.GOLD_LIGHT)
	banner_title.clip_text = true
	banner_text.add_child(banner_title)
	var banner_sub_text := _winner_subtitle(winner_team, reason, winner_names, players)
	banner_text.add_child(UiKit.wrap_label(banner_sub_text, 14, UiTheme.CREAM_DIM))
	banner_row.add_child(banner_text)

	# Team score cards.
	var teams_row := UiKit.hbox(10)
	left.add_child(teams_row)
	var teams_by_id := _teams_by_id(teams)
	for team_id in TEAM_ORDER:
		var td: Dictionary = UiTexts.d(teams_by_id.get(team_id, {}))
		teams_row.add_child(_build_team_card(team_id, td, team_id == winner_team))

	# Player scoring table.
	left.add_child(_build_players_panel(players, names))

	# --- Right column ---
	var right := UiKit.vbox(8)
	right.custom_minimum_size.x = 318
	body.add_child(right)

	right.add_child(_build_you_panel(players, names))
	right.add_child(_build_deadly_panel(players, names))

	var fill := UiKit.spacer(false, true)
	right.add_child(fill)

	var actions_panel := UiKit.panel(10, 8, Color("191311"), UiTheme.PANEL_BORDER, 1, true)
	right.add_child(actions_panel)
	var actions := UiKit.vbox(6)
	actions_panel.add_child(actions)

	_rematch_btn = UiKit.button("Реванш", "PrimaryButton", 0.0, 40.0)
	_rematch_btn.pressed.connect(_on_rematch_pressed)
	actions.add_child(_rematch_btn)

	_rematch_hint = UiKit.wrap_label("", 11, UiTheme.MUTED)
	actions.add_child(_rematch_hint)

	actions.add_child(UiKit.divider(Color(0.85, 0.66, 0.29, 0.22), 1))

	var leave_btn := UiKit.button("Покинуть лобби", "DangerButton", 0.0, 34.0)
	leave_btn.pressed.connect(_on_leave_pressed)
	actions.add_child(leave_btn)

	_refresh_rematch()


func win_color_border(c: Color) -> Color:
	return Color(c.r, c.g, c.b, 0.75)


func _winner_title(winner_team: String) -> String:
	if winner_team == "":
		return "Партия завершена"
	return "Побеждает команда «%s»" % UiTexts.team_name(winner_team)


func _winner_subtitle(winner_team: String, reason: String, winner_names: Array, players: Array) -> String:
	var parts: Array[String] = []
	if reason == "victory_of_swordmaster":
		var sid: Variant = _result.get("swordmaster_player_id", null)
		var sid_int := UiTexts.i(sid, -1)
		var sm_name := ""
		for raw_player in players:
			if typeof(raw_player) == TYPE_DICTIONARY and UiTexts.i((raw_player as Dictionary).get("player_id", -1), -1) == sid_int:
				sm_name = UiTexts.s((raw_player as Dictionary).get("name", ""))
				break
		if sm_name != "":
			parts.append("%s остался единственным выжившим и стал Мастером Меча." % sm_name)
		else:
			parts.append("Победа Мастера Меча: в живых остался один игрок.")
	elif reason == "victory_of_honor":
		parts.append("Партия завершена по очкам чести — победила команда с наибольшим итогом.")
	if not winner_names.is_empty():
		parts.append("Победители: %s." % ", ".join(winner_names))
	if winner_team == "":
		parts = ["Итоги партии подсчитаны."]
	return " ".join(parts)


func _teams_by_id(teams: Array) -> Dictionary:
	var out: Dictionary = {}
	for raw_team in teams:
		if typeof(raw_team) == TYPE_DICTIONARY:
			var t: Dictionary = raw_team
			out[UiTexts.s(t.get("team", ""))] = t
	return out


func _build_team_card(team_id: String, td: Dictionary, is_winner: bool) -> PanelContainer:
	var color := UiTheme.team_color(team_id)
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var bg := Color(color.r * 0.2, color.g * 0.2, color.b * 0.2, 0.9) if is_winner else Color(0.09, 0.07, 0.065, 0.9)
	var border := Color(color.r, color.g, color.b, 0.85) if is_winner else UiTheme.PANEL_BORDER
	card.add_theme_stylebox_override("panel", UiTheme.flat(bg, border, 2 if is_winner else 1, 10, 12, 9, 5))
	var box := UiKit.vbox(3)
	card.add_child(box)

	var head := UiKit.hbox(6)
	head.add_child(UiTheme.make_icon(_team_crest(team_id), 16))
	var name_lbl := UiKit.wrap_label(UiTexts.team_name(team_id), 13, color if not is_winner else UiTheme.GOLD_LIGHT, true)
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_lbl.tooltip_text = name_lbl.text
	head.add_child(name_lbl)
	if is_winner:
		var win_chip := UiKit.chip("Победа", UiTheme.GOLD_LIGHT, 10, true)
		win_chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(win_chip)
	box.add_child(head)

	var score_row := UiKit.hbox(6)
	var score_val := UiTexts.i(td.get("score", 0))
	var score_lbl := UiKit.label(str(score_val), 28, UiTheme.GOLD_LIGHT if is_winner else UiTheme.CREAM, true)
	score_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	score_row.add_child(score_lbl)
	var score_caption := UiKit.label("очк. чести", 11, UiTheme.MUTED)
	score_caption.size_flags_vertical = Control.SIZE_SHRINK_END
	score_row.add_child(score_caption)
	score_row.add_child(UiKit.spacer(true))
	var members: Array = UiTexts.a(td.get("members", []))
	var count_lbl := UiKit.label("%d %s" % [members.size(), EventFormatter.plural(members.size(), "игрок", "игрока", "игроков")], 11, UiTheme.MUTED)
	count_lbl.size_flags_vertical = Control.SIZE_SHRINK_END
	score_row.add_child(count_lbl)
	box.add_child(score_row)

	var formula_parts: Array[String] = ["Сумма за игроков: %d" % UiTexts.i(td.get("base_score", 0))]
	var penalty := UiTexts.i(td.get("penalty", 0))
	if penalty > 0:
		formula_parts.append("штраф за смертельный удар: −%d" % penalty)
	var formula := UiKit.wrap_label(" · ".join(formula_parts), 11, UiTheme.ORANGE if penalty > 0 else UiTheme.CREAM_DIM)
	formula.tooltip_text = formula.text
	box.add_child(formula)
	return card


func _build_players_panel(players: Array, names: Dictionary) -> PanelContainer:
	var panel := UiKit.panel(12, 10, Color("171210"), UiTheme.PANEL_BORDER, 1, true)
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var box := UiKit.vbox(0)
	panel.add_child(box)

	var head := UiKit.hbox(8)
	head.add_child(UiKit.label("Начисление очков чести", 15, UiTheme.GOLD_LIGHT, true))
	head.add_child(UiKit.spacer(true))
	head.add_child(UiKit.label("Итог = честь × множитель + бонус Даймё", 11, UiTheme.MUTED))
	box.add_child(head)
	box.add_child(UiKit.divider(Color(0.85, 0.66, 0.29, 0.24), 1))

	var cols := UiKit.hbox(8)
	cols.add_child(_col_label("Игрок", 0))
	cols.add_child(_col_label("Роль", 136.0))
	cols.add_child(_col_label("Персонаж", 128.0))
	cols.add_child(_col_label("Честь × множитель", 144.0))
	cols.add_child(_col_label("Даймё", 54.0, HORIZONTAL_ALIGNMENT_RIGHT))
	cols.add_child(_col_label("Итог", 50.0, HORIZONTAL_ALIGNMENT_RIGHT))
	box.add_child(cols)
	box.add_child(UiKit.divider(Color(0.85, 0.66, 0.29, 0.16), 1))

	if players.is_empty():
		box.add_child(UiKit.wrap_label("Нет данных об игроках.", 13, UiTheme.MUTED))
		return panel

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	var rows := UiKit.vbox(2)
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(rows)
	for raw_player in players:
		if typeof(raw_player) != TYPE_DICTIONARY:
			continue
		rows.add_child(_build_player_row(raw_player as Dictionary, names))
	return panel


func _col_label(text: String, width: float, align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var lbl := UiKit.label(text, 11, UiTheme.MUTED, true, align)
	if width > 0.0:
		lbl.custom_minimum_size.x = width
	else:
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.clip_text = true
	return lbl


func _build_player_row(pl: Dictionary, names: Dictionary) -> PanelContainer:
	var pid := UiTexts.i(pl.get("player_id", -1), -1)
	var is_you := pid == _player_id
	var is_winner := UiTexts.b(pl.get("is_winner", false))
	var role := UiTexts.s(pl.get("role", ""))
	var team := UiTexts.s(pl.get("team", ""))
	var team_color := UiTheme.team_color(team)

	var row_panel := PanelContainer.new()
	var bg := Color(0.17, 0.13, 0.1, 0.9) if is_you else Color(0.1, 0.08, 0.07, 0.75)
	var border := Color(UiTheme.GOLD.r, UiTheme.GOLD.g, UiTheme.GOLD.b, 0.6) if is_you else Color(0, 0, 0, 0)
	var sb := UiTheme.flat_left_accent(bg, team_color if is_winner else Color(team_color.r, team_color.g, team_color.b, 0.45), 4)
	sb.border_color = border
	sb.content_margin_top = 5
	sb.content_margin_bottom = 5
	sb.content_margin_right = 10
	sb.content_margin_left = 12
	row_panel.add_theme_stylebox_override("panel", sb)

	var row := UiKit.hbox(8)
	row_panel.add_child(row)

	# Name + winner mark.
	var name_box := UiKit.hbox(5)
	name_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_box.clip_contents = true
	if is_winner:
		var crown := UiTheme.make_icon("res://assets/ui/icon_crown.svg", 15)
		crown.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		name_box.add_child(crown)
	var name_text := UiTexts.s(pl.get("name", names.get(pid, "Игрок")), "Игрок")
	if is_you:
		name_text += " (вы)"
	var name_lbl := UiKit.label(name_text, 14, UiTheme.GOLD_LIGHT if is_you else UiTheme.CREAM, true)
	name_lbl.clip_text = true
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_lbl.tooltip_text = "%s · %s" % [name_text, UiTexts.team_name(team)]
	name_box.add_child(name_lbl)
	row.add_child(name_box)

	# Role chip.
	var role_holder := CenterContainer.new()
	role_holder.custom_minimum_size.x = 136.0
	role_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var role_chip := UiKit.chip(UiTexts.role_name(role), UiTheme.role_color(role), 11)
	role_chip.tooltip_text = UiTexts.team_name(team)
	role_holder.add_child(role_chip)
	row.add_child(role_holder)

	# Character: small portrait + name.
	var char_id := UiTexts.s(pl.get("character", ""))
	var char_name := UiTexts.character_name(char_id, UiTexts.s(pl.get("character_name", char_id), char_id))
	var char_box := UiKit.hbox(4)
	char_box.custom_minimum_size.x = 128.0
	char_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var char_art := UiTheme.character_art(char_id)
	if char_art != null:
		var portrait := TextureRect.new()
		portrait.texture = char_art
		portrait.custom_minimum_size = Vector2(22, 22)
		portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
		char_box.add_child(portrait)
	var char_lbl := UiKit.label(char_name, 13, UiTheme.CREAM_DIM)
	char_lbl.clip_text = true
	char_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	char_lbl.tooltip_text = UiTexts.character_tooltip(char_id)
	char_box.add_child(char_lbl)
	row.add_child(char_box)

	# Honor formula.
	var honor := UiTexts.i(pl.get("honor", 0))
	var mult := UiTexts.i(pl.get("multiplier", 1), 1)
	var honor_score := UiTexts.i(pl.get("honor_score", honor * mult))
	var formula_lbl := UiKit.label("%d × %d = %d" % [honor, mult, honor_score], 13, UiTheme.CREAM)
	formula_lbl.custom_minimum_size.x = 144.0
	formula_lbl.tooltip_text = "Честь %d, множитель %d" % [honor, mult]
	var stars := UiTexts.i(pl.get("ninja_stars", 0))
	if role == "ninja":
		formula_lbl.text = "%d × %d = %d  ★%d" % [honor, mult, honor_score, stars]
	row.add_child(formula_lbl)

	# Daimyo bonus.
	var daimyo := UiTexts.i(pl.get("daimyo_bonus", 0))
	var daimyo_lbl := UiKit.label(("+%d" % daimyo) if daimyo > 0 else "—", 13, UiTheme.GOLD_LIGHT if daimyo > 0 else UiTheme.MUTED, daimyo > 0, HORIZONTAL_ALIGNMENT_RIGHT)
	daimyo_lbl.custom_minimum_size.x = 54.0
	daimyo_lbl.tooltip_text = "Карты «Даймё» в руке на конец партии: %d" % daimyo
	row.add_child(daimyo_lbl)

	# Total.
	var total_lbl := UiKit.label(str(UiTexts.i(pl.get("total", 0))), 17, UiTheme.GOLD_LIGHT if is_winner else UiTheme.CREAM, true, HORIZONTAL_ALIGNMENT_RIGHT)
	total_lbl.custom_minimum_size.x = 50.0
	row.add_child(total_lbl)
	return row_panel


func _build_you_panel(players: Array, names: Dictionary) -> PanelContainer:
	var panel := UiKit.panel(10, 8, Color("1a1411"), UiTheme.PANEL_BORDER, 1, true)
	var box := UiKit.vbox(4)
	panel.add_child(box)
	box.add_child(UiKit.label("ВАША РОЛЬ", 11, UiTheme.GOLD, true, HORIZONTAL_ALIGNMENT_LEFT))

	var me: Dictionary = {}
	for raw_player in players:
		if typeof(raw_player) == TYPE_DICTIONARY and UiTexts.i((raw_player as Dictionary).get("player_id", -1), -1) == _player_id:
			me = raw_player
			break
	if me.is_empty():
		box.add_child(UiKit.wrap_label("Итоги вашей роли появятся после завершения партии.", 13, UiTheme.CREAM_DIM))
		return panel

	var role := UiTexts.s(me.get("role", ""))
	var team := UiTexts.s(me.get("team", ""))
	var is_winner := UiTexts.b(me.get("is_winner", false))
	var head := UiKit.hbox(8)
	var crest := UiTheme.make_icon(UiTheme.crest_path(role), 36)
	crest.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(crest)
	var my_char := UiTexts.s(me.get("character", ""))
	var my_art := UiTheme.character_art(my_char)
	if my_art != null:
		var my_portrait := TextureRect.new()
		my_portrait.texture = my_art
		my_portrait.custom_minimum_size = Vector2(44, 44)
		my_portrait.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		my_portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		my_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		my_portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
		my_portrait.tooltip_text = UiTexts.character_tooltip(my_char)
		head.add_child(my_portrait)
	var head_text := UiKit.vbox(0)
	head_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head_text.add_child(UiKit.title(UiTexts.role_name(role), 20, UiTheme.role_color(role)))
	var team_lbl := UiKit.label("Команда: %s" % UiTexts.team_name(team), 13, UiTheme.team_color(team), true)
	team_lbl.clip_text = true
	head_text.add_child(team_lbl)
	head.add_child(head_text)
	box.add_child(head)

	box.add_child(UiKit.divider(Color(0.85, 0.66, 0.29, 0.22), 1))

	var summary := UiKit.wrap_label(_role_summary(role, team, me), 12, UiTheme.CREAM_DIM)
	box.add_child(summary)

	var result_chip_holder := UiKit.hbox(0)
	var chip_text := "Ваша команда победила!" if is_winner else "Ваша команда уступила"
	var chip_color := UiTheme.GREEN if is_winner else UiTheme.MUTED
	result_chip_holder.add_child(UiKit.chip(chip_text, chip_color, 12, is_winner))
	box.add_child(result_chip_holder)

	var total := UiTexts.i(me.get("total", 0))
	var score_row := UiKit.hbox(8)
	score_row.add_child(UiKit.label("Ваш вклад:", 12, UiTheme.CREAM_DIM))
	score_row.add_child(UiKit.spacer(true))
	score_row.add_child(UiKit.label("%d %s" % [total, EventFormatter.plural(total, "очко", "очка", "очков")], 16, UiTheme.GOLD_LIGHT, true))
	box.add_child(score_row)
	var nm := UiTexts.s(me.get("name", names.get(_player_id, "")))
	if nm != "":
		var nm_lbl := UiKit.label("Игрок: %s" % nm, 11, UiTheme.MUTED)
		nm_lbl.clip_text = true
		box.add_child(nm_lbl)
	return panel


func _role_summary(role: String, team: String, me: Dictionary) -> String:
	match role:
		"shogun":
			return "Сёгун возглавляет команду «Сёгун и Самураи». Она побеждает, если все Ниндзя и Ронины повержены. Честь Сёгуна удваивается."
		"samurai":
			return "Самурай сражается за команду «Сёгун и Самураи». Она побеждает, если все Ниндзя и Ронины повержены. Честь Самурая удваивается."
		"ninja":
			return "Ниндзя побеждают, когда повержены Сёгун и все Самураи. Честь Ниндзя умножается на число звёзд ниндзя, а лучший ниндзя получает больше."
		"ronin":
			return "Ронин играет сам за себя: его команда побеждает, если он единственный выживший (Мастер Меча) или набрал больше всех очков чести."
	if team == "hidden" or team == "":
		return "Ваша роль и итоги команды подсчитаны сервером."
	return "Итог вашей команды подсчитан по очкам чести её участников."


func _build_deadly_panel(players: Array, names: Dictionary) -> PanelContainer:
	var panel := UiKit.panel(10, 8, Color("211512"), Color(0.85, 0.45, 0.3, 0.65), 1, true)
	var box := UiKit.vbox(4)
	panel.add_child(box)
	var deadly: Dictionary = UiTexts.d(_result.get("deadly_strike", {}))
	if not UiTexts.b(deadly.get("applied", false)):
		panel.visible = false
		return panel
	var head := UiKit.hbox(8)
	head.add_child(UiTheme.make_icon("res://assets/ui/icon_ninja_star.svg", 16))
	head.add_child(UiKit.label("Смертельный удар", 15, UiTheme.ORANGE, true))
	box.add_child(head)
	var defeated_id := UiTexts.i(deadly.get("defeated_id", -1), -1)
	var by_id := UiTexts.i(deadly.get("by_id", -1), -1)
	var dead_team := UiTexts.s(deadly.get("team", ""))
	var defeated_name := UiTexts.s(names.get(defeated_id, "Игрок"), "Игрок")
	var by_name := UiTexts.s(names.get(by_id, "Игрок"), "Игрок")
	var text := "%s нанёс смертельный удар союзнику — %s. Команда «%s» оштрафована на %d %s." % [
		by_name, defeated_name, UiTexts.team_name(dead_team), DEADLY_STRIKE_PENALTY,
		EventFormatter.plural(DEADLY_STRIKE_PENALTY, "очко", "очка", "очков")
	]
	box.add_child(UiKit.wrap_label(text, 12, UiTheme.CREAM))
	return panel


## Players are listed in table seat order. Result entries are grouped by team
## and may not carry "seat", so the lobby seat map is used as a fallback.
func _sort_by_seat(players: Array) -> Array:
	var seats_by_pid: Dictionary = {}
	for raw in UiTexts.a(_lobby.get("players", [])):
		if typeof(raw) == TYPE_DICTIONARY and (raw as Dictionary).has("seat"):
			seats_by_pid[UiTexts.i((raw as Dictionary).get("player_id", -1), -1)] = UiTexts.i((raw as Dictionary).get("seat", 0))
	var has_seat := false
	for p in players:
		if typeof(p) != TYPE_DICTIONARY:
			continue
		var pd: Dictionary = p
		if pd.has("seat") or seats_by_pid.has(UiTexts.i(pd.get("player_id", -1), -1)):
			has_seat = true
			break
	if not has_seat:
		return players
	var indexed: Array = []
	for idx in players.size():
		if typeof(players[idx]) != TYPE_DICTIONARY:
			continue
		var p: Dictionary = players[idx]
		var pid := UiTexts.i(p.get("player_id", 0))
		var seat := UiTexts.i(p.get("seat", seats_by_pid.get(pid, idx)), idx)
		indexed.append({
			"p": p,
			"seat": seat,
			"pid": pid,
			"idx": idx,
		})
	indexed.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["seat"]) != int(b["seat"]):
			return int(a["seat"]) < int(b["seat"])
		if int(a["pid"]) != int(b["pid"]):
			return int(a["pid"]) < int(b["pid"])
		return int(a["idx"]) < int(b["idx"])
	)
	var out: Array = []
	for entry in indexed:
		out.append(entry["p"])
	return out


func _names_from_players(players: Array) -> Dictionary:
	var out: Dictionary = {}
	for raw_player in players:
		if typeof(raw_player) == TYPE_DICTIONARY:
			var pl: Dictionary = raw_player
			out[UiTexts.i(pl.get("player_id", -1), -1)] = UiTexts.s(pl.get("name", "Игрок"), "Игрок")
	return out


func _team_crest(team: String) -> String:
	match team:
		"ninja":
			return "res://assets/ui/crest_ninja.svg"
		"ronin":
			return "res://assets/ui/crest_ronin.svg"
		"shogun_samurai":
			return "res://assets/ui/crest_shogun.svg"
	return "res://assets/ui/emblem.svg"


# =============================================================================
# Rematch / leave
# =============================================================================

func _lobby_you() -> Dictionary:
	return UiTexts.d(_lobby.get("you", {}))


func _lobby_owner_id() -> int:
	var raw: Variant = _lobby.get("owner_id", null)
	if raw == null:
		return 0
	return UiTexts.i(raw, 0)


func _is_owner() -> bool:
	var you := _lobby_you()
	if not you.is_empty() and you.has("is_owner"):
		return UiTexts.b(you.get("is_owner", false))
	var owner_id := _lobby_owner_id()
	return owner_id > 0 and owner_id == _player_id


func _owner_name() -> String:
	var owner_id := _lobby_owner_id()
	for raw_player in UiTexts.a(_lobby.get("players", [])):
		if typeof(raw_player) == TYPE_DICTIONARY and UiTexts.i((raw_player as Dictionary).get("player_id", -1), -1) == owner_id:
			return UiTexts.s((raw_player as Dictionary).get("name", ""), "")
	for raw_player in UiTexts.a(_result.get("players", [])):
		if typeof(raw_player) == TYPE_DICTIONARY and UiTexts.i((raw_player as Dictionary).get("player_id", -1), -1) == owner_id:
			return UiTexts.s((raw_player as Dictionary).get("name", ""), "")
	return ""


func _refresh_rematch() -> void:
	if _rematch_btn == null or _rematch_hint == null:
		return
	var owner := _is_owner()
	_rematch_btn.visible = true
	if _rematch_requested:
		_rematch_btn.disabled = true
		_rematch_btn.text = "Реванш запрошен…"
		_rematch_hint.text = "Ожидаем остальных игроков. Когда все подтвердят реванш, начнётся новая партия."
		_rematch_hint.add_theme_color_override("font_color", UiTheme.CREAM_DIM)
	elif owner:
		_rematch_btn.disabled = false
		_rematch_btn.text = "Реванш"
		_rematch_btn.tooltip_text = "Запросить реванш: новая партия начнётся, когда все игроки будут готовы."
		_rematch_hint.text = "Вы владелец лобби: запросите реванш после готовности всех игроков."
		_rematch_hint.add_theme_color_override("font_color", UiTheme.CREAM_DIM)
	else:
		_rematch_btn.disabled = true
		_rematch_btn.text = "Реванш"
		_rematch_btn.tooltip_text = "Запросить реванш может только владелец лобби."
		var owner_name := _owner_name()
		if owner_name != "":
			_rematch_hint.text = "Реванш запрашивает владелец лобби — %s. Дождитесь его решения или покиньте лобби." % owner_name
		else:
			_rematch_hint.text = "Реванш запрашивает владелец лобби. Дождитесь его решения или покиньте лобби."
		_rematch_hint.add_theme_color_override("font_color", UiTheme.MUTED)


func _on_rematch_pressed() -> void:
	if _rematch_requested or client == null or not _is_owner():
		return
	_rematch_requested = true
	client.request_rematch()
	_refresh_rematch()


func _on_leave_pressed() -> void:
	if ui == null:
		return
	ui.modal_confirm(
		"Покинуть лобби?",
		"Вы выйдете из комнаты и вернётесь в главное меню. Ваше место освободится для других игроков.",
		"Покинуть лобби",
		_do_leave,
		"Остаться"
	)


func _do_leave() -> void:
	if ui != null:
		ui.leave_to_menu("Вы покинули лобби.")
