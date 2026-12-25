extends Control
## Lobby screen: player list (ready / owner / connection), ready toggle, start game controls.
## No class_name: attached to scenes/client/lobby.tscn.

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const UiTexts = preload("res://scripts/ui/ui_texts.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")
const Backdrop = preload("res://scripts/ui/components/backdrop.gd")
const PlayerListItem = preload("res://scripts/ui/components/player_list_item.gd")

var ui = null
var client = null
var _lobby: Dictionary = {}

var _built := false
var _state_chip_holder: HBoxContainer = null
var _count_label: Label = null
var _players_box: VBoxContainer = null
var _empty_label: Label = null
var _you_name: Label = null
var _you_seat: Label = null
var _you_status: Label = null
var _ready_btn: Button = null
var _kick_panel: Control = null
var _kick_all_btn: Button = null
var _kick_player_btn: Button = null
var _start_btn: Button = null
var _start_hint: Label = null
var _rematch_btn: Button = null
var _rematch_hint: Label = null
var _checklist: VBoxContainer = null
var _waiting_banner: PanelContainer = null
var _waiting_label: Label = null
var _refresh_btn: Button = null


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()


func setup(ui_ref: Variant, client_ref: Variant, args: Dictionary = {}) -> void:
	ui = ui_ref
	client = client_ref
	var initial: Variant = args.get("lobby", null)
	if typeof(initial) == TYPE_DICTIONARY and not (initial as Dictionary).is_empty():
		_lobby = initial
	elif client != null and typeof(client.lobby) == TYPE_DICTIONARY:
		_lobby = client.lobby
	_apply_lobby()


func update_lobby(lobby: Dictionary) -> void:
	_lobby = lobby
	_apply_lobby()


# --- Build -------------------------------------------------------------------

func _build() -> void:
	if _built:
		return
	_built = true

	var backdrop := Backdrop.new()
	backdrop.glow_center = Vector2(0.86, 0.1)
	backdrop.glow_radius = 280.0
	add_child(backdrop)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 40)
	margin.add_theme_constant_override("margin_right", 40)
	margin.add_theme_constant_override("margin_top", 22)
	margin.add_theme_constant_override("margin_bottom", 20)
	add_child(margin)

	var root := UiKit.vbox(12)
	margin.add_child(root)

	# --- Header ---
	var header := UiKit.hbox(14)
	header.add_child(UiTheme.make_icon("res://assets/ui/crest_shogun.svg", 46))
	header.add_child(UiKit.title("Лобби", 34, UiTheme.GOLD_LIGHT))
	_state_chip_holder = UiKit.hbox(8)
	_state_chip_holder.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(_state_chip_holder)
	header.add_child(UiKit.spacer(true))
	var leave_btn := UiKit.button("Покинуть лобби", "DangerButton", 180.0, 42.0)
	leave_btn.pressed.connect(_on_leave_pressed)
	header.add_child(leave_btn)
	root.add_child(header)
	root.add_child(UiKit.divider(Color(0.85, 0.66, 0.29, 0.3), 1))

	# --- Body: players (left) + controls (right) ---
	var body := UiKit.hbox(20)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(body)

	var list_panel := UiKit.panel(16, 12, Color("1a1412"), UiTheme.PANEL_BORDER, 1, true)
	list_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(list_panel)
	var list_root := UiKit.vbox(10)
	list_panel.add_child(list_root)
	var list_head := UiKit.hbox(10)
	list_head.add_child(UiKit.label("Игроки за столом", 18, UiTheme.GOLD_LIGHT, true))
	list_head.add_child(UiKit.spacer(true))
	_count_label = UiKit.label("", 14, UiTheme.CREAM_DIM)
	list_head.add_child(_count_label)
	list_root.add_child(list_head)
	list_root.add_child(UiKit.divider(Color(0.85, 0.66, 0.29, 0.22), 1))

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	list_root.add_child(scroll)
	_players_box = UiKit.vbox(8)
	_players_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_players_box)
	_empty_label = UiKit.wrap_label("Ожидание игроков…", 15, UiTheme.MUTED, false, HORIZONTAL_ALIGNMENT_CENTER)
	_empty_label.visible = false
	list_root.add_child(_empty_label)

	# Right column (scrolls vertically so nothing gets cut off on 1280×720).
	var side_scroll := ScrollContainer.new()
	side_scroll.custom_minimum_size.x = 404
	side_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(side_scroll)
	var side := UiKit.vbox(10)
	side.custom_minimum_size.x = 390
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side_scroll.add_child(side)

	# Your seat card.
	var you_panel := UiKit.panel(14, 12, Color("201814"), UiTheme.PANEL_BORDER, 1, true)
	side.add_child(you_panel)
	var you_box := UiKit.vbox(4)
	you_panel.add_child(you_box)
	you_box.add_child(UiKit.label("ВАШЕ МЕСТО", 12, UiTheme.GOLD, true))
	_you_name = UiKit.label("—", 22, UiTheme.CREAM, true)
	you_box.add_child(_you_name)
	_you_seat = UiKit.label("", 13, UiTheme.CREAM_DIM)
	you_box.add_child(_you_seat)
	_you_status = UiKit.label("", 14, UiTheme.CREAM, true)
	you_box.add_child(_you_status)

	# Ready controls.
	var ready_panel := UiKit.panel(14, 12, Color("1a1412"), UiTheme.PANEL_BORDER, 1, true)
	side.add_child(ready_panel)
	var ready_box := UiKit.vbox(8)
	ready_panel.add_child(ready_box)
	_ready_btn = UiKit.button("Не готов", "PrimaryButton", 0.0, 44.0)
	_ready_btn.pressed.connect(_on_ready_pressed)
	ready_box.add_child(_ready_btn)

	# Owner-only lobby management.
	var kick_panel := UiKit.panel(14, 12, Color("1a1412"), UiTheme.PANEL_BORDER, 1, true)
	_kick_panel = kick_panel
	side.add_child(kick_panel)
	var kick_box := UiKit.vbox(8)
	kick_panel.add_child(kick_box)
	kick_box.add_child(UiKit.label("Управление лобби", 13, UiTheme.GOLD, true))
	_kick_player_btn = UiKit.button("Исключить игрока…", "DangerButton", 0.0, 42.0)
	_kick_player_btn.pressed.connect(_on_kick_player_pressed)
	_kick_player_btn.visible = false
	kick_box.add_child(_kick_player_btn)
	_kick_all_btn = UiKit.button("Исключить всех", "DangerButton", 0.0, 42.0)
	_kick_all_btn.pressed.connect(_on_kick_all_pressed)
	kick_box.add_child(_kick_all_btn)
	kick_box.add_child(UiKit.wrap_label("Все остальные игроки будут удалены из лобби и отключены от сервера.", 12, UiTheme.CREAM_DIM))

	# Start / rematch controls.
	var start_panel := UiKit.panel(14, 12, Color("1a1412"), UiTheme.PANEL_BORDER, 1, true)
	side.add_child(start_panel)
	var start_box := UiKit.vbox(8)
	start_panel.add_child(start_box)
	_start_btn = UiKit.button("Начать игру", "PrimaryButton", 0.0, 44.0)
	_start_btn.pressed.connect(_on_start_pressed)
	start_box.add_child(_start_btn)
	_start_hint = UiKit.wrap_label("", 13, UiTheme.CREAM_DIM)
	start_box.add_child(_start_hint)
	_rematch_btn = UiKit.button("Запросить реванш", "PrimaryButton", 0.0, 42.0)
	_rematch_btn.pressed.connect(_on_rematch_pressed)
	_rematch_btn.visible = false
	start_box.add_child(_rematch_btn)
	_rematch_hint = UiKit.wrap_label("", 13, UiTheme.CREAM_DIM)
	_rematch_hint.visible = false
	start_box.add_child(_rematch_hint)

	# Checklist / info panel.
	var info_panel := UiKit.panel(14, 12, Color("181210"), UiTheme.PANEL_BORDER, 1, true)
	info_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side.add_child(info_panel)
	var info_box := UiKit.vbox(8)
	info_panel.add_child(info_box)
	info_box.add_child(UiKit.label("Условия старта", 15, UiTheme.GOLD_LIGHT, true))
	_checklist = UiKit.vbox(5)
	info_box.add_child(_checklist)
	_waiting_banner = PanelContainer.new()
	_waiting_banner.add_theme_stylebox_override("panel", UiTheme.flat_left_accent(Color(0.3, 0.18, 0.06, 0.85), UiTheme.GOLD, 5))
	_waiting_label = UiKit.wrap_label("", 13, UiTheme.CREAM)
	_waiting_banner.add_child(_waiting_label)
	info_box.add_child(_waiting_banner)
	info_box.add_child(UiKit.spacer(true, true))
	_refresh_btn = UiKit.button("Обновить", "GhostButton", 0.0, 34.0)
	_refresh_btn.pressed.connect(_on_refresh_pressed)
	info_box.add_child(_refresh_btn)


# --- Apply data --------------------------------------------------------------

func _apply_lobby() -> void:
	if not _built:
		return
	var lobby := _lobby
	var players: Array = _sort_by_seat(UiTexts.a(lobby.get("players", [])))
	var you: Dictionary = UiTexts.d(lobby.get("you", {}))
	var state := UiTexts.s(lobby.get("state", "lobby"), "lobby")
	var owner_id := UiTexts.i(lobby.get("owner_id", -1), -1)
	var min_players := UiTexts.i(lobby.get("min_players", 3), 3)
	var max_players := UiTexts.i(lobby.get("max_players", 7), 7)
	var can_start := UiTexts.b(lobby.get("can_start", false))
	var you_id := UiTexts.i(you.get("player_id", -1), -1)
	var you_ready := UiTexts.b(you.get("ready", false))
	var you_owner := UiTexts.b(you.get("is_owner", false))
	var you_admin := UiTexts.b(you.get("is_admin", false))

	# Header state chip.
	UiKit.clear_children(_state_chip_holder)
	match state:
		"lobby":
			_state_chip_holder.add_child(UiKit.chip("Ожидание игроков", UiTheme.GOLD_LIGHT, 13))
		"in_game":
			_state_chip_holder.add_child(UiKit.chip("Идёт партия", UiTheme.ORANGE, 13))
		"finished":
			_state_chip_holder.add_child(UiKit.chip("Ожидание реванша", UiTheme.RED_BRIGHT, 13))
		_:
			_state_chip_holder.add_child(UiKit.chip(state, UiTheme.MUTED, 13))

	# Player list.
	if you_admin:
		_count_label.text = "Игроков: %d из %d (админ: от 1)" % [players.size(), max_players]
	else:
		_count_label.text = "Игроков: %d из %d (минимум %d)" % [players.size(), max_players, min_players]
	UiKit.clear_children(_players_box)
	for entry in players:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var item := PlayerListItem.new()
		item.setup(entry, UiTexts.i(entry.get("player_id", -1), -1) == you_id)
		_players_box.add_child(item)
	_empty_label.visible = players.is_empty()

	# Owner / not-ready names.
	var owner_name := ""
	var not_ready: Array[String] = []
	var offline: Array[String] = []
	for entry in players:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var pid := UiTexts.i(entry.get("player_id", -1), -1)
		var pname := UiTexts.s(entry.get("name", "?"))
		if pid == owner_id:
			owner_name = pname
		if not UiTexts.b(entry.get("ready", false)):
			not_ready.append(pname)
		if not UiTexts.b(entry.get("connected", true)):
			offline.append(pname)

	# Your seat card.
	var you_name := ""
	for entry in players:
		if typeof(entry) == TYPE_DICTIONARY and UiTexts.i(entry.get("player_id", -1), -1) == you_id:
			you_name = UiTexts.s(entry.get("name", ""))
	if you_name == "":
		you_name = "Вы"
	_you_name.text = you_name
	_you_seat.text = "Место №%d за столом%s" % [UiTexts.i(you.get("seat", 0)) + 1, " · администратор" if you_admin else ""]
	if state == "finished":
		_you_status.text = "Ожидание реванша"
		_you_status.add_theme_color_override("font_color", UiTheme.ORANGE)
	elif you_ready:
		_you_status.text = "✓ Вы готовы"
		_you_status.add_theme_color_override("font_color", UiTheme.GREEN)
	else:
		_you_status.text = "… Вы ещё не готовы"
		_you_status.add_theme_color_override("font_color", UiTheme.CREAM_DIM)

	# Ready toggle.
	var show_ready := state == "lobby"
	_ready_btn.visible = show_ready
	if show_ready:
		if you_ready:
			_ready_btn.text = "✓ Готов"
			_ready_btn.theme_type_variation = &""
			_ready_btn.add_theme_stylebox_override("normal", UiTheme.flat(Color("2f5228"), UiTheme.GREEN, 2, 9, 24, 11))
			_ready_btn.add_theme_stylebox_override("hover", UiTheme.flat(Color("3d6a33"), Color("a8dd92"), 2, 9, 24, 11))
			_ready_btn.add_theme_stylebox_override("pressed", UiTheme.flat(Color("243f1f"), UiTheme.GREEN, 2, 9, 24, 11))
			_ready_btn.add_theme_font_override("font", UiTheme.bold_font())
			_ready_btn.add_theme_font_size_override("font_size", 19)
		else:
			_ready_btn.text = "Не готов"
			_ready_btn.theme_type_variation = &"PrimaryButton"
			_ready_btn.remove_theme_stylebox_override("normal")
			_ready_btn.remove_theme_stylebox_override("hover")
			_ready_btn.remove_theme_stylebox_override("pressed")
			_ready_btn.remove_theme_font_override("font")
			_ready_btn.remove_theme_font_size_override("font_size")

	# Owner-only "kick everyone" and admin-only "kick one" controls.
	_kick_panel.visible = state == "lobby" and you_owner and players.size() > 1
	_kick_player_btn.visible = you_admin and players.size() > 1

	# Start / rematch controls.
	_start_btn.visible = state == "lobby"
	_start_hint.visible = state == "lobby"
	_rematch_btn.visible = state == "finished"
	_rematch_hint.visible = state == "finished"
	if state == "lobby":
		_start_btn.disabled = not (you_owner and can_start)
		if you_owner:
			if you_admin:
				_start_hint.text = "Вы — администратор: можно начать тестовую партию с 1–7 игроками без готовности."
				_start_hint.add_theme_color_override("font_color", UiTheme.GOLD_LIGHT)
			elif can_start:
				_start_hint.text = "Все готовы — можно начинать."
				_start_hint.add_theme_color_override("font_color", UiTheme.GREEN)
			else:
				var reasons: Array[String] = []
				if players.size() < min_players:
					reasons.append("нужно минимум %d игроков (сейчас %d)" % [min_players, players.size()])
				if not not_ready.is_empty():
					reasons.append("не готовы: " + ", ".join(not_ready))
				if not offline.is_empty():
					reasons.append("нет связи: " + ", ".join(offline))
				if reasons.is_empty():
					reasons.append("условия старта не выполнены")
				_start_hint.text = "Начать пока нельзя: " + "; ".join(reasons) + "."
				_start_hint.add_theme_color_override("font_color", UiTheme.CREAM_DIM)
		else:
			_start_hint.text = "Игру начнёт владелец лобби — %s." % owner_name
			_start_hint.add_theme_color_override("font_color", UiTheme.CREAM_DIM)
	elif state == "finished":
		_rematch_btn.disabled = not you_owner
		if you_owner:
			_rematch_hint.text = "Реванш начнётся, когда все будут готовы."
		else:
			_rematch_hint.text = "Реванш запрашивает владелец лобби — %s." % owner_name
	else:
		_rematch_hint.visible = false

	# Checklist.
	UiKit.clear_children(_checklist)
	if you_admin:
		var admin_players_ok := players.size() >= 1 and players.size() <= max_players
		_checklist.add_child(_check_line(admin_players_ok, "Игроков: %d (админ: от 1 до %d)" % [players.size(), max_players]))
		_checklist.add_child(_check_line(true, "Готовность не требуется для тестового старта"))
	else:
		var players_ok := players.size() >= min_players and players.size() <= max_players
		_checklist.add_child(_check_line(players_ok, "Игроков: %d (нужно от %d до %d)" % [players.size(), min_players, max_players]))
		var all_ready := not players.is_empty() and not_ready.is_empty()
		_checklist.add_child(_check_line(all_ready, "Все готовы" if all_ready else "Не готовы: " + ", ".join(not_ready)))
		_checklist.add_child(_check_line(offline.is_empty(), "Все на связи" if offline.is_empty() else "Нет связи: " + ", ".join(offline)))
	if you_admin:
		_checklist.add_child(_check_line(true, "Вы — администратор"))
	if you_owner:
		_checklist.add_child(_check_line(true, "Вы — владелец лобби"))
	else:
		_checklist.add_child(_check_line(true, "Владелец лобби: %s" % owner_name))

	if state == "finished":
		_waiting_banner.visible = true
		_waiting_label.text = "Ожидание реванша — запрос от владельца лобби (%s)." % owner_name
	elif state == "in_game":
		_waiting_banner.visible = true
		_waiting_label.text = "Идёт партия — лобби откроется после её окончания."
	elif can_start and you_owner:
		_waiting_banner.visible = true
		if you_admin:
			_waiting_label.text = "Вы — администратор: можно начинать тестовую партию (1–7 игроков)."
		else:
			_waiting_label.text = "Всё готово — нажмите «Начать игру»."
	else:
		_waiting_banner.visible = true
		_waiting_label.text = "Ожидаем готовность игроков."


## Players are listed in table seat order (falls back to the server order).
func _sort_by_seat(players: Array) -> Array:
	var has_seat := false
	for p in players:
		if typeof(p) == TYPE_DICTIONARY and (p as Dictionary).has("seat"):
			has_seat = true
			break
	if not has_seat:
		return players
	var indexed: Array = []
	for idx in players.size():
		if typeof(players[idx]) != TYPE_DICTIONARY:
			continue
		var p: Dictionary = players[idx]
		indexed.append({
			"p": p,
			"seat": UiTexts.i(p.get("seat", idx), idx),
			"pid": UiTexts.i(p.get("player_id", 0)),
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


func _check_line(ok: bool, text: String) -> HBoxContainer:
	var row := UiKit.hbox(8)
	var mark := UiKit.label("✓" if ok else "✗", 15, UiTheme.GREEN if ok else UiTheme.RED_BRIGHT, true)
	mark.custom_minimum_size.x = 18
	row.add_child(mark)
	var lbl := UiKit.wrap_label(text, 13, UiTheme.CREAM if ok else UiTheme.CREAM_DIM)
	row.add_child(lbl)
	return row


# --- Handlers ----------------------------------------------------------------

func _on_ready_pressed() -> void:
	if client == null:
		return
	var you: Dictionary = UiTexts.d(_lobby.get("you", {}))
	var current := UiTexts.b(you.get("ready", false))
	client.set_ready(not current)


func _on_start_pressed() -> void:
	if client == null:
		return
	client.request_start_game()


func _on_rematch_pressed() -> void:
	if client == null:
		return
	client.request_rematch()


func _on_kick_all_pressed() -> void:
	if ui == null or client == null:
		return
	ui.modal_confirm(
		"Исключить всех из лобби?",
		"Все остальные игроки будут удалены из лобби и отключены от сервера. Вы останетесь единственным игроком в комнате.",
		"Исключить всех",
		_do_kick_all,
		"Отмена"
	)


func _do_kick_all() -> void:
	if client != null:
		client.request_kick_all()


func _on_kick_player_pressed() -> void:
	if ui == null or client == null:
		return
	var players: Array = UiTexts.a(_lobby.get("players", []))
	var you: Dictionary = UiTexts.d(_lobby.get("you", {}))
	var you_id := UiTexts.i(you.get("player_id", -1), -1)
	var options: Array = []
	for raw in players:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var p: Dictionary = raw
		var pid := UiTexts.i(p.get("player_id", -1), -1)
		if pid <= 0 or pid == you_id:
			continue
		options.append({
			"text": UiTexts.s(p.get("name", "Игрок %d" % pid)),
			"hint": "Место №%d" % (UiTexts.i(p.get("seat", 0)) + 1),
			"value": pid,
		})
	if options.is_empty():
		ui.toast("В лобби нет других игроков.", "info")
		return
	ui.modal_choice(
		"Исключить игрока",
		"Кого исключить из лобби?",
		options,
		Callable(self, "_on_kick_target_chosen")
	)


func _on_kick_target_chosen(value: Variant) -> void:
	if value == null or ui == null:
		return
	var target_id := UiTexts.i(value, -1)
	if target_id <= 0:
		return
	var target_name := "Игрок %d" % target_id
	var players: Array = UiTexts.a(_lobby.get("players", []))
	for raw in players:
		if typeof(raw) == TYPE_DICTIONARY and UiTexts.i((raw as Dictionary).get("player_id", -1), -1) == target_id:
			target_name = UiTexts.s((raw as Dictionary).get("name", target_name))
			break
	ui.modal_confirm(
		"Исключить %s?" % target_name,
		"Игрок будет удалён из лобби и отключён от сервера.",
		"Исключить",
		_do_kick_player.bind(target_id),
		"Отмена"
	)


func _do_kick_player(player_id: int) -> void:
	if client != null:
		client.request_kick_player(player_id)


func _on_refresh_pressed() -> void:
	if client == null:
		return
	client.request_state()


func _on_leave_pressed() -> void:
	if ui == null:
		return
	ui.modal_confirm(
		"Покинуть лобби?",
		"Вы вернётесь в главное меню.",
		"Покинуть",
		_do_leave,
		"Остаться"
	)


func _do_leave() -> void:
	if ui != null:
		ui.leave_to_menu("Вы покинули лобби.")
