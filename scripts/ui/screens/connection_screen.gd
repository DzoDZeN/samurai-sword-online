extends Control
## Connection screen: server address, port, player name, optional password.
## Calls Client.connect_to_server(addr, port, name, password, true); shows join errors.
## No class_name: attached to scenes/client/connection.tscn.

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const UiTexts = preload("res://scripts/ui/ui_texts.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")
const Backdrop = preload("res://scripts/ui/components/backdrop.gd")

const DEFAULT_ADDRESS := "127.0.0.1"
const DEFAULT_PORT := 24500
const NAME_MIN := 2
const NAME_MAX := 20

var ui = null
var client = null

var _built := false
var _address_edit: LineEdit = null
var _port_edit: LineEdit = null
var _name_edit: LineEdit = null
var _password_edit: LineEdit = null
var _show_password_check: CheckButton = null
var _connect_btn: Button = null
var _back_btn: Button = null
var _banner: PanelContainer = null
var _banner_title: Label = null
var _banner_hint: Label = null
var _name_hint: Label = null
var _status_row: HBoxContainer = null
var _status_dot: ColorRect = null
var _status_label: Label = null
var _admin_btn: Button = null
var _admin_pass_edit: LineEdit = null
var _dot_tween: Tween = null
var _busy := false
var _pending_focus := ""


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()


func setup(ui_ref: Variant, client_ref: Variant, args: Dictionary = {}) -> void:
	ui = ui_ref
	client = client_ref
	_load_defaults()
	_apply_args(args)
	_validate_name_live()
	if not args.is_empty() and (args.has("code") or args.has("message")):
		var code := UiTexts.s(args.get("code", ""))
		_show_error(code, UiTexts.s(args.get("message", "")))
		_pending_focus = "password" if code == "PASSWORD_REQUIRED" or code == "PASSWORD_INCORRECT" else ""
		_apply_pending_focus.call_deferred()
	else:
		_hide_banner()
		_focus_initial.call_deferred()


func on_connection_state(state: String, message: String) -> void:
	match state:
		"connecting":
			_set_busy(true, "Подключение к серверу…")
		"joining":
			_set_busy(true, "Вход в лобби…")
		"joined":
			_set_busy(true, "Загрузка лобби…")
		"disconnected":
			_set_busy(false, "")
			if message != "":
				_show_error("", message)
		"idle":
			_set_busy(false, "")
		_:
			pass


func on_join_failed(code: String, message: String) -> void:
	_set_busy(false, "")
	_show_error(code, message)
	_pending_focus = "password" if code == "PASSWORD_REQUIRED" or code == "PASSWORD_INCORRECT" else ""
	_apply_pending_focus.call_deferred()


# --- Build -------------------------------------------------------------------

func _build() -> void:
	if _built:
		return
	_built = true

	var backdrop := Backdrop.new()
	backdrop.glow_center = Vector2(0.5, 0.12)
	backdrop.glow_radius = 300.0
	add_child(backdrop)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var panel := UiKit.panel(24, 14, Color("1b1412"), UiTheme.PANEL_BORDER, 1, true)
	panel.custom_minimum_size.x = 660
	center.add_child(panel)

	var root := UiKit.vbox(10)
	root.custom_minimum_size.x = 612
	panel.add_child(root)

	# Header.
	var header := UiKit.hbox(14)
	header.add_child(UiTheme.make_icon("res://assets/ui/crest_samurai.svg", 46))
	var header_text := UiKit.vbox(0)
	var title := UiKit.title("Подключение к серверу", 28, UiTheme.GOLD_LIGHT)
	header_text.add_child(title)
	header.add_child(header_text)
	root.add_child(header)
	root.add_child(UiKit.divider(Color(0.85, 0.66, 0.29, 0.35), 1))

	# Error / info banner.
	_banner = PanelContainer.new()
	_banner.visible = false
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var banner_box := UiKit.vbox(3)
	_banner_title = UiKit.wrap_label("", 15, UiTheme.CREAM, true)
	banner_box.add_child(_banner_title)
	_banner_hint = UiKit.wrap_label("", 13, UiTheme.CREAM_DIM)
	banner_box.add_child(_banner_hint)
	_banner.add_child(banner_box)
	root.add_child(_banner)

	# Address + port row.
	var addr_row := UiKit.hbox(12)
	var addr_col := UiKit.vbox(4)
	addr_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	addr_col.add_child(UiKit.label("Адрес сервера", 14, UiTheme.GOLD_LIGHT, true))
	_address_edit = LineEdit.new()
	_address_edit.placeholder_text = "127.0.0.1"
	_address_edit.text_submitted.connect(_on_text_submitted)
	addr_col.add_child(_address_edit)
	addr_row.add_child(addr_col)
	var port_col := UiKit.vbox(4)
	port_col.add_child(UiKit.label("Порт", 14, UiTheme.GOLD_LIGHT, true))
	_port_edit = LineEdit.new()
	_port_edit.placeholder_text = str(DEFAULT_PORT)
	_port_edit.max_length = 5
	_port_edit.custom_minimum_size.x = 108
	_port_edit.text_submitted.connect(_on_text_submitted)
	port_col.add_child(_port_edit)
	addr_row.add_child(port_col)
	root.add_child(addr_row)

	# Player name.
	var name_col := UiKit.vbox(4)
	var name_row := UiKit.hbox(8)
	name_row.add_child(UiKit.label("Имя игрока", 14, UiTheme.GOLD_LIGHT, true))
	_name_hint = UiKit.label("", 12, UiTheme.MUTED)
	_name_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	name_row.add_child(_name_hint)
	name_col.add_child(name_row)
	_name_edit = LineEdit.new()
	_name_edit.placeholder_text = "От 2 до 20 символов"
	_name_edit.max_length = NAME_MAX
	_name_edit.text_changed.connect(_on_name_changed)
	_name_edit.text_submitted.connect(_on_text_submitted)
	name_col.add_child(_name_edit)
	root.add_child(name_col)

	# Password.
	var pass_col := UiKit.vbox(4)
	var pass_row := UiKit.hbox(8)
	pass_row.add_child(UiKit.label("Пароль сервера", 14, UiTheme.GOLD_LIGHT, true))
	pass_row.add_child(UiKit.spacer(true))
	_show_password_check = CheckButton.new()
	_show_password_check.text = "Показать"
	_show_password_check.add_theme_font_size_override("font_size", 13)
	_show_password_check.toggled.connect(_on_show_password_toggled)
	pass_row.add_child(_show_password_check)
	pass_col.add_child(pass_row)
	_password_edit = LineEdit.new()
	_password_edit.secret = true
	_password_edit.placeholder_text = "Если задан на сервере"
	_password_edit.text_submitted.connect(_on_text_submitted)
	pass_col.add_child(_password_edit)
	root.add_child(pass_col)

	# Busy status row.
	_status_row = UiKit.hbox(8)
	_status_row.visible = false
	_status_dot = ColorRect.new()
	_status_dot.color = UiTheme.GOLD_LIGHT
	_status_dot.custom_minimum_size = Vector2(10, 10)
	_status_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_status_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_row.add_child(_status_dot)
	_status_label = UiKit.label("", 14, UiTheme.GOLD_LIGHT, true)
	_status_row.add_child(_status_label)
	root.add_child(_status_row)

	root.add_child(UiKit.spacer(false, false, Vector2(0, 2)))

	# Buttons.
	var btn_row := UiKit.hbox(12)
	_back_btn = UiKit.button("Назад", "", 140.0, 46.0)
	_back_btn.pressed.connect(_on_back_pressed)
	btn_row.add_child(_back_btn)
	btn_row.add_child(UiKit.spacer(true))
	_connect_btn = UiKit.button("Подключиться", "PrimaryButton", 240.0, 46.0)
	_connect_btn.pressed.connect(_on_connect_pressed)
	btn_row.add_child(_connect_btn)
	root.add_child(btn_row)

	# Unobtrusive admin login entry at the very bottom of the screen.
	_admin_btn = Button.new()
	_admin_btn.text = "Войти как админ"
	_admin_btn.flat = true
	_admin_btn.focus_mode = Control.FOCUS_NONE
	_admin_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_admin_btn.add_theme_font_size_override("font_size", 12)
	_admin_btn.add_theme_color_override("font_color", Color(UiTheme.MUTED.r, UiTheme.MUTED.g, UiTheme.MUTED.b, 0.55))
	_admin_btn.add_theme_color_override("font_hover_color", Color(UiTheme.GOLD_LIGHT.r, UiTheme.GOLD_LIGHT.g, UiTheme.GOLD_LIGHT.b, 0.9))
	_admin_btn.add_theme_color_override("font_pressed_color", UiTheme.GOLD_LIGHT)
	_admin_btn.add_theme_color_override("font_focus_color", Color(UiTheme.MUTED.r, UiTheme.MUTED.g, UiTheme.MUTED.b, 0.55))
	_admin_btn.anchor_left = 0.5
	_admin_btn.anchor_right = 0.5
	_admin_btn.anchor_top = 1.0
	_admin_btn.anchor_bottom = 1.0
	_admin_btn.offset_left = -80.0
	_admin_btn.offset_right = 80.0
	_admin_btn.offset_top = -32.0
	_admin_btn.offset_bottom = -8.0
	_admin_btn.pressed.connect(_on_admin_login_pressed)
	add_child(_admin_btn)

	_dot_tween = _status_dot.create_tween().set_loops()
	_dot_tween.tween_property(_status_dot, "modulate:a", 0.25, 0.5).set_trans(Tween.TRANS_SINE)
	_dot_tween.tween_property(_status_dot, "modulate:a", 1.0, 0.5).set_trans(Tween.TRANS_SINE)
	_dot_tween.pause()


func _load_defaults() -> void:
	_set_busy(false, "")
	_hide_banner()
	var address := UiTexts.s(Settings.get_value("last_address", DEFAULT_ADDRESS)).strip_edges()
	if address == "":
		address = DEFAULT_ADDRESS
	_address_edit.text = address
	var port := UiTexts.i(Settings.get_value("last_port", DEFAULT_PORT), DEFAULT_PORT)
	if port < 1 or port > 65535:
		port = DEFAULT_PORT
	_port_edit.text = str(port)
	_name_edit.text = UiTexts.s(Settings.get_value("player_name", "")).strip_edges()
	_password_edit.text = ""
	_password_edit.secret = true
	_show_password_check.set_pressed_no_signal(false)


func _apply_args(args: Dictionary) -> void:
	# A resumed connection attempt may carry the previous address / port / name.
	if args.has("address"):
		_address_edit.text = UiTexts.s(args.get("address", _address_edit.text))
	if args.has("port"):
		_port_edit.text = str(UiTexts.i(args.get("port", DEFAULT_PORT), DEFAULT_PORT))
	if args.has("player_name"):
		_name_edit.text = UiTexts.s(args.get("player_name", _name_edit.text))


# --- Validation --------------------------------------------------------------

func _clean_name() -> String:
	return _name_edit.text.strip_edges()


## Returns "" when valid, otherwise a Russian validation message.
func _name_error(cleaned: String) -> String:
	if cleaned.length() < NAME_MIN or cleaned.length() > NAME_MAX:
		return "Имя: от 2 до 20 символов."
	for idx in cleaned.length():
		var code := cleaned.unicode_at(idx)
		if code < 32 or code == 127:
			return "Имя содержит недопустимые символы."
	return ""


func _validate_name_live() -> void:
	var cleaned := _clean_name()
	if cleaned == "" or _name_error(cleaned) != "":
		_name_hint.text = "2–20 символов"
		_name_hint.add_theme_color_override("font_color", UiTheme.ORANGE)
	else:
		_name_hint.text = "✓ %d из 20" % cleaned.length()
		_name_hint.add_theme_color_override("font_color", UiTheme.GREEN)


func _validate_form() -> Dictionary:
	var address := _address_edit.text.strip_edges()
	if address == "":
		return {"field": "address", "hint": "Укажите адрес сервера."}
	if address.contains(" "):
		return {"field": "address", "hint": "Адрес без пробелов."}
	var port_text := _port_edit.text.strip_edges()
	var port := UiTexts.i(port_text, -1)
	if not port_text.is_valid_int() or port < 1 or port > 65535:
		return {"field": "port", "hint": "Порт: 1–65535 (по умолчанию 24500)."}
	var cleaned_name := _clean_name()
	var name_problem := _name_error(cleaned_name)
	if name_problem != "":
		return {"field": "name", "hint": name_problem}
	return {"field": "", "hint": "", "address": address, "port": port, "name": cleaned_name}


# --- Handlers ----------------------------------------------------------------

func _on_name_changed(_text: String) -> void:
	_validate_name_live()


func _on_show_password_toggled(pressed: bool) -> void:
	_password_edit.secret = not pressed


func _on_text_submitted(_text: String) -> void:
	_on_connect_pressed()


func _on_connect_pressed() -> void:
	if _busy:
		return
	var form := _validated_form()
	if form.is_empty():
		return
	_start_connect(form, "", false)


func _validated_form() -> Dictionary:
	var result := _validate_form()
	if UiTexts.s(result.get("field", "")) != "":
		_show_banner("Проверьте данные", UiTexts.s(result.get("hint", "")), UiTheme.ORANGE)
		match UiTexts.s(result.get("field", "")):
			"address":
				_address_edit.grab_focus()
			"port":
				_port_edit.grab_focus()
			"name":
				_name_edit.grab_focus()
		return {}
	var form := {
		"address": UiTexts.s(result.get("address", "")),
		"port": UiTexts.i(result.get("port", DEFAULT_PORT), DEFAULT_PORT),
		"player_name": UiTexts.s(result.get("name", "")),
	}
	return form


func _start_connect(form: Dictionary, admin_password: String, is_admin_login: bool) -> void:
	var address := UiTexts.s(form.get("address", ""))
	var port := UiTexts.i(form.get("port", DEFAULT_PORT), DEFAULT_PORT)
	var player_name := UiTexts.s(form.get("player_name", ""))
	var password := _password_edit.text
	# Persist only non-secret connection fields; passwords are never saved.
	Settings.set_value("last_address", address)
	Settings.set_value("last_port", port)
	Settings.set_value("player_name", player_name)
	_hide_banner()
	# Clear password fields right after handing them to the client.
	_password_edit.text = ""
	_admin_pass_edit = null
	_set_busy(true, "Подключение к серверу…")
	if client != null:
		if is_admin_login:
			client.connect_to_server(address, port, player_name, password, true, admin_password)
		else:
			client.connect_to_server(address, port, player_name, password, true)


func _on_admin_login_pressed() -> void:
	if _busy or ui == null or client == null:
		return
	var content := UiKit.vbox(10)
	content.add_child(UiKit.wrap_label(
		"Введите пароль администратора. Администратор становится владельцем лобби, может исключать игроков и запускать тестовые партии с 1–7 игроками.",
		14, UiTheme.CREAM
	))
	_admin_pass_edit = LineEdit.new()
	_admin_pass_edit.secret = true
	_admin_pass_edit.placeholder_text = "Пароль администратора"
	_admin_pass_edit.max_length = 128
	_admin_pass_edit.text_submitted.connect(_on_admin_password_submitted)
	content.add_child(_admin_pass_edit)
	ui.modal_custom("Вход администратора", content, [
		{"text": "Отмена", "variation": "", "value": "cancel", "role": "cancel"},
		{"text": "Войти", "variation": "PrimaryButton", "value": "login", "default": true},
	], Callable(self, "_on_admin_modal_result"), 460.0)
	if _admin_pass_edit != null:
		_admin_pass_edit.call_deferred("grab_focus")


func _on_admin_modal_result(value: Variant) -> void:
	if str(value) != "login":
		_admin_pass_edit = null
		return
	var admin_password := ""
	if _admin_pass_edit != null and is_instance_valid(_admin_pass_edit):
		admin_password = _admin_pass_edit.text
	_admin_pass_edit = null
	_submit_admin_password(admin_password)


func _on_admin_password_submitted(_text: String) -> void:
	var admin_password := ""
	if _admin_pass_edit != null and is_instance_valid(_admin_pass_edit):
		admin_password = _admin_pass_edit.text
	_admin_pass_edit = null
	if ui != null:
		ui.close_modal()
	_submit_admin_password(admin_password)


func _submit_admin_password(admin_password: String) -> void:
	if _busy or client == null:
		return
	if admin_password == "":
		_show_banner("Пароль администратора не введён", "Нажмите «Войти как админ» внизу экрана и введите пароль.", UiTheme.ORANGE)
		return
	var form := _validated_form()
	if form.is_empty():
		return
	_start_connect(form, admin_password, true)


func _on_back_pressed() -> void:
	if client != null:
		client.disconnect_from_server()
	_set_busy(false, "")
	if ui != null:
		ui.show_screen("menu")


# --- Visual state ------------------------------------------------------------

func _set_busy(busy: bool, status_text: String) -> void:
	_busy = busy
	if _connect_btn != null:
		_connect_btn.disabled = busy
	for field in [_address_edit, _port_edit, _name_edit, _password_edit]:
		if field != null:
			field.editable = not busy
			field.focus_mode = Control.FOCUS_NONE if busy else Control.FOCUS_ALL
	if _show_password_check != null:
		_show_password_check.disabled = busy
	if _admin_btn != null:
		_admin_btn.disabled = busy
	if _status_row != null:
		_status_row.visible = busy
		_status_label.text = status_text
		if _dot_tween != null:
			if busy:
				_dot_tween.play()
			else:
				_dot_tween.pause()
				_status_dot.modulate.a = 1.0


func _show_banner(title_text: String, hint_text: String, accent: Color) -> void:
	if _banner == null:
		return
	_banner.visible = true
	_banner.add_theme_stylebox_override("panel", UiTheme.flat_left_accent(Color(accent.r * 0.16, accent.g * 0.12, accent.b * 0.1, 0.92), accent, 6))
	_banner_title.text = title_text
	_banner_title.add_theme_color_override("font_color", UiTheme.CREAM)
	_banner_hint.text = hint_text
	_banner_hint.visible = hint_text != ""


func _hide_banner() -> void:
	if _banner != null:
		_banner.visible = false


func _show_error(code: String, message: String) -> void:
	var primary := UiTexts.error_message(code, message)
	var hint := UiTexts.join_error_hint(code)
	if hint == primary:
		hint = ""
	_show_banner(primary, hint, UiTheme.RED_BRIGHT)


func _focus_initial() -> void:
	_pending_focus = ""
	if _clean_name() == "" or _name_error(_clean_name()) != "":
		_name_edit.grab_focus()
	else:
		_connect_btn.grab_focus()


func _apply_pending_focus() -> void:
	if _pending_focus == "password":
		_password_edit.grab_focus()
		_pending_focus = ""
	elif _pending_focus == "name":
		_name_edit.grab_focus()
		_pending_focus = ""
