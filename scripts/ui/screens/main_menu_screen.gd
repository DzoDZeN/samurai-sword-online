extends Control
## Main menu: title, original emblem, navigation buttons, settings and rules dialogs.
## No class_name: attached to scenes/client/main_menu.tscn.

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const UiTexts = preload("res://scripts/ui/ui_texts.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")
const Backdrop = preload("res://scripts/ui/components/backdrop.gd")
const SettingsDialog = preload("res://scripts/ui/components/settings_dialog.gd")
const ReferenceContent = preload("res://scripts/ui/components/reference_content.gd")

const RULES_TEXT := """Цель — больше всех очков чести (Победа Чести) или остаться последним со стойкостью больше нуля (Победа Мастера Меча). Играют 3–7 человек.

Роли: Сёгун (открыт), Самураи, Ниндзя, Ронин. Сёгун и Самураи — одна команда, Ниндзя — вторая, Ронин играет за себя. Роли раскрываются в конце партии. Первым ходит Сёгун, далее — по часовой стрелке.

Ход: Восстановление (при 0 стойкости — до значения персонажа) → Добор 2 карт → Игра карт → Сброс лишних карт до 7 в руке.
• Оружие (красный угол): атака другого игрока, не более 1 за ход. Сложность — число мест между вами (беззащитные не считаются) плюс «Броня» цели. Цель может ответить «Парированием».
• Действия (жёлтый угол): эффект сразу, затем карта в сброс.
• Свойства (синий угол): остаются перед игроком и действуют постоянно.

Беззащитный (0 стойкости или пустая рука): нельзя атаковать Оружием, «Боевым кличем» и «Дзюдзюцу»; не считается при подсчёте сложности.
Обескровленный (0 стойкости) побеждён: отдаёт победителю 1 честь и восстанавливает стойкость в начале своего хода.
Конец колоды: сброс перемешивается в новую колоду, каждый игрок теряет 1 честь.
Партия сразу заканчивается, если у кого-то 0 чести (Победа Чести) или стойкость больше нуля осталась только у одного (Победа Мастера Меча).
В конце партии честь умножается на множитель роли, бонус «Даймё» прибавляется без умножения (см. «Персонажи и множители»).
Победа над союзником — штраф команде −3 (Смертельный удар)."""

var ui = null
var client = null
var _settings_dialog: Control = null
var _emblem: TextureRect = null
var _play_button: Button = null
var _mock_state: String = ""


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()


func setup(ui_ref: Variant, client_ref: Variant, args: Dictionary = {}) -> void:
	ui = ui_ref
	client = client_ref
	_mock_state = UiTexts.s(args.get("mock_state", "")).strip_edges().to_lower()


func on_shown() -> void:
	# Preview helper: --ui-mock=menu --ui-mock-state=rules|reference|settings opens the dialog.
	if _mock_state == "rules":
		call_deferred("_on_rules_pressed")
	elif _mock_state == "reference" or _mock_state == "characters":
		call_deferred("_on_reference_pressed")
	elif _mock_state == "settings":
		call_deferred("_on_settings_pressed")


func _build() -> void:
	var backdrop := Backdrop.new()
	backdrop.glow_center = Vector2(0.755, 0.44)
	backdrop.glow_radius = 330.0
	add_child(backdrop)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 68)
	margin.add_theme_constant_override("margin_right", 56)
	margin.add_theme_constant_override("margin_top", 34)
	margin.add_theme_constant_override("margin_bottom", 22)
	add_child(margin)

	var columns := UiKit.hbox(20)
	columns.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(columns)

	# --- Left column: title, tagline, buttons, footer ---
	var left := UiKit.vbox(0)
	left.custom_minimum_size.x = 600
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	columns.add_child(left)

	var overline := UiKit.label("ОНЛАЙН-ВЕРСИЯ НАСТОЛЬНОЙ ИГРЫ", 13, UiTheme.GOLD, true)
	left.add_child(overline)
	left.add_child(UiKit.spacer(false, false, Vector2(0, 8)))

	var title_samurai := UiKit.title("SAMURAI", 86, UiTheme.GOLD_LIGHT)
	left.add_child(title_samurai)

	var sword_row := UiKit.hbox(16)
	var title_sword := UiKit.title("SWORD", 86, UiTheme.CREAM)
	sword_row.add_child(title_sword)
	var online_box := UiKit.vbox(2)
	online_box.size_flags_vertical = Control.SIZE_SHRINK_END
	var online_lbl := UiKit.title("ONLINE", 30, UiTheme.RED_BRIGHT)
	online_box.add_child(online_lbl)
	var red_bar := ColorRect.new()
	red_bar.color = UiTheme.RED
	red_bar.custom_minimum_size = Vector2(148, 4)
	red_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	online_box.add_child(red_bar)
	sword_row.add_child(online_box)
	left.add_child(sword_row)

	left.add_child(UiKit.spacer(false, false, Vector2(0, 6)))
	var divider_box := UiKit.hbox(0)
	divider_box.add_child(UiKit.ornament_divider(430.0))
	left.add_child(divider_box)
	left.add_child(UiKit.spacer(false, false, Vector2(0, 22)))

	var buttons := UiKit.vbox(9)
	buttons.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_play_button = UiKit.button("Играть", "NavButton", 340.0, 52.0)
	_play_button.add_theme_stylebox_override("normal", UiTheme.flat(Color(0.48, 0.13, 0.10, 0.94), UiTheme.GOLD, 2, 10, 26, 10))
	_play_button.add_theme_stylebox_override("hover", UiTheme.flat(UiTheme.RED, UiTheme.GOLD_LIGHT, 2, 10, 26, 10))
	_play_button.add_theme_stylebox_override("pressed", UiTheme.flat(UiTheme.RED_DARK, UiTheme.GOLD, 2, 10, 26, 10))
	_play_button.pressed.connect(_on_play_pressed)
	buttons.add_child(_play_button)
	var settings_btn := UiKit.button("Настройки", "NavButton", 340.0, 48.0)
	settings_btn.pressed.connect(_on_settings_pressed)
	buttons.add_child(settings_btn)
	var rules_btn := UiKit.button("Правила игры", "NavButton", 340.0, 48.0)
	rules_btn.pressed.connect(_on_rules_pressed)
	buttons.add_child(rules_btn)
	var reference_btn := UiKit.button("Персонажи и множители", "NavButton", 340.0, 48.0)
	reference_btn.pressed.connect(_on_reference_pressed)
	buttons.add_child(reference_btn)
	var quit_btn := UiKit.button("Выход", "NavButton", 340.0, 48.0)
	quit_btn.add_theme_stylebox_override("normal", UiTheme.flat(Color(0.09, 0.07, 0.06, 0.82), Color(0.85, 0.66, 0.29, 0.3), 1, 10, 26, 10))
	quit_btn.add_theme_stylebox_override("hover", UiTheme.flat(Color(0.3, 0.1, 0.09, 0.94), UiTheme.RED_BRIGHT, 2, 10, 26, 10))
	quit_btn.pressed.connect(_on_quit_pressed)
	buttons.add_child(quit_btn)
	left.add_child(buttons)

	left.add_child(UiKit.spacer(true, true))

	var footer := UiKit.hbox(10)
	var version_text := UiTexts.s(ProjectSettings.get_setting("application/config/version", "0.0.0"), "0.0.0")
	var version_lbl := UiKit.label("Версия %s" % version_text, 13, UiTheme.GOLD, true)
	version_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	footer.add_child(version_lbl)
	var updates_btn := UiKit.button("Проверить обновления", "GhostButton", 0.0, 0.0)
	updates_btn.pressed.connect(_on_check_updates_pressed)
	footer.add_child(updates_btn)
	left.add_child(footer)

	# --- Right column: emblem ---
	var right := CenterContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	columns.add_child(right)
	var emblem_holder := Control.new()
	emblem_holder.custom_minimum_size = Vector2(470, 470)
	emblem_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.add_child(emblem_holder)
	_emblem = TextureRect.new()
	_emblem.texture = UiTheme.texture("res://assets/ui/emblem.svg")
	_emblem.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_emblem.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_emblem.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_emblem.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_emblem.offset_left = -20
	_emblem.offset_top = -20
	_emblem.offset_right = 20
	_emblem.offset_bottom = 20
	emblem_holder.add_child(_emblem)

	# Settings overlay (hidden until requested).
	_settings_dialog = SettingsDialog.new()
	_settings_dialog.name = "SettingsDialog"
	_settings_dialog.connect("preview_requested", _on_settings_preview)
	add_child(_settings_dialog)


func _on_settings_preview(snd_name: String) -> void:
	if ui != null and ui.has_method("play_ui_sound"):
		ui.call("play_ui_sound", snd_name)


func _on_play_pressed() -> void:
	if ui != null:
		ui.show_screen("connection")


func _on_settings_pressed() -> void:
	if _settings_dialog != null:
		_settings_dialog.call("open")


func _on_rules_pressed() -> void:
	if ui != null:
		ui.modal_info("Правила игры", RULES_TEXT, "Понятно")


func _on_reference_pressed() -> void:
	if ui == null or not ui.has_method("modal_custom"):
		return
	ui.call("modal_custom", "Персонажи и множители", ReferenceContent.build(), [
		{"text": "Понятно", "variation": "PrimaryButton", "value": "ok", "role": "cancel", "default": true},
	], Callable(), 860.0)


func _on_check_updates_pressed() -> void:
	if ui != null and ui.has_method("check_for_updates_manual"):
		ui.call("check_for_updates_manual")


func _on_quit_pressed() -> void:
	get_tree().quit()
