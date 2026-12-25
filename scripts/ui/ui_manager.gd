extends Control
## Root UI manager: owns the generated theme, screen host, toast host, modal
## host and the navigation between screens. Attached to the "UI" node created
## by Boot (scripts/app/app_manager.gd); talks to the sibling "Client".
##
## Preview mode (--ui-mock[=<screen>]): uses MockClient instead of the real
## ClientController and supports --ui-mock-pending, --ui-mock-state,
## --ui-mock-select, --ui-mock-exit and --ui-mock-shot=<path.png>.

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const UiTexts = preload("res://scripts/ui/ui_texts.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")
const ToastHost = preload("res://scripts/ui/toast_host.gd")
const ModalHost = preload("res://scripts/ui/modal_host.gd")
const SfxManager = preload("res://scripts/ui/sfx_manager.gd")
const CardCatalog = preload("res://scripts/game/core/card_catalog.gd")
const MockClient = preload("res://scripts/ui/mock/mock_client.gd")

const SCREEN_SCENES := {
	"menu": "res://scenes/client/main_menu.tscn",
	"connection": "res://scenes/client/connection.tscn",
	"lobby": "res://scenes/client/lobby.tscn",
	"table": "res://scenes/client/game_table.tscn",
	"result": "res://scenes/client/game_result.tscn",
}
const MOCK_SCREENS := ["menu", "connection", "lobby", "table", "pending", "result"]
const TOAST_TOP_OFFSET := 54.0
const MOCK_WARMUP_FRAMES := 12
const MOCK_SHOT_EXTRA_FRAMES := 4
const ATTACK_EFFECTS := ["battle_cry", "jujutsu"]
const MAX_BATCH_SFX := 3
const AUTO_UPDATE_DELAY := 1.2
const RELEASES_PAGE_URL := "https://github.com/DzoDZeN/samurai-sword-online/releases/latest"

var _client = null
var _mock_mode := false
var _screen_host: Control = null
var _toast_host: Control = null
var _modal_host: Control = null
var _sfx: Node = null
var _last_hover_id := 0
var _current_screen: Control = null
var _current_name: String = ""
var _leaving := false
var _args: Dictionary = {}
var _mock_screen: String = "menu"
var _mock_pending: String = ""
var _mock_state: String = ""
var _mock_select: String = ""
var _mock_shot_path: String = ""
var _mock_exit := false
var _mock_error_state := false
var _mock_shot_done := false
var _mock_quit_frame := -1
var _frames := 0
var _quitting := false
var _updater: Node = null
var _pending_update_info: Dictionary = {}
var _auto_update_scheduled := false
var _update_downloading := false
var _update_cancel_requested := false
var _update_progress_label: Label = null
var _update_progress_bar: ProgressBar = null


func _ready() -> void:
	name = "UI"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme = UiTheme.get_theme()

	_sfx = SfxManager.new()
	_sfx.name = "Sfx"
	add_child(_sfx)

	_screen_host = Control.new()
	_screen_host.name = "ScreenHost"
	_screen_host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_screen_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_screen_host)

	_toast_host = ToastHost.new()
	_toast_host.name = "ToastHost"
	_toast_host.z_index = 1100
	add_child(_toast_host)
	if _toast_host.has_method("set_top_offset"):
		_toast_host.call("set_top_offset", 12.0)

	_modal_host = ModalHost.new()
	_modal_host.name = "ModalHost"
	_modal_host.z_index = 1000
	add_child(_modal_host)

	_parse_args()
	_mock_mode = _args.has("ui-mock")
	if _mock_mode:
		_setup_mock()
	else:
		_setup_real()
	_start_initial_screen()


# =============================================================================
# Startup
# =============================================================================

func _parse_args() -> void:
	_args = {}
	for raw in OS.get_cmdline_args():
		_consume_arg(str(raw))
	for raw in OS.get_cmdline_user_args():
		_consume_arg(str(raw))


func _consume_arg(arg: String) -> void:
	if not arg.begins_with("--"):
		return
	var body := arg.substr(2)
	var key := body
	var value := ""
	var eq := body.find("=")
	if eq >= 0:
		key = body.substr(0, eq)
		value = body.substr(eq + 1)
	if key.begins_with("ui-mock"):
		_args[key] = value


func _setup_real() -> void:
	_client = get_node_or_null("../Client")
	if _client == null:
		push_error("UIManager: Client node not found next to UI.")
		return
	_connect_client_signals()
	_updater = get_node_or_null("../Updater")
	if _updater != null:
		_updater.connect("check_finished", Callable(self, "_on_update_check_finished"))
		_updater.connect("download_progress", Callable(self, "_on_update_download_progress"))
		_updater.connect("download_finished", Callable(self, "_on_update_download_finished"))


func _setup_mock() -> void:
	var mock := MockClient.new()
	mock.name = "MockClient"
	add_child(mock)
	_client = mock

	_mock_screen = UiTexts.s(_args.get("ui-mock", "")).strip_edges().to_lower()
	if _mock_screen == "":
		_mock_screen = "menu"
	if not MOCK_SCREENS.has(_mock_screen):
		push_warning("UIManager: unknown --ui-mock screen '%s', falling back to menu." % _mock_screen)
		_mock_screen = "menu"
	_mock_pending = UiTexts.s(_args.get("ui-mock-pending", "")).strip_edges().to_lower()
	_mock_state = UiTexts.s(_args.get("ui-mock-state", "")).strip_edges().to_lower()
	_mock_select = UiTexts.s(_args.get("ui-mock-select", "")).strip_edges()
	_mock_shot_path = UiTexts.s(_args.get("ui-mock-shot", "")).strip_edges()
	_mock_exit = _args.has("ui-mock-exit")
	_mock_error_state = _mock_state == "error"

	var prep_screen := _mock_screen
	var prep_pending := _mock_pending
	if prep_screen == "pending":
		prep_screen = "table"
		if prep_pending == "":
			prep_pending = "parry"
	if prep_screen == "table" and prep_pending == "" and _mock_state.begins_with("pending"):
		# Allow --ui-mock-state=pending_parry style shorthand.
		prep_screen = "pending"
		prep_pending = _mock_state.substr("pending_".length())
	_client.call("prepare", prep_screen, prep_pending, _mock_state)
	_connect_client_signals()


func _connect_client_signals() -> void:
	if _client == null:
		return
	_client.connect("connection_state_changed", Callable(self, "_on_connection_state_changed"))
	_client.connect("join_failed", Callable(self, "_on_join_failed"))
	_client.connect("lobby_changed", Callable(self, "_on_lobby_changed"))
	_client.connect("game_started", Callable(self, "_on_game_started"))
	_client.connect("game_updated", Callable(self, "_on_game_updated"))
	_client.connect("game_aborted", Callable(self, "_on_game_aborted"))
	_client.connect("game_finished", Callable(self, "_on_game_finished"))
	_client.connect("session_reset", Callable(self, "_on_session_reset"))
	_client.connect("disconnected", Callable(self, "_on_disconnected"))
	_client.connect("action_rejected", Callable(self, "_on_action_rejected"))
	_client.connect("notice", Callable(self, "_on_notice"))


func _start_initial_screen() -> void:
	if _mock_mode:
		var show_name := _mock_screen
		if show_name == "pending":
			show_name = "table"
		var mock_args := {"select_def": _mock_select, "mock_state": _mock_state}
		_show_screen(show_name, mock_args)
		if _mock_error_state:
			call_deferred("_apply_mock_error_state")
		return
	_show_screen("menu", {})
	_schedule_auto_update_check()


func _apply_mock_error_state() -> void:
	if _client != null and _client.has_method("emit_demo_error"):
		_client.call("emit_demo_error")


# =============================================================================
# Public API for screens
# =============================================================================

func show_screen(screen_name: String, args: Dictionary = {}) -> void:
	_show_screen(screen_name, args)


func toast(text: String, kind: String = "info", duration: float = 4.0) -> void:
	if _toast_host == null:
		return
	_toast_host.call("show_toast", text, kind, duration)


func modal_info(title_text: String, text: String, ok_text: String = "Понятно") -> void:
	if _modal_host == null:
		return
	_modal_host.call("open_info", title_text, text, ok_text)


func modal_confirm(
		title_text: String,
		text: String,
		confirm_text: String,
		on_confirm: Callable,
		cancel_text: String = "Отмена",
		danger: bool = true
) -> void:
	if _modal_host == null:
		return
	_modal_host.call("open_confirm", title_text, text, confirm_text, on_confirm, cancel_text, danger)


func modal_choice(title_text: String, text: String, options: Array, on_choose: Callable, cancel_text: String = "Отмена") -> void:
	if _modal_host == null:
		return
	_modal_host.call("open_choice", title_text, text, options, on_choose, cancel_text)


func modal_custom(title_text: String, content: Control, buttons: Array, on_button: Callable = Callable(), min_width: float = 560.0) -> void:
	if _modal_host == null:
		return
	_modal_host.call("open_custom", title_text, content, buttons, on_button, min_width)


func close_modal() -> void:
	if _modal_host != null and _modal_host.has_method("is_open") and bool(_modal_host.call("is_open")):
		_modal_host.call("close")


## Leaves the current session and returns to the main menu with an optional toast.
func leave_to_menu(message: String = "") -> void:
	_leaving = true
	close_modal()
	if _client != null and _client.has_method("leave_session"):
		_client.call("leave_session")
	_show_screen("menu", {})
	if message.strip_edges() != "":
		toast(message, "info", 3.5)


# =============================================================================
# Screen host
# =============================================================================

func _show_screen(screen_name: String, args: Dictionary = {}) -> void:
	var key := screen_name
	if not SCREEN_SCENES.has(key):
		push_warning("UIManager: unknown screen '%s'." % screen_name)
		return
	var path: String = str(SCREEN_SCENES[key])
	if not ResourceLoader.exists(path):
		push_error("UIManager: screen scene missing: " + path)
		return
	close_modal()
	# On the table the toast stack sits below the top bar; elsewhere at the very top.
	if _toast_host != null and _toast_host.has_method("set_top_offset"):
		_toast_host.call("set_top_offset", TOAST_TOP_OFFSET if key == "table" else 12.0)
	var old := _current_screen
	_current_screen = null
	if old != null and is_instance_valid(old):
		var old_parent := old.get_parent()
		if old_parent != null:
			old_parent.remove_child(old)
		old.queue_free()
	var packed := load(path) as PackedScene
	if packed == null:
		push_error("UIManager: failed to load screen scene: " + path)
		_current_name = ""
		return
	var node := packed.instantiate()
	if not (node is Control):
		push_error("UIManager: screen root is not a Control: " + path)
		if node != null:
			node.queue_free()
		_current_name = ""
		return
	var screen := node as Control
	screen.name = "Screen_" + key
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_screen_host.add_child(screen)
	_current_screen = screen
	_current_name = key
	_last_hover_id = 0
	if screen.has_method("setup"):
		screen.call("setup", self, _client, args)
	if screen.has_method("on_shown"):
		screen.call("on_shown")
	if key == "menu" and not _pending_update_info.is_empty() and not _update_downloading:
		var info := _pending_update_info
		_pending_update_info = {}
		call_deferred("_show_update_prompt", info)


# =============================================================================
# Client signal routing
# =============================================================================

func _on_connection_state_changed(state: String, message: String) -> void:
	if state == "connecting" or state == "joining" or state == "joined":
		_leaving = false
	var screen := _current_screen
	if screen != null and is_instance_valid(screen) and screen.has_method("on_connection_state"):
		screen.call("on_connection_state", state, message)


func _on_join_failed(code: String, message: String) -> void:
	_play_sfx("error")
	var screen := _current_screen
	if _current_name == "connection" and screen != null and is_instance_valid(screen) and screen.has_method("on_join_failed"):
		screen.call("on_join_failed", code, message)
		return
	_show_screen("connection", {"code": code, "message": message})


func _on_lobby_changed(lobby: Dictionary) -> void:
	var lobby_dict: Dictionary = lobby if typeof(lobby) == TYPE_DICTIONARY else {}
	var state := str(_client.session_state) if _client != null else ""
	var lobby_state := UiTexts.s(lobby_dict.get("state", ""))

	# Result screen stays open while the lobby is still in "finished" state
	# (rematch preparations update the lobby panel in place).
	if state == "finished" or lobby_state == "finished":
		if _current_name == "result":
			var result_screen := _current_screen
			if result_screen != null and is_instance_valid(result_screen) and result_screen.has_method("update_lobby"):
				result_screen.call("update_lobby", lobby_dict)
			return
		if _current_name == "lobby":
			var lobby_screen := _current_screen
			if lobby_screen != null and is_instance_valid(lobby_screen) and lobby_screen.has_method("update_lobby"):
				lobby_screen.call("update_lobby", lobby_dict)
				return
		_show_screen("result", {})
		return

	if state == "in_game":
		# Never leave the table while a match is running; game_started opens it.
		return

	if state == "none":
		return

	# Lobby / waiting room.
	if _current_name == "lobby":
		var screen := _current_screen
		if screen != null and is_instance_valid(screen) and screen.has_method("update_lobby"):
			screen.call("update_lobby", lobby_dict)
		return
	if _current_name == "connection":
		# Join accepted: a game_started signal follows for resumed matches.
		_show_screen("lobby", {"lobby": lobby_dict})
		return
	_show_screen("lobby", {"lobby": lobby_dict})


func _on_session_reset() -> void:
	_show_screen("lobby", {})


func _on_game_started() -> void:
	_show_screen("table", {})
	_play_sfx("gong")


func _on_game_updated(events: Array) -> void:
	_play_events_sfx(events)
	var screen := _current_screen
	if screen != null and is_instance_valid(screen) and screen.has_method("on_game_updated"):
		screen.call("on_game_updated", events)
		return
	var state := str(_client.session_state) if _client != null else ""
	if state == "in_game" and _current_name != "table" and _current_name != "result":
		_show_screen("table", {})


func _on_game_aborted(_reason: String, message: String) -> void:
	_play_sfx("error")
	var text := message.strip_edges()
	if text == "":
		text = "Партия прервана."
	toast("Партия прервана: " + text, "warn", 5.0)


func _on_game_finished(result: Dictionary) -> void:
	var won := false
	var my_id := _local_player_id()
	var players: Variant = result.get("players", [])
	if typeof(players) == TYPE_ARRAY:
		for raw in players:
			if typeof(raw) != TYPE_DICTIONARY:
				continue
			var entry: Dictionary = raw
			if UiTexts.i(entry.get("player_id", -2), -2) == my_id:
				won = UiTexts.b(entry.get("is_winner", false))
				break
	_play_sfx("victory" if won else "defeat")
	_show_screen("result", {"result": result})


func _on_disconnected(_reason: String, message: String) -> void:
	if _leaving:
		return
	_leaving = false
	_play_sfx("error")
	var text := message.strip_edges()
	if text == "":
		text = "Соединение с сервером потеряно."
	_show_screen("connection", {"message": text})


func _on_action_rejected(request_id: int, code: String, message: String) -> void:
	_play_sfx("error")
	toast(UiTexts.error_message(code, message), "warn", 4.0)
	var screen := _current_screen
	if screen != null and is_instance_valid(screen) and screen.has_method("on_action_rejected"):
		screen.call("on_action_rejected", request_id, code, message)


func _on_notice(text: String, kind: String) -> void:
	var toast_kind := kind
	if toast_kind != "info" and toast_kind != "success" and toast_kind != "warn" and toast_kind != "error":
		toast_kind = "info"
	toast(text, toast_kind, 4.0)


# =============================================================================
# In-game updates (GitHub Releases)
# =============================================================================

## Called by the main menu "Проверить обновления" button.
func check_for_updates_manual() -> void:
	if _updater == null:
		toast("Проверка обновлений доступна только в установленной версии игры.", "info")
		return
	if _update_downloading:
		return
	_updater.call("request_check", true)


func _schedule_auto_update_check() -> void:
	if _updater == null or _auto_update_scheduled:
		return
	if not bool(_updater.call("is_supported")):
		return
	_auto_update_scheduled = true
	var timer := get_tree().create_timer(AUTO_UPDATE_DELAY)
	timer.timeout.connect(_on_auto_update_timer)


func _on_auto_update_timer() -> void:
	if _updater == null or _update_downloading:
		return
	_updater.call("request_check", false)


func _on_update_check_finished(status: String, info: Dictionary, manual: bool) -> void:
	match status:
		"busy":
			if manual:
				toast("Проверка обновлений уже идёт.", "info")
		"unsupported":
			if manual:
				toast("Проверка обновлений доступна только в установленной версии игры.", "info")
		"error":
			if manual:
				var msg := UiTexts.s(info.get("error", ""))
				if msg == "":
					msg = "Не удалось проверить обновления."
				toast(msg, "warn")
		"up_to_date":
			if manual:
				toast("Установлена последняя версия.", "info")
		"available":
			if not manual and _current_name != "menu":
				_pending_update_info = info.duplicate()
				return
			_show_update_prompt(info)


func _show_update_prompt(info: Dictionary) -> void:
	_pending_update_info = info.duplicate()
	var latest := UiTexts.s(info.get("latest_version", "?"), "?")
	var current := UiTexts.s(info.get("current_version", ""), "")
	var text := "Доступна версия %s (у вас %s)." % [latest, current]
	var size_bytes := UiTexts.i(info.get("asset_size", 0))
	if size_bytes > 0:
		text += " Размер: %.0f МБ." % (float(size_bytes) / 1048576.0)
	var content := UiKit.vbox(10)
	content.add_child(UiKit.wrap_label(text, 16, UiTheme.CREAM))
	content.add_child(UiKit.wrap_label("Игра скачает обновление, перезапустится и продолжит работу.", 13, UiTheme.CREAM_DIM))
	modal_custom("Доступно обновление", content, [
		{"text": "Позже", "variation": "", "value": "later", "role": "cancel"},
		{"text": "Обновить", "variation": "PrimaryButton", "value": "update", "default": true},
	], Callable(self, "_on_update_prompt_result"), 500.0)


func _on_update_prompt_result(value: Variant) -> void:
	if str(value) != "update":
		_pending_update_info = {}
		return
	var info := _pending_update_info
	if info.is_empty() or _updater == null:
		return
	if UiTexts.s(info.get("download_url", "")) == "":
		_show_update_error("В релизе нет файла обновления.")
		return
	_update_downloading = true
	_update_cancel_requested = false
	_open_update_progress()
	_updater.call("request_download", info)


func _open_update_progress() -> void:
	var content := UiKit.vbox(10)
	_update_progress_label = UiKit.wrap_label("Загрузка обновления… 0%", 15, UiTheme.CREAM)
	content.add_child(_update_progress_label)
	_update_progress_bar = ProgressBar.new()
	_update_progress_bar.min_value = 0.0
	_update_progress_bar.max_value = 100.0
	_update_progress_bar.value = 0.0
	_update_progress_bar.show_percentage = false
	_update_progress_bar.custom_minimum_size = Vector2(0, 18)
	_update_progress_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_update_progress_bar.add_theme_stylebox_override("background", UiTheme.flat(UiTheme.PANEL_BG, UiTheme.PANEL_BORDER, 1, 8))
	_update_progress_bar.add_theme_stylebox_override("fill", UiTheme.flat(UiTheme.GOLD, UiTheme.GOLD_LIGHT, 0, 8))
	content.add_child(_update_progress_bar)
	modal_custom("Обновление игры", content, [
		{"text": "Отмена", "variation": "", "value": "cancel_update", "role": "cancel"},
	], Callable(self, "_on_update_progress_result"), 500.0)


func _on_update_progress_result(value: Variant) -> void:
	if str(value) != "cancel_update" or not _update_downloading:
		return
	_update_cancel_requested = true
	_update_progress_label = null
	_update_progress_bar = null
	if _updater != null:
		_updater.call("cancel_download")


func _on_update_download_progress(received: int, total: int) -> void:
	if not _update_downloading:
		return
	var pct := 0.0
	if total > 0:
		pct = clampf(float(received) * 100.0 / float(total), 0.0, 100.0)
	if _update_progress_bar != null and is_instance_valid(_update_progress_bar):
		_update_progress_bar.value = pct
	if _update_progress_label != null and is_instance_valid(_update_progress_label):
		_update_progress_label.text = "Загрузка обновления… %d%%" % int(round(pct))


func _on_update_download_finished(ok: bool, message: String) -> void:
	if not _update_downloading:
		return
	_update_downloading = false
	var canceled := _update_cancel_requested
	_update_cancel_requested = false
	_update_progress_label = null
	_update_progress_bar = null
	if not ok:
		if canceled:
			toast("Обновление отменено.", "info")
			return
		close_modal()
		_show_update_error(message if message != "" else "Не удалось скачать обновление.")
		return
	close_modal()
	toast("Установка обновления…", "info", 2.0)
	await get_tree().create_timer(0.6).timeout
	if _updater == null:
		return
	var err := UiTexts.s(_updater.call("apply_downloaded_update"))
	if err != "":
		_show_update_error(err)
		return
	get_tree().quit()


func _show_update_error(message: String) -> void:
	var text := message.strip_edges()
	if text == "":
		text = "Не удалось установить обновление."
	var content := UiKit.vbox(10)
	content.add_child(UiKit.wrap_label(text, 15, UiTheme.CREAM))
	content.add_child(UiKit.wrap_label("Можно скачать новую версию вручную на странице релиза.", 13, UiTheme.CREAM_DIM))
	modal_custom("Обновление не установлено", content, [
		{"text": "Закрыть", "variation": "", "value": "close", "role": "cancel"},
		{"text": "Открыть страницу", "variation": "PrimaryButton", "value": "open", "default": true},
	], Callable(self, "_on_update_error_result"), 520.0)


func _on_update_error_result(value: Variant) -> void:
	if str(value) == "open":
		OS.shell_open(RELEASES_PAGE_URL)


# =============================================================================
# Sound effects
# =============================================================================

func _input(event: InputEvent) -> void:
	if _sfx == null:
		return
	var vp := get_viewport()
	if vp == null:
		return
	if event is InputEventMouseMotion:
		var hovered := vp.gui_get_hovered_control()
		if hovered != null and hovered is BaseButton and not (hovered as BaseButton).disabled:
			var id := hovered.get_instance_id()
			if id != _last_hover_id:
				_last_hover_id = id
				_sfx.call("play", "ui_hover", 0.0, 1.0, 60)
		else:
			_last_hover_id = 0
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			var hovered := vp.gui_get_hovered_control()
			if hovered != null:
				var disabled := hovered is BaseButton and (hovered as BaseButton).disabled
				if not disabled:
					_sfx.call("play", "ui_click", 0.0, 1.0, 35, 0.03)


func _play_sfx(snd_name: String, volume_db: float = 0.0, pitch: float = 1.0, min_interval_ms: int = 80) -> void:
	if _sfx == null:
		return
	_sfx.call("play", snd_name, volume_db, pitch, min_interval_ms)


## Plays a single sound immediately (no repeat throttling). Used by the settings
## dialog to preview the chosen effects volume.
func play_ui_sound(snd_name: String, volume_db: float = 0.0) -> void:
	if _sfx == null:
		return
	_sfx.call("play", snd_name, volume_db, 1.0, 0)


func _local_player_id() -> int:
	if _client == null:
		return -1
	var raw: Variant = _client.get("player_id")
	return UiTexts.i(raw, -1)


## Maps public game events to sound effects. At most MAX_BATCH_SFX distinct
## sounds are played per update batch to avoid audio clutter.
func _play_events_sfx(events: Array) -> void:
	if _sfx == null or events.is_empty():
		return
	var my_id := _local_player_id()
	var picked: Array = []
	var seen: Dictionary = {}
	for raw in events:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var e: Dictionary = raw
		var ev_type := UiTexts.s(e.get("type", ""))
		var snd := ""
		var vol := 0.0
		var min_ms := 70
		match ev_type:
			"card_played":
				var card: Dictionary = {}
				var card_raw: Variant = e.get("card", null)
				if typeof(card_raw) == TYPE_DICTIONARY:
					card = card_raw
				var def_id := UiTexts.s(card.get("def", ""))
				var cat := CardCatalog.get_card(def_id)
				var ctype := UiTexts.s(cat.get("type", ""))
				var effect := UiTexts.s(cat.get("effect", ""))
				if ctype == "weapon" or ATTACK_EFFECTS.has(effect):
					snd = "sword_slash"
				else:
					snd = "card_play"
				min_ms = 120
			"parry_played":
				snd = "parry_clang"
				min_ms = 150
			"attack_resolved":
				if UiTexts.b(e.get("parried", false)):
					snd = "parry_clang"
					min_ms = 150
				elif UiTexts.i(e.get("wounds", 0)) > 0 or UiTexts.i(e.get("rp_lost", 0)) > 0:
					snd = "wound"
					min_ms = 150
				else:
					snd = "sword_slash"
					min_ms = 130
			"wounds_dealt":
				if UiTexts.s(e.get("source_type", "")) != "weapon":
					snd = "wound"
					min_ms = 150
			"recovered", "healed":
				snd = "heal"
				min_ms = 180
			"card_drawn", "card_taken_from_discard", "diversion":
				snd = "card_draw"
				min_ms = 140
			"card_discarded":
				var reason := UiTexts.s(e.get("reason", ""))
				if reason != "parry" and reason != "weapon_parry":
					snd = "card_draw"
					vol = -4.0
					min_ms = 130
			"honor_transferred", "honor_lost":
				snd = "honor"
				min_ms = 200
			"turn_started":
				if my_id > 0 and UiTexts.i(e.get("player_id", -1), -1) == my_id:
					snd = "turn"
					min_ms = 250
			"resilience_discarded":
				snd = "wound"
				vol = -6.0
				min_ms = 180
			"deck_reshuffled":
				snd = "card_draw"
				vol = -5.0
				min_ms = 180
		if snd == "" or seen.has(snd):
			continue
		seen[snd] = true
		picked.append({"sound": snd, "vol": vol, "min_ms": min_ms})
	while picked.size() > MAX_BATCH_SFX:
		picked.pop_front()
	for item in picked:
		var entry: Dictionary = item
		_sfx.call("play", str(entry["sound"]), float(entry["vol"]), 1.0, int(entry["min_ms"]), 0.04)


# =============================================================================
# Mock preview support (auto-exit / screenshot)
# =============================================================================

func _process(_delta: float) -> void:
	if not _mock_mode or _quitting:
		return
	_frames += 1
	if _frames < MOCK_WARMUP_FRAMES:
		return
	if _mock_shot_path != "" and not _mock_shot_done:
		_mock_shot_done = true
		_capture_shot()
		_mock_quit_frame = _frames + MOCK_SHOT_EXTRA_FRAMES
		return
	if DisplayServer.get_name() == "headless":
		_quit_mock(0)
		return
	if _mock_quit_frame > 0 and _frames >= _mock_quit_frame:
		_quit_mock(0)
		return
	if _mock_exit:
		_quit_mock(0)


func _capture_shot() -> void:
	var abs_path := _mock_shot_path
	if not abs_path.is_absolute_path():
		abs_path = ProjectSettings.globalize_path("res://").path_join(abs_path)
	abs_path = abs_path.simplify_path()
	var dir := abs_path.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var image: Image = null
	var vp := get_viewport()
	if vp != null:
		var tex := vp.get_texture()
		if tex != null:
			image = tex.get_image()
	if image == null or image.is_empty():
		print("UI_MOCK_SHOT_FAILED: %s (no viewport image; use a windowed run, not --headless)" % abs_path)
		return
	var err := image.save_png(abs_path)
	if err != OK:
		print("UI_MOCK_SHOT_FAILED: %s (save error %d)" % [abs_path, err])
		return
	print("UI_MOCK_SHOT_SAVED: " + abs_path)


func _quit_mock(code: int) -> void:
	if _quitting:
		return
	_quitting = true
	if _mock_shot_path != "" and not _mock_shot_done:
		_mock_shot_done = true
		_capture_shot()
	get_tree().quit(code)
