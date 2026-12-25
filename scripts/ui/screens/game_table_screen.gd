extends Control
## Game table screen: top bar (turn, active player, phase, piles, connection, menu),
## opponent seats, felt with deck/discard piles and pending prompt, public event log,
## own seat, hand and action buttons (end turn, Nobunaga ability, cancel).
## Reads state only through the Client contract (replica view/events) and calls
## Client command methods. All rules-sensitive target checks are advisory:
## the authoritative server re-validates every action and rejects with a toast.
## No class_name: attached to scenes/client/game_table.tscn.

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const UiTexts = preload("res://scripts/ui/ui_texts.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")
const Backdrop = preload("res://scripts/ui/components/backdrop.gd")
const PlayerSeat = preload("res://scripts/ui/components/player_seat.gd")
const PendingPrompt = preload("res://scripts/ui/components/pending_prompt.gd")
const HandView = preload("res://scripts/ui/components/hand_view.gd")
const GameView = preload("res://scripts/ui/game_view.gd")
const EventFormatter = preload("res://scripts/ui/event_formatter.gd")
const SettingsDialog = preload("res://scripts/ui/components/settings_dialog.gd")
const RulesText = preload("res://scripts/ui/components/rules_text.gd")
const ReferenceContent = preload("res://scripts/ui/components/reference_content.gd")

const LOG_LIMIT := 40
const HAND_LIMIT := 7
# Card-play fly overlay and floating event effects (decorative only, never blocks input).
const PLAY_ANIM_CARD_SIZE := Vector2(78, 112)
const PLAY_ANIM_FLY_IN := 0.24
const PLAY_ANIM_HOLD := 0.12
const PLAY_ANIM_FLY_OUT := 0.26
const PLAY_ANIM_STAGGER := 0.07
const PLAY_ANIM_MAX := 4
const PLAY_ANIM_EVENTS := ["card_played", "parry_played"]
const FX_FLOAT_OFFSET := 0.26
const FX_FLOAT_RISE := 44.0
const FX_FLOAT_DURATION := 0.95
const FX_FLOAT_MAX := 8
const FX_FLASH_DURATION := 0.5
const FX_CHILD_LIMIT := 48
const MODE_IDLE := "idle"
const MODE_TARGET := "target"
const MODE_PENDING_CARD := "pending_card"
const NO_TARGET_DEFS := ["battle_cry", "jujutsu", "tea_ceremony", "daimyo"]
const SELF_PROPERTY_DEFS := ["armor", "focus", "fast_draw"]
const TARGET_ACTION_DEFS := ["breathing", "diversion", "geisha", "bushido"]

var ui = null
var client = null

# --- Nodes -------------------------------------------------------------------
var _built := false
var _top_turn: Label = null
var _top_active: Label = null
var _top_phase_holder: HBoxContainer = null
var _top_deck: Label = null
var _top_discard: Label = null
var _top_conn_dot: ColorRect = null
var _top_conn_label: Label = null
var _admin_btn: Button = null
var _opponents_box: HBoxContainer = null
var _own_seat: PlayerSeat = null
var _own_title: Label = null
var _hand: HandView = null
var _end_btn: Button = null
var _ability_btn: Button = null
var _cancel_btn: Button = null
var _hint_label: Label = null
var _deck_title: Label = null
var _deck_count_label: Label = null
var _discard_title: Label = null
var _discard_card: PanelContainer = null
var _discard_back: TextureRect = null
var _discard_art: TextureRect = null
var _discard_name: Label = null
var _center_box: VBoxContainer = null
var _log_box: VBoxContainer = null
var _log_scroll: ScrollContainer = null
var _log_empty: Label = null
var _settings_dialog: Control = null
var _fx_layer: Control = null

# --- Latest state snapshot ---------------------------------------------------
var _replica: Variant = null
var _view: Dictionary = {}
var _players: Array = []
var _you: Dictionary = {}
var _my_id: int = -1
var _active_id: int = -1
var _turn_number: int = 0
var _phase: String = ""
var _deck_count: int = 0
var _discard: Array = []
var _status: String = ""
var _revision: int = 0
var _pending: Dictionary = {}
var _hand_refs: Array = []
var _names: Dictionary = {}

# --- Interaction state -------------------------------------------------------
var _mode: String = MODE_IDLE
var _selected_uid: int = -1
var _pending_decision: String = ""
var _last_pending_sig: String = ""
var _responded_sig: String = ""
var _lock: bool = false
var _lock_revision: int = -1
var _scroll_log_pending: bool = false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()


func setup(ui_ref: Variant, client_ref: Variant, args: Dictionary = {}) -> void:
	ui = ui_ref
	client = client_ref
	refresh_all()
	# Preview helper (used by --ui-mock=table --ui-mock-select=<card_def>).
	var select_def := UiTexts.s(args.get("select_def", ""))
	if select_def != "" and _is_my_play_phase() and _card_playable_in_play(select_def):
		for ref in _hand_refs:
			if typeof(ref) == TYPE_DICTIONARY and UiTexts.s(ref.get("def", "")) == select_def:
				_begin_target(UiTexts.i(ref.get("uid", -1), -1))
				break


func on_game_updated(events: Array) -> void:
	_play_card_animations(events)
	_play_event_fx(events)
	refresh_all()


## Spawns short non-blocking fly animations for card_played / parry_played events.
## Purely decorative: the real state update happens in refresh_all() right after.
func _play_card_animations(events: Array) -> void:
	if events.is_empty() or _fx_layer == null or not is_visible_in_tree():
		return
	if _fx_layer.get_child_count() >= FX_CHILD_LIMIT:
		return
	var queued := 0
	for raw in events:
		if queued >= PLAY_ANIM_MAX:
			break
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var ev: Dictionary = raw
		var ev_type := UiTexts.s(ev.get("type", ""))
		if not PLAY_ANIM_EVENTS.has(ev_type):
			continue
		var card_raw: Variant = ev.get("card", null)
		if typeof(card_raw) != TYPE_DICTIONARY:
			continue
		var def_id := UiTexts.s((card_raw as Dictionary).get("def", ""))
		if def_id == "":
			continue
		var actor_id := UiTexts.i(ev.get("player_id", -1), -1)
		var target_id := UiTexts.i(ev.get("target_id", -1), -1) if ev_type == "card_played" else -1
		var accent := UiTheme.GOLD_LIGHT if ev_type == "parry_played" else Color.TRANSPARENT
		_spawn_play_card_anim(def_id, actor_id, accent, queued, target_id)
		queued += 1


func _spawn_play_card_anim(def_id: String, actor_id: int, accent: Color, order: int, target_id: int = -1) -> void:
	var card := _make_play_anim_card(def_id, accent)
	var origin_global := _actor_anchor_global(actor_id)
	var center_global := _focus_anchor_global()
	var card_type := UiTexts.card_type(def_id)
	var self_property := target_id == actor_id and card_type == "property"
	var focus_global := center_global
	var end_global := _discard_card.get_global_rect().get_center() if _discard_card != null else center_global
	if self_property:
		# Properties stay in front of the owner: arc out and settle back on the seat.
		focus_global = origin_global.lerp(center_global, 0.55)
		end_global = origin_global
	elif target_id >= 0 and target_id != actor_id:
		var target_rect := _seat_rect_global(target_id)
		if target_rect.size.x > 0.0:
			focus_global = target_rect.get_center()
	var screen_origin := get_global_rect().position
	var half := PLAY_ANIM_CARD_SIZE * 0.5
	card.position = origin_global - screen_origin - half
	card.scale = Vector2(0.55, 0.55)
	card.modulate = Color(1, 1, 1, 0)
	_fx_layer.add_child(card)

	var focus_pos := focus_global - screen_origin - half
	var end_pos := end_global - screen_origin - half
	var tilt := deg_to_rad(-4.0 if order % 2 == 0 else 4.0)
	var delay := float(order) * PLAY_ANIM_STAGGER
	var tween := card.create_tween()
	if delay > 0.0:
		tween.tween_interval(delay)
	tween.tween_property(card, "position", focus_pos, PLAY_ANIM_FLY_IN).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(card, "scale", Vector2.ONE, PLAY_ANIM_FLY_IN).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(card, "rotation", tilt, PLAY_ANIM_FLY_IN)
	tween.parallel().tween_property(card, "modulate:a", 1.0, PLAY_ANIM_FLY_IN * 0.6)
	tween.tween_interval(PLAY_ANIM_HOLD)
	tween.tween_property(card, "scale", Vector2(1.07, 1.07), PLAY_ANIM_HOLD * 0.5)
	tween.tween_property(card, "scale", Vector2.ONE, PLAY_ANIM_HOLD * 0.5)
	tween.tween_property(card, "position", end_pos, PLAY_ANIM_FLY_OUT).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tween.parallel().tween_property(card, "scale", Vector2(0.5, 0.5), PLAY_ANIM_FLY_OUT).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tween.parallel().tween_property(card, "rotation", 0.0, PLAY_ANIM_FLY_OUT)
	tween.parallel().tween_property(card, "modulate:a", 0.0, PLAY_ANIM_FLY_OUT).set_delay(PLAY_ANIM_FLY_OUT * 0.45)
	tween.tween_callback(card.queue_free)

	var land_delay := delay + PLAY_ANIM_FLY_IN + PLAY_ANIM_HOLD + PLAY_ANIM_FLY_OUT * 0.75
	if self_property:
		_spawn_seat_flash(actor_id, UiTheme.type_color("property"), land_delay - PLAY_ANIM_FLY_OUT * 0.5)
	elif _discard_card != null:
		var pulse_color := accent if accent.a > 0.0 else UiTheme.type_color(card_type)
		_spawn_rect_flash(_discard_card.get_global_rect(), pulse_color, land_delay, 0.35)


## Spawns floating impact labels and seat flashes (damage, healing, Honor, parry).
func _play_event_fx(events: Array) -> void:
	if events.is_empty() or _fx_layer == null or not is_visible_in_tree():
		return
	if _fx_layer.get_child_count() >= FX_CHILD_LIMIT:
		return
	var order := 0
	var stacks: Dictionary = {}
	for raw in events:
		if order >= FX_FLOAT_MAX:
			break
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var ev: Dictionary = raw
		var ev_type := UiTexts.s(ev.get("type", ""))
		match ev_type:
			"attack_resolved":
				var target_id := UiTexts.i(ev.get("target_id", -1), -1)
				if target_id < 0:
					continue
				if UiTexts.b(ev.get("parried", false)):
					_spawn_float_text("Парировано", UiTheme.GOLD_LIGHT, _actor_anchor_global(target_id), order, stacks, target_id)
				else:
					var lost := UiTexts.i(ev.get("rp_lost", 0))
					if lost > 0:
						_spawn_float_text("Стойкость −%d" % lost, UiTheme.RED_BRIGHT, _actor_anchor_global(target_id), order, stacks, target_id)
						_spawn_seat_flash(target_id, UiTheme.RED_BRIGHT, FX_FLOAT_OFFSET)
				order += 1
			"wounds_dealt":
				if UiTexts.s(ev.get("source_type", "")) == "weapon":
					continue
				var target_id := UiTexts.i(ev.get("target_id", -1), -1)
				if target_id < 0:
					continue
				_spawn_float_text("Стойкость −1", UiTheme.RED_BRIGHT, _actor_anchor_global(target_id), order, stacks, target_id)
				_spawn_seat_flash(target_id, UiTheme.RED_BRIGHT, FX_FLOAT_OFFSET)
				order += 1
			"healed", "recovered":
				var healed := UiTexts.i(ev.get("amount", 0))
				var player_id := UiTexts.i(ev.get("player_id", -1), -1)
				if healed <= 0 or player_id < 0:
					continue
				_spawn_float_text("Стойкость +%d" % healed, UiTheme.GREEN, _actor_anchor_global(player_id), order, stacks, player_id)
				_spawn_seat_flash(player_id, UiTheme.GREEN, FX_FLOAT_OFFSET)
				order += 1
			"honor_transferred":
				var to_id := UiTexts.i(ev.get("to_id", -1), -1)
				var amount := UiTexts.i(ev.get("amount", 0))
				if to_id < 0 or amount <= 0:
					continue
				_spawn_float_text("Честь +%d" % amount, UiTheme.GOLD_LIGHT, _actor_anchor_global(to_id), order, stacks, to_id)
				_spawn_seat_flash(to_id, UiTheme.GOLD_LIGHT, FX_FLOAT_OFFSET)
				order += 1
			"honor_lost":
				var player_id := UiTexts.i(ev.get("player_id", -1), -1)
				var amount := UiTexts.i(ev.get("amount", 0))
				if player_id < 0 or amount <= 0:
					continue
				_spawn_float_text("Честь −%d" % amount, UiTheme.ORANGE, _actor_anchor_global(player_id), order, stacks, player_id)
				_spawn_seat_flash(player_id, UiTheme.ORANGE, FX_FLOAT_OFFSET)
				order += 1
			"player_defeated":
				var player_id := UiTexts.i(ev.get("player_id", -1), -1)
				if player_id < 0:
					continue
				_spawn_float_text("Побеждён!", UiTheme.RED_BRIGHT, _actor_anchor_global(player_id), order, stacks, player_id)
				_spawn_seat_flash(player_id, UiTheme.RED_BRIGHT, FX_FLOAT_OFFSET)
				order += 1
			"deck_reshuffled":
				_spawn_float_text("Колода перемешана", UiTheme.ORANGE, _focus_anchor_global(), order, stacks, -999)
				order += 1


func _spawn_float_text(
		text: String,
		color: Color,
		anchor_global: Vector2,
		order: int,
		stacks: Dictionary,
		stack_key: int
) -> void:
	if text == "" or _fx_layer == null:
		return
	var stack := UiTexts.i(stacks.get(stack_key, 0))
	stacks[stack_key] = stack + 1
	var lbl := UiKit.label(text, 19, color, true, HORIZONTAL_ALIGNMENT_CENTER)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	lbl.add_theme_constant_override("outline_size", 4)
	_fx_layer.add_child(lbl)
	lbl.reset_size()
	var side := -1.0 if stack % 2 == 0 else 1.0
	var base := anchor_global - get_global_rect().position - lbl.size * 0.5
	base += Vector2(side * 30.0, -26.0 - 22.0 * float(stack % 4))
	lbl.position = base
	lbl.pivot_offset = lbl.size * 0.5
	lbl.scale = Vector2(0.75, 0.75)
	lbl.modulate.a = 0.0
	var delay := FX_FLOAT_OFFSET + 0.06 * float(order)
	var tween := lbl.create_tween()
	if delay > 0.0:
		tween.tween_interval(delay)
	tween.tween_property(lbl, "modulate:a", 1.0, 0.12)
	tween.parallel().tween_property(lbl, "scale", Vector2.ONE, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(lbl, "position:y", base.y - FX_FLOAT_RISE, FX_FLOAT_DURATION).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(lbl, "modulate:a", 0.0, FX_FLOAT_DURATION * 0.75).set_delay(FX_FLOAT_DURATION * 0.25)
	tween.tween_callback(lbl.queue_free)


func _spawn_seat_flash(player_id: int, color: Color, delay: float = 0.0) -> void:
	if player_id < 0:
		return
	_spawn_rect_flash(_seat_rect_global(player_id), color, delay, FX_FLASH_DURATION)


func _spawn_rect_flash(rect_global: Rect2, color: Color, delay: float, duration: float) -> void:
	if _fx_layer == null or rect_global.size.x <= 0.0 or rect_global.size.y <= 0.0:
		return
	var frame := Panel.new()
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.position = rect_global.position - get_global_rect().position
	frame.size = rect_global.size
	frame.add_theme_stylebox_override("panel", UiTheme.flat(Color(color.r, color.g, color.b, 0.10), color, 3, 10, 0, 0))
	frame.modulate.a = 0.0
	_fx_layer.add_child(frame)
	var tween := frame.create_tween()
	if delay > 0.0:
		tween.tween_interval(delay)
	tween.tween_property(frame, "modulate:a", 1.0, 0.10)
	tween.tween_property(frame, "modulate:a", 0.0, duration).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tween.tween_callback(frame.queue_free)


func _make_play_anim_card(def_id: String, accent: Color) -> PanelContainer:
	var card := PanelContainer.new()
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.custom_minimum_size = PLAY_ANIM_CARD_SIZE
	card.size = PLAY_ANIM_CARD_SIZE
	card.pivot_offset = PLAY_ANIM_CARD_SIZE * 0.5
	var info := UiTexts.card(def_id)
	var type_color := UiTheme.type_color(UiTexts.s(info.get("type", "action"), "action"))
	var border := accent if accent.a > 0.0 else type_color
	var sb := UiTheme.flat(Color(0.09, 0.07, 0.06, 0.96), border, 2, 8, 4, 4, 8)
	sb.shadow_color = Color(0, 0, 0, 0.55)
	card.add_theme_stylebox_override("panel", sb)

	var box := UiKit.vbox(2)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(box)
	var art := UiTheme.card_art(def_id)
	if art != null:
		var art_rect := TextureRect.new()
		art_rect.texture = art
		art_rect.custom_minimum_size = Vector2(0, 62)
		art_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		art_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(art_rect)
	var name_lbl := UiKit.label(UiTexts.card_name_ru(def_id), 12, UiTheme.CREAM, true, HORIZONTAL_ALIGNMENT_CENTER)
	name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_lbl.max_lines_visible = 2
	box.add_child(name_lbl)
	return card


func _seat_rect_global(player_id: int) -> Rect2:
	if player_id == _my_id and _own_seat != null:
		return _own_seat.get_global_rect()
	if _opponents_box != null:
		for child in _opponents_box.get_children():
			if child is Control and int(child.get("player_id")) == player_id:
				return (child as Control).get_global_rect()
	return Rect2()


func _actor_anchor_global(actor_id: int) -> Vector2:
	var seat_rect := _seat_rect_global(actor_id)
	if seat_rect.size.x > 0.0:
		return seat_rect.get_center()
	if _opponents_box != null:
		return _opponents_box.get_global_rect().get_center()
	return get_global_rect().get_center()


func _focus_anchor_global() -> Vector2:
	if _center_box != null:
		return _center_box.get_global_rect().get_center()
	return get_global_rect().get_center()


func on_action_rejected(_request_id: int, _code: String, _message: String) -> void:
	# The server refused the action: release optimistic lock and return to safe mode.
	_lock = false
	_responded_sig = ""
	if _mode == MODE_PENDING_CARD:
		_mode = MODE_IDLE
		_pending_decision = ""
	if _mode == MODE_TARGET and _current_targets().is_empty():
		_mode = MODE_IDLE
		_selected_uid = -1
	refresh_all()


# =============================================================================
# Build
# =============================================================================

func _build() -> void:
	if _built:
		return
	_built = true

	var backdrop := Backdrop.new()
	backdrop.glow_center = Vector2(0.5, 0.36)
	backdrop.glow_radius = 310.0
	backdrop.glow_strength = 0.8
	add_child(backdrop)

	_build_top_bar()
	_build_opponents_area()
	_build_table_area()
	_build_bottom_area()

	# Decorative overlay for card-play animations (must stay on top of the table).
	_fx_layer = Control.new()
	_fx_layer.name = "PlayFxLayer"
	_fx_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fx_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_fx_layer)


func _build_top_bar() -> void:
	var bar := PanelContainer.new()
	bar.anchor_left = 0.0
	bar.anchor_right = 1.0
	bar.anchor_top = 0.0
	bar.anchor_bottom = 0.0
	bar.offset_left = 10.0
	bar.offset_right = -10.0
	bar.offset_top = 5.0
	bar.offset_bottom = 47.0
	bar.mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := UiTheme.flat(Color(0.075, 0.058, 0.05, 0.95), Color(0.85, 0.66, 0.29, 0.45), 1, 10, 14, 5, 6)
	add_theme_stylebox_override("panel", sb)
	bar.add_theme_stylebox_override("panel", sb)
	add_child(bar)

	var row := UiKit.hbox(10)
	row.alignment = BoxContainer.ALIGNMENT_BEGIN
	bar.add_child(row)

	# Top-left quick references available during the match.
	var rules_btn := UiKit.button("Правила", "SmallButton", 78.0, 30.0)
	rules_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rules_btn.tooltip_text = "Правила игры"
	rules_btn.pressed.connect(_on_rules_pressed)
	row.add_child(rules_btn)

	var reference_btn := UiKit.button("Персонажи", "SmallButton", 104.0, 30.0)
	reference_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	reference_btn.tooltip_text = "Персонажи и множители"
	reference_btn.pressed.connect(_on_reference_pressed)
	row.add_child(reference_btn)

	row.add_child(_vsep())

	_top_turn = UiKit.label("Ход —", 16, UiTheme.GOLD_LIGHT, true)
	_top_turn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_top_turn)
	row.add_child(_vsep())

	_top_active = UiKit.label("", 15, UiTheme.CREAM, true)
	_top_active.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_top_active.clip_text = true
	_top_active.custom_minimum_size.x = 140
	row.add_child(_top_active)

	_top_phase_holder = UiKit.hbox(0)
	_top_phase_holder.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_top_phase_holder)

	row.add_child(UiKit.spacer(true))

	_top_deck = UiKit.label("Колода: 0", 14, UiTheme.CREAM_DIM)
	_top_deck.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_top_deck)

	_top_discard = UiKit.label("Сброс: 0", 14, UiTheme.CREAM_DIM)
	_top_discard.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_top_discard.clip_text = true
	_top_discard.custom_minimum_size.x = 84
	row.add_child(_top_discard)

	row.add_child(_vsep())

	_top_conn_dot = ColorRect.new()
	_top_conn_dot.custom_minimum_size = Vector2(9, 9)
	_top_conn_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_top_conn_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_top_conn_dot)
	_top_conn_label = UiKit.label("В сети", 13, UiTheme.GREEN, true)
	_top_conn_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_top_conn_label)

	# Admin-only control: kick a player (aborts the running match).
	_admin_btn = UiKit.button("Админ", "SmallButton", 74.0, 30.0)
	_admin_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_admin_btn.tooltip_text = "Исключить игрока (прервёт текущую партию)"
	_admin_btn.visible = false
	_admin_btn.pressed.connect(_on_admin_pressed)
	row.add_child(_admin_btn)

	var sound_btn := UiKit.button("Звук", "SmallButton", 68.0, 30.0)
	sound_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sound_btn.tooltip_text = "Громкость и отключение звука"
	sound_btn.pressed.connect(_on_sound_pressed)
	row.add_child(sound_btn)

	var menu_btn := UiKit.button("Меню", "SmallButton", 84.0, 30.0)
	menu_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	menu_btn.tooltip_text = "Выход в главное меню"
	menu_btn.pressed.connect(_on_menu_pressed)
	row.add_child(menu_btn)


func _vsep() -> ColorRect:
	var sep := ColorRect.new()
	sep.color = Color(0.85, 0.66, 0.29, 0.28)
	sep.custom_minimum_size = Vector2(1, 20)
	sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return sep


func _build_opponents_area() -> void:
	var holder := CenterContainer.new()
	holder.anchor_left = 0.0
	holder.anchor_right = 1.0
	holder.anchor_top = 0.0
	holder.anchor_bottom = 0.0
	holder.offset_left = 10.0
	holder.offset_right = -10.0
	holder.offset_top = 44.0
	holder.offset_bottom = 198.0
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(holder)

	_opponents_box = HBoxContainer.new()
	_opponents_box.add_theme_constant_override("separation", 6)
	_opponents_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_opponents_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(_opponents_box)


func _build_table_area() -> void:
	var margin := MarginContainer.new()
	margin.anchor_left = 0.0
	margin.anchor_right = 1.0
	margin.anchor_top = 0.0
	margin.anchor_bottom = 0.0
	margin.offset_left = 12.0
	margin.offset_right = -12.0
	margin.offset_top = 200.0
	margin.offset_bottom = -220.0
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(margin)

	var row := UiKit.hbox(12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(row)

	# --- Felt ---
	var felt := PanelContainer.new()
	felt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	felt.size_flags_vertical = Control.SIZE_EXPAND_FILL
	felt.mouse_filter = Control.MOUSE_FILTER_STOP
	var felt_sb := UiTheme.flat(Color(0.055, 0.095, 0.078, 0.94), Color(0.85, 0.66, 0.29, 0.42), 1, 12, 12, 10, 6)
	felt.add_theme_stylebox_override("panel", felt_sb)
	row.add_child(felt)

	var felt_row := UiKit.hbox(12)
	felt_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	felt.add_child(felt_row)
	felt.add_child(_build_winline_mark())

	# Piles column (deck + discard top).
	var piles := UiKit.vbox(8)
	piles.custom_minimum_size.x = 86
	piles.alignment = BoxContainer.ALIGNMENT_CENTER
	piles.mouse_filter = Control.MOUSE_FILTER_IGNORE
	felt_row.add_child(piles)

	var deck_block := _build_pile_block("Колода", true)
	_deck_title = deck_block.get("title")
	_deck_count_label = deck_block.get("name")
	piles.add_child(deck_block.get("root"))

	var discard_block := _build_pile_block("Сброс", false)
	_discard_title = discard_block.get("title")
	_discard_card = discard_block.get("card")
	_discard_back = discard_block.get("back")
	_discard_art = discard_block.get("art")
	_discard_name = discard_block.get("name")
	piles.add_child(discard_block.get("root"))

	# Center: pending prompt / banners.
	var center_holder := CenterContainer.new()
	center_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center_holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	center_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	felt_row.add_child(center_holder)

	_center_box = UiKit.vbox(8)
	_center_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_center_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center_holder.add_child(_center_box)

	# Right balance spacer keeps the centered prompt clear of the WINLINE mark.
	var right_spacer := Control.new()
	right_spacer.custom_minimum_size.x = 86
	right_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	felt_row.add_child(right_spacer)

	# --- Event log panel ---
	var log_panel := PanelContainer.new()
	log_panel.custom_minimum_size.x = 300
	log_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	log_panel.add_theme_stylebox_override("panel", UiTheme.panel_box(12, 12, UiTheme.PANEL_BORDER, Color("16110f")))
	row.add_child(log_panel)

	var log_root := UiKit.vbox(6)
	log_panel.add_child(log_root)
	var log_head := UiKit.hbox(8)
	log_head.add_child(UiTheme.make_icon("res://assets/ui/icon_ninja_star.svg", 14))
	log_head.add_child(UiKit.label("Журнал событий", 15, UiTheme.GOLD_LIGHT, true))
	log_root.add_child(log_head)
	log_root.add_child(UiKit.divider(Color(0.85, 0.66, 0.29, 0.24), 1))

	_log_scroll = ScrollContainer.new()
	_log_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_log_scroll.mouse_filter = Control.MOUSE_FILTER_STOP
	log_root.add_child(_log_scroll)

	_log_box = UiKit.vbox(5)
	_log_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log_box.mouse_filter = Control.MOUSE_FILTER_PASS
	_log_scroll.add_child(_log_box)

	_log_empty = UiKit.wrap_label("Пока пусто.", 12, UiTheme.MUTED, false, HORIZONTAL_ALIGNMENT_CENTER)
	_log_empty.visible = false
	log_root.add_child(_log_empty)


## Non-interactive WINLINE logo capsule overlaid on the felt (top-right).
func _build_winline_mark() -> Control:
	var holder := Control.new()
	holder.name = "WinlineMark"
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var logo := TextureRect.new()
	logo.name = "WinlineLogo"
	logo.texture = UiTheme.texture("res://assets/ui/winline_mark.svg")
	logo.anchor_left = 1.0
	logo.anchor_right = 1.0
	logo.anchor_top = 0.0
	logo.anchor_bottom = 0.0
	logo.offset_left = -128.0
	logo.offset_right = -8.0
	logo.offset_top = 6.0
	logo.offset_bottom = 42.0
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	logo.tooltip_text = ""
	holder.add_child(logo)
	return holder


## Builds a mini pile for the felt. Returns {root, title, card, back, art, name}.
func _build_pile_block(title_text: String, is_deck: bool) -> Dictionary:
	var root := UiKit.vbox(3)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var title := UiKit.label(title_text, 12, UiTheme.MUTED, true, HORIZONTAL_ALIGNMENT_CENTER)
	root.add_child(title)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(82, 100)
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE if is_deck else Control.MOUSE_FILTER_PASS
	card.add_theme_stylebox_override("panel", UiTheme.flat(Color("171310"), UiTheme.PANEL_BORDER, 1, 8, 4, 4, 5))
	root.add_child(card)

	var inner := Control.new()
	inner.custom_minimum_size = Vector2(72, 90)
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(inner)

	var back := TextureRect.new()
	back.texture = UiTheme.texture("res://assets/ui/card_back.svg")
	back.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	back.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	back.visible = is_deck
	inner.add_child(back)

	# Top-card art of the discard pile (shown instead of the card back).
	var art: TextureRect = null
	if not is_deck:
		art = TextureRect.new()
		art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		art.mouse_filter = Control.MOUSE_FILTER_IGNORE
		art.anchor_left = 0.0
		art.anchor_right = 1.0
		art.anchor_top = 0.0
		art.anchor_bottom = 0.0
		art.offset_left = 3.0
		art.offset_right = -3.0
		art.offset_top = 3.0
		art.offset_bottom = 47.0
		art.visible = false
		inner.add_child(art)

	var name_lbl := UiKit.label("", 24 if is_deck else 10, UiTheme.GOLD_LIGHT if is_deck else UiTheme.CREAM, true, HORIZONTAL_ALIGNMENT_CENTER)
	name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if is_deck:
		name_lbl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		name_lbl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
		name_lbl.add_theme_constant_override("shadow_offset_x", 0)
		name_lbl.add_theme_constant_override("shadow_offset_y", 2)
		name_lbl.add_theme_constant_override("shadow_outline_size", 5)
	else:
		name_lbl.anchor_left = 0.0
		name_lbl.anchor_right = 1.0
		name_lbl.anchor_top = 0.0
		name_lbl.anchor_bottom = 1.0
		name_lbl.offset_left = 2.0
		name_lbl.offset_right = -2.0
		name_lbl.offset_top = 46.0
		name_lbl.offset_bottom = -2.0
	inner.add_child(name_lbl)

	return {"root": root, "title": title, "card": card, "back": back, "art": art, "name": name_lbl}


func _build_bottom_area() -> void:
	var margin := MarginContainer.new()
	margin.anchor_left = 0.0
	margin.anchor_right = 1.0
	margin.anchor_top = 0.0
	margin.anchor_bottom = 0.0
	margin.offset_left = 12.0
	margin.offset_right = -12.0
	margin.offset_top = 504.0
	margin.offset_bottom = -4.0
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(margin)

	var row := UiKit.hbox(10)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(row)

	# --- Own seat column ---
	var own_col := UiKit.vbox(3)
	own_col.custom_minimum_size.x = 222
	own_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(own_col)

	_own_title = UiKit.label("ВАШЕ МЕСТО", 12, UiTheme.GOLD, true)
	_own_title.clip_text = true
	own_col.add_child(_own_title)

	_own_seat = PlayerSeat.new()
	_own_seat.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_own_seat.clicked.connect(_on_seat_clicked)
	own_col.add_child(_own_seat)

	# --- Hand ---
	_hand = HandView.new()
	_hand.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hand.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_hand.card_clicked.connect(_on_card_clicked)
	row.add_child(_hand)

	# --- Actions column ---
	var actions := UiKit.vbox(6)
	actions.custom_minimum_size.x = 232
	actions.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(actions)

	_hint_label = UiKit.wrap_label("", 13, UiTheme.CREAM_DIM)
	_hint_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hint_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	actions.add_child(_hint_label)

	_cancel_btn = UiKit.button("Отмена (Esc)", "GhostButton", 0.0, 32.0)
	_cancel_btn.visible = false
	_cancel_btn.pressed.connect(_on_cancel_pressed)
	actions.add_child(_cancel_btn)

	_ability_btn = UiKit.button("Способность Нобунаги", "", 0.0, 36.0)
	_ability_btn.visible = false
	_ability_btn.tooltip_text = "Сбросить 1 стойкость и взять карту."
	_ability_btn.pressed.connect(_on_ability_pressed)
	actions.add_child(_ability_btn)

	_end_btn = UiKit.button("Завершить ход", "PrimaryButton", 0.0, 44.0)
	_end_btn.pressed.connect(_on_end_turn_pressed)
	actions.add_child(_end_btn)


func _process(_delta: float) -> void:
	if _scroll_log_pending and _log_scroll != null:
		_scroll_log_pending = false
		_log_scroll.scroll_vertical = int(ceil(_log_scroll.get_v_scroll_bar().max_value))


# =============================================================================
# State helpers
# =============================================================================

func _self_player_dict() -> Dictionary:
	var p: Dictionary = GameView.find_in(_players, _my_id)
	if p.is_empty():
		p = {
			"player_id": _my_id, "name": "Вы", "seat": 0, "connected": true,
			"character": "", "max_resilience": 0, "resilience": 0, "honor": 0,
			"hand_count": _hand_refs.size(), "in_play": [], "is_harmless": false,
			"is_defeated": false,
		}
	else:
		p = p.duplicate(true)
	p["role"] = UiTexts.s(_you.get("role", p.get("role", "hidden")))
	p["role_revealed"] = true
	p["team"] = UiTexts.s(_you.get("team", p.get("team", "hidden")))
	p["ninja_stars"] = UiTexts.i(_you.get("ninja_stars", 0))
	p["hand_count"] = _hand_refs.size()
	p["weapons_played"] = UiTexts.i(_you.get("weapons_played", p.get("weapons_played", 0)))
	p["weapons_limit"] = UiTexts.i(_you.get("weapons_limit", p.get("weapons_limit", 1)))
	p["is_active"] = _active_id == _my_id
	return p


func _my_character() -> String:
	var p: Dictionary = GameView.find_in(_players, _my_id)
	return UiTexts.s(p.get("character", ""))


func _my_resilience() -> int:
	var p: Dictionary = GameView.find_in(_players, _my_id)
	return UiTexts.i(p.get("resilience", 0))


func _my_connected() -> bool:
	var p: Dictionary = GameView.find_in(_players, _my_id)
	if p.is_empty():
		return true
	return UiTexts.b(p.get("connected", true))


func _hand_ref(uid: int) -> Dictionary:
	for ref in _hand_refs:
		if typeof(ref) == TYPE_DICTIONARY and UiTexts.i(ref.get("uid", -2), -2) == uid:
			return ref
	return {}


func _pending_actor() -> int:
	if _pending.is_empty():
		return -1
	return UiTexts.i(_pending.get("actor_id", -1), -1)


func _pending_mine() -> bool:
	return not _pending.is_empty() and _pending_actor() == _my_id


func _is_my_play_phase() -> bool:
	return _active_id == _my_id and _phase == "play" and _pending.is_empty() and UiTexts.b(_you.get("can_act", false))


func _is_my_discard_phase() -> bool:
	return _active_id == _my_id and _phase == "discard" and _pending.is_empty() and UiTexts.b(_you.get("can_act", false))


func _discard_excess() -> int:
	return maxi(0, _hand_refs.size() - HAND_LIMIT)


func _weapons_depleted() -> bool:
	return UiTexts.i(_you.get("weapons_played", 0)) >= UiTexts.i(_you.get("weapons_limit", 1))


func _compute_pending_sig() -> String:
	if _pending.is_empty():
		return ""
	var pub: Dictionary = UiTexts.d(_pending.get("public", {}))
	var parts: Array[String] = [
		str(_turn_number),
		UiTexts.s(_pending.get("type", "")),
		str(UiTexts.i(_pending.get("actor_id", -1), -1)),
	]
	for key in ["card", "flipped", "discard_top"]:
		var ref: Variant = pub.get(key, null)
		if typeof(ref) == TYPE_DICTIONARY:
			parts.append(str(UiTexts.i((ref as Dictionary).get("uid", -1), -1)))
	for key in ["bushido_uid", "source_id", "player_id", "attacker_id", "target_id"]:
		if pub.has(key) and pub[key] != null:
			parts.append(str(UiTexts.i(pub[key], -1)))
	return "|".join(parts)


func _bushido_in_play() -> bool:
	for p in _players:
		if typeof(p) != TYPE_DICTIONARY:
			continue
		for ref in UiTexts.a((p as Dictionary).get("in_play", [])):
			if typeof(ref) == TYPE_DICTIONARY and UiTexts.s(ref.get("def", "")) == "bushido":
				return true
	return false


func _player_index(player_id: int) -> int:
	for i in _players.size():
		if typeof(_players[i]) == TYPE_DICTIONARY and UiTexts.i((_players[i] as Dictionary).get("player_id", -1), -1) == player_id:
			return i
	return -1


## Advisory attack difficulty (docs/game-rules.md §5), mirrors the server rule.
func _attack_difficulty(target_id: int) -> int:
	var n := _players.size()
	var a_idx := _player_index(_my_id)
	var t_idx := _player_index(target_id)
	if a_idx < 0 or t_idx < 0 or a_idx == t_idx or n < 2:
		return 0
	var cw := 1
	var i := (a_idx + 1) % n
	while i != t_idx:
		if not UiTexts.b((_players[i] as Dictionary).get("is_harmless", false)):
			cw += 1
		i = (i + 1) % n
	var ccw := 1
	i = (a_idx - 1 + n) % n
	while i != t_idx:
		if not UiTexts.b((_players[i] as Dictionary).get("is_harmless", false)):
			ccw += 1
		i = (i - 1 + n) % n
	var difficulty := mini(cw, ccw)
	var target: Dictionary = _players[t_idx]
	for ref in UiTexts.a(target.get("in_play", [])):
		if typeof(ref) == TYPE_DICTIONARY and UiTexts.s(ref.get("def", "")) == "armor":
			difficulty += 1
	if UiTexts.s(target.get("character", "")) == "benkei":
		difficulty += 1
	return difficulty


## Advisory weapon damage preview for tooltips/hints.
func _weapon_damage_preview(def_id: String, target_id: int) -> int:
	var dmg := UiTexts.i(UiTexts.card(def_id).get("damage", 0))
	var self_p: Dictionary = GameView.find_in(_players, _my_id)
	for ref in UiTexts.a(self_p.get("in_play", [])):
		if typeof(ref) == TYPE_DICTIONARY and UiTexts.s(ref.get("def", "")) == "fast_draw":
			dmg += 1
	if UiTexts.s(self_p.get("character", "")) == "musashi":
		dmg += 1
	var target: Dictionary = GameView.find_in(_players, target_id)
	if UiTexts.s(target.get("character", "")) == "ginchiyo":
		dmg = maxi(1, dmg - 1)
	return maxi(1, dmg)


## Valid target ids for a card in the current view (advisory).
func _targets_for_def(def_id: String) -> Array:
	var out: Array = []
	var ctype := UiTexts.card_type(def_id)
	if ctype == "weapon":
		if _weapons_depleted():
			return out
		var weapon_diff := UiTexts.i(UiTexts.card(def_id).get("difficulty", 0))
		var my_char := _my_character()
		for p in _players:
			if typeof(p) != TYPE_DICTIONARY:
				continue
			var pid := UiTexts.i((p as Dictionary).get("player_id", -1), -1)
			if pid == _my_id:
				continue
			if UiTexts.b((p as Dictionary).get("is_harmless", false)):
				continue
			if my_char != "kojiro" and weapon_diff < _attack_difficulty(pid):
				continue
			out.append(pid)
		return out
	match def_id:
		"breathing":
			for p in _players:
				if typeof(p) == TYPE_DICTIONARY:
					var pid := UiTexts.i((p as Dictionary).get("player_id", -1), -1)
					if pid != _my_id:
						out.append(pid)
		"diversion":
			for p in _players:
				if typeof(p) == TYPE_DICTIONARY:
					var pid := UiTexts.i((p as Dictionary).get("player_id", -1), -1)
					if pid != _my_id and UiTexts.i((p as Dictionary).get("hand_count", 0)) > 0:
						out.append(pid)
		"geisha":
			for p in _players:
				if typeof(p) == TYPE_DICTIONARY:
					var pid := UiTexts.i((p as Dictionary).get("player_id", -1), -1)
					if pid == _my_id:
						continue
					var has_props := not UiTexts.a((p as Dictionary).get("in_play", [])).is_empty()
					if has_props or UiTexts.i((p as Dictionary).get("hand_count", 0)) > 0:
						out.append(pid)
		"bushido":
			if _bushido_in_play():
				return out
			for p in _players:
				if typeof(p) == TYPE_DICTIONARY:
					out.append(UiTexts.i((p as Dictionary).get("player_id", -1), -1))
	return out


func _current_targets() -> Array:
	if _mode != MODE_TARGET or _selected_uid < 0:
		return []
	var ref := _hand_ref(_selected_uid)
	if ref.is_empty():
		return []
	return _targets_for_def(UiTexts.s(ref.get("def", "")))


func _card_playable_in_play(def_id: String) -> bool:
	if def_id == "":
		return false
	if SELF_PROPERTY_DEFS.has(def_id) or NO_TARGET_DEFS.has(def_id):
		return true
	if TARGET_ACTION_DEFS.has(def_id):
		if def_id == "bushido" and _bushido_in_play():
			return false
		return not _targets_for_def(def_id).is_empty()
	if UiTexts.card_type(def_id) == "weapon":
		return not _targets_for_def(def_id).is_empty()
	return false


func _card_matches_pending(decision: String, def_id: String) -> bool:
	match decision:
		"parry":
			return def_id == "parry"
		"weapon_parry":
			return UiTexts.card_type(def_id) == "weapon" and _hand_refs.size() >= 2
		"discard_weapon":
			return UiTexts.card_type(def_id) == "weapon"
	return false


func _pending_options() -> Array:
	var opts: Variant = _you.get("pending_options", [])
	return opts if typeof(opts) == TYPE_ARRAY else []


# =============================================================================
# Refresh
# =============================================================================

func refresh_all() -> void:
	if not _built:
		return
	_replica = null
	if client != null:
		_replica = client.replica
	_view = GameView.view_of(_replica)
	_players = _sort_players_by_seat(GameView.players(_replica))
	_you = GameView.you(_replica)
	_my_id = UiTexts.i(_you.get("player_id", -1), -1)
	_active_id = GameView.active_player_id(_replica)
	_turn_number = GameView.turn_number(_replica)
	_phase = GameView.phase(_replica)
	_deck_count = GameView.deck_count(_replica)
	_discard = GameView.discard(_replica)
	_status = GameView.status(_replica)
	_revision = UiTexts.i(_view.get("state_revision", 0))
	_pending = GameView.pending(_replica)
	_hand_refs = GameView.hand(_replica)
	_names = GameView.names(_replica)

	# Optimistic lock is released as soon as the server state revision changes.
	if _lock and _revision != _lock_revision:
		_lock = false
	_reconcile_state()

	_refresh_top()
	_refresh_opponents()
	_refresh_own()
	_refresh_piles()
	_refresh_center()
	_refresh_hand()
	_refresh_actions()
	_refresh_log()


## Seats define the clockwise table order used for targeting and display.
func _sort_players_by_seat(players: Array) -> Array:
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


func _reconcile_state() -> void:
	var sig := _compute_pending_sig()
	if sig != _last_pending_sig:
		_last_pending_sig = sig
		_pending_decision = ""
		_responded_sig = ""
		if _mode == MODE_PENDING_CARD:
			_mode = MODE_IDLE
		if not _pending.is_empty() and _mode == MODE_TARGET:
			_mode = MODE_IDLE
			_selected_uid = -1
	if not _pending.is_empty():
		if not _pending_mine():
			if _mode != MODE_IDLE:
				_mode = MODE_IDLE
				_selected_uid = -1
				_pending_decision = ""
		else:
			var opts := _pending_options()
			if _mode == MODE_PENDING_CARD:
				if not opts.has(_pending_decision) or not PendingPrompt.option_needs_card(_pending_decision):
					_mode = MODE_IDLE
					_pending_decision = ""
	elif _mode == MODE_PENDING_CARD:
		_mode = MODE_IDLE
		_pending_decision = ""
	if _mode == MODE_TARGET:
		if not _is_my_play_phase() or _hand_ref(_selected_uid).is_empty():
			_mode = MODE_IDLE
			_selected_uid = -1


func _refresh_top() -> void:
	_top_turn.text = "Ход %d" % _turn_number
	var active_name := UiTexts.s(_names.get(_active_id, "—"), "—")
	var active_player: Dictionary = GameView.find_in(_players, _active_id)
	var active_offline := not active_player.is_empty() and not UiTexts.b(active_player.get("connected", true))
	if _active_id == _my_id:
		_top_active.text = "Ходит: %s (вы)" % active_name
	else:
		_top_active.text = "Ходит: %s" % active_name
	var active_color := UiTheme.ORANGE if active_offline else UiTheme.GOLD_LIGHT
	if _active_id == _my_id and not active_offline:
		active_color = UiTheme.GOLD_LIGHT
	_top_active.add_theme_color_override("font_color", active_color)
	_top_active.tooltip_text = _top_active.text

	UiKit.clear_children(_top_phase_holder)
	if _phase != "":
		_top_phase_holder.add_child(UiKit.chip("Фаза: %s" % UiTexts.phase_name(_phase), UiTexts.phase_color(_phase), 12))
	else:
		_top_phase_holder.add_child(UiKit.chip("Фаза: —", UiTheme.MUTED, 12))

	_top_deck.text = "Колода: %d" % _deck_count
	_top_deck.tooltip_text = _top_deck.text
	_top_discard.text = "Сброс: %d" % _discard.size()
	var discard_tip := _top_discard.text
	if not _discard.is_empty():
		var top_ref: Variant = _discard[_discard.size() - 1]
		if typeof(top_ref) == TYPE_DICTIONARY:
			var top_def := UiTexts.s((top_ref as Dictionary).get("def", ""))
			if top_def != "":
				discard_tip = "Верх сброса: «%s»" % UiTexts.card_name_ru(top_def)
	_top_discard.tooltip_text = discard_tip

	var online := _my_connected()
	_top_conn_dot.color = UiTheme.GREEN if online else UiTheme.RED_BRIGHT
	_top_conn_label.text = "В сети" if online else "Нет связи"
	_top_conn_label.add_theme_color_override("font_color", UiTheme.GREEN if online else UiTheme.RED_BRIGHT)

	if _admin_btn != null and client != null:
		_admin_btn.visible = bool(client.is_admin)


func _refresh_opponents() -> void:
	UiKit.clear_children(_opponents_box)
	var pending_actor := _pending_actor()
	var targets := _current_targets() if _mode == MODE_TARGET else []
	var selecting := _mode == MODE_TARGET
	for p in _opponents_in_clockwise_order():
		var pid := UiTexts.i((p as Dictionary).get("player_id", -1), -1)
		var opts := {
			"selectable": selecting and targets.has(pid),
			"dimmed": selecting and not targets.has(pid),
			"waiting": not _pending.is_empty() and pid == pending_actor,
		}
		var seat := PlayerSeat.new()
		seat.setup(p, opts)
		if UiTexts.b(opts.get("selectable", false)):
			seat.clicked.connect(_on_seat_clicked)
		_opponents_box.add_child(seat)


## Opponents are shown clockwise starting from the seat right after the local
## player, matching the turn / attack difficulty order on the server.
func _opponents_in_clockwise_order() -> Array:
	var out: Array = []
	var n := _players.size()
	var my_idx := _player_index(_my_id)
	if my_idx < 0:
		for p in _players:
			if typeof(p) != TYPE_DICTIONARY:
				continue
			if UiTexts.i((p as Dictionary).get("player_id", -1), -1) != _my_id:
				out.append(p)
		return out
	for step in range(1, n):
		var p: Variant = _players[(my_idx + step) % n]
		if typeof(p) == TYPE_DICTIONARY:
			out.append(p)
	return out


func _refresh_own() -> void:
	var self_p := _self_player_dict()
	var targets := _current_targets() if _mode == MODE_TARGET else []
	var selectable := _mode == MODE_TARGET and targets.has(_my_id)
	var opts := {
		"selectable": selectable,
		"dimmed": _mode == MODE_TARGET and not selectable,
		"waiting": _pending_mine(),
	}
	_own_seat.setup(self_p, opts)
	var own_name := UiTexts.s(self_p.get("name", "Вы"), "Вы")
	if _active_id == _my_id:
		_own_title.text = "ВАШ ХОД · %s" % own_name
		_own_title.add_theme_color_override("font_color", UiTheme.GOLD_LIGHT)
	else:
		_own_title.text = "ВАШЕ МЕСТО · %s" % own_name
		_own_title.add_theme_color_override("font_color", UiTheme.GOLD)


func _refresh_piles() -> void:
	_deck_title.text = "Колода"
	_deck_count_label.text = str(_deck_count)

	_discard_title.text = "Сброс (%d)" % _discard.size()
	var top_def := ""
	if not _discard.is_empty():
		var top_ref: Variant = _discard[_discard.size() - 1]
		if typeof(top_ref) == TYPE_DICTIONARY:
			top_def = UiTexts.s((top_ref as Dictionary).get("def", ""))
	if top_def != "":
		_discard_back.visible = false
		var art := UiTheme.card_art(top_def)
		if _discard_art != null:
			_discard_art.texture = art
			_discard_art.visible = art != null
		_discard_name.text = UiTexts.card_name_ru(top_def)
		_discard_name.add_theme_color_override("font_color", UiTheme.CREAM)
		_discard_card.tooltip_text = UiTexts.card_tooltip(top_def)
		var type_color := UiTheme.type_color(UiTexts.card_type(top_def))
		_discard_card.add_theme_stylebox_override("panel", UiTheme.flat(Color("1d1714"), type_color, 2, 8, 4, 4, 5))
	else:
		_discard_back.visible = true
		if _discard_art != null:
			_discard_art.texture = null
			_discard_art.visible = false
		_discard_name.text = ""
		_discard_name.add_theme_color_override("font_color", UiTheme.MUTED)
		_discard_card.tooltip_text = "Сброс пуст"
		_discard_card.add_theme_stylebox_override("panel", UiTheme.flat(Color("171310"), UiTheme.PANEL_BORDER, 1, 8, 4, 4, 5))


func _refresh_center() -> void:
	UiKit.clear_children(_center_box)

	if not _pending.is_empty():
		var sig := _compute_pending_sig()
		if _pending_mine():
			if _responded_sig == sig:
				_center_box.add_child(_make_banner("Ответ отправлен", "Ожидаем сервер…", UiTheme.GOLD_LIGHT))
			else:
				var prompt := PendingPrompt.new()
				var opts := _pending_options()
				var choosing := _mode == MODE_PENDING_CARD and not _pending_decision.is_empty()
				prompt.setup(_pending, _you, opts, _players.size(), _names, choosing, _pending_decision if choosing else "")
				prompt.option_chosen.connect(_on_prompt_option)
				prompt.cancel_requested.connect(_on_prompt_cancel)
				_center_box.add_child(prompt)
		else:
			var actor := _pending_actor()
			var info := PendingPrompt.describe(_pending, _names)
			var actor_name := UiTexts.s(_names.get(actor, "Игрок"), "Игрок")
			var pending_text := UiTexts.s(info.get("text", ""))
			var text := "Отвечает: %s." % actor_name
			if pending_text != "":
				text = "%s\n%s" % [pending_text, text]
			_center_box.add_child(_make_banner("%s ждёт ответа" % actor_name, text, UiTheme.ORANGE))
		return

	if _status == "finished":
		_center_box.add_child(_make_banner("Партия завершена", "Подсчёт очков…", UiTheme.GOLD_LIGHT))
		return

	if _is_my_discard_phase():
		var excess := _discard_excess()
		if excess > 0:
			_center_box.add_child(_make_banner(
				"Фаза сброса",
				"Сбросьте ещё %d %s (клик по карте)." % [excess, EventFormatter.plural(excess, "карту", "карты", "карт")],
				UiTheme.ORANGE
			))
		else:
			_center_box.add_child(_make_banner("Фаза сброса", "Передаём ход…", UiTheme.ORANGE))
		return

	if _is_my_play_phase():
		if _mode == MODE_TARGET:
			_center_box.add_child(_make_banner(_target_title(), _target_text(), UiTheme.GOLD_LIGHT))
		else:
			var extra := ""
			if _weapons_depleted():
				extra = "\nАтаки оружием исчерпаны (%d из %d)." % [UiTexts.i(_you.get("weapons_played", 0)), UiTexts.i(_you.get("weapons_limit", 1))]
			_center_box.add_child(_make_banner(
				"Ваш ход",
				"Выберите карту или завершите ход.%s" % extra,
				UiTheme.GOLD_LIGHT
			))
		return

	# Waiting for another player.
	var active_name := UiTexts.s(_names.get(_active_id, "Игрок"), "Игрок")
	var active_player: Dictionary = GameView.find_in(_players, _active_id)
	var offline := not active_player.is_empty() and not UiTexts.b(active_player.get("connected", true))
	if offline:
		_center_box.add_child(_make_banner("%s не в сети" % active_name, "Ожидаем переподключения…", UiTheme.ORANGE))
	elif _phase == "discard":
		_center_box.add_child(_make_banner("Ход: %s" % active_name, "Сбрасывает лишние карты…", UiTheme.CREAM_DIM))
	elif _phase == "play":
		_center_box.add_child(_make_banner("Ход: %s" % active_name, "Ожидаем действие…", UiTheme.CREAM_DIM))
	else:
		_center_box.add_child(_make_banner("Ход: %s" % active_name, "Фаза: %s…" % UiTexts.phase_name(_phase), UiTheme.CREAM_DIM))


func _make_banner(title_text: String, text: String, accent: Color) -> PanelContainer:
	var pnl := PanelContainer.new()
	pnl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pnl.custom_minimum_size.x = 440
	pnl.add_theme_stylebox_override("panel", UiTheme.flat(Color(0.07, 0.055, 0.048, 0.86), Color(accent.r, accent.g, accent.b, 0.55), 1, 12, 20, 14, 8))
	var box := UiKit.vbox(4)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pnl.add_child(box)
	var title_lbl := UiKit.title(title_text, 22, accent, HORIZONTAL_ALIGNMENT_CENTER)
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(title_lbl)
	var text_lbl := UiKit.wrap_label(text, 14, UiTheme.CREAM, false, HORIZONTAL_ALIGNMENT_CENTER)
	box.add_child(text_lbl)
	return pnl


func _target_title() -> String:
	var ref := _hand_ref(_selected_uid)
	var def_id := UiTexts.s(ref.get("def", ""))
	return "Выберите цель: «%s»" % UiTexts.card_name_ru(def_id)


func _target_text() -> String:
	var ref := _hand_ref(_selected_uid)
	var def_id := UiTexts.s(ref.get("def", ""))
	var info := UiTexts.card(def_id)
	if UiTexts.s(info.get("type", "")) == "weapon":
		return "Выберите соперника. Сложность: %d, урон: %d. Esc — отмена." % [UiTexts.i(info.get("difficulty", 0)), UiTexts.i(info.get("damage", 0))]
	match def_id:
		"breathing":
			return "Соперник возьмёт карту; вы восстановите стойкость."
		"diversion":
			return "Заберёте случайную карту из руки соперника."
		"geisha":
			return "Соперник сбросит свойство или случайную карту."
		"bushido":
			return "Выберите игрока (можно себя) — «Бусидо» ляжет перед ним."
	return "Выберите игрока. Esc — отмена."


func _refresh_hand() -> void:
	var states: Dictionary = {}
	var pending_sig := _compute_pending_sig()
	var answered := _pending_mine() and _responded_sig == pending_sig
	for ref in _hand_refs:
		if typeof(ref) != TYPE_DICTIONARY:
			continue
		var uid := UiTexts.i((ref as Dictionary).get("uid", 0))
		var def_id := UiTexts.s((ref as Dictionary).get("def", ""))
		var st := {"interactive": false, "emphasized": false, "dimmed": true, "raised": false}
		if _lock or answered or _status == "finished":
			states[uid] = st
			continue
		if _pending_mine() and _mode == MODE_PENDING_CARD:
			var ok_card := _card_matches_pending(_pending_decision, def_id)
			st["interactive"] = ok_card
			st["emphasized"] = ok_card
			st["raised"] = ok_card
			st["dimmed"] = not ok_card
		elif _is_my_discard_phase():
			var can_discard := _discard_excess() > 0
			st["interactive"] = can_discard
			st["dimmed"] = not can_discard
		elif _is_my_play_phase():
			var playable := _card_playable_in_play(def_id)
			if _mode == MODE_TARGET:
				if uid == _selected_uid:
					st["interactive"] = true
					st["emphasized"] = true
					st["raised"] = true
					st["dimmed"] = false
				elif playable:
					st["interactive"] = true
					st["dimmed"] = false
			else:
				st["interactive"] = playable
				st["dimmed"] = not playable
		states[uid] = st
	# Display-only order: properties (blue) → weapons (red) → actions (yellow) → Parry.
	# The server hand array and all rules logic are untouched.
	_hand.set_cards(UiTexts.sort_cards_for_display(_hand_refs), states)


func _refresh_actions() -> void:
	var hint := ""
	var show_cancel := false
	var cancel_text := "Отмена (Esc)"
	var can_end := false
	var end_tip := "Завершить ход."
	var ability_visible := _my_character() == "nobunaga"
	var can_ability := false
	var ability_tip := "Сбросить 1 стойкость и взять карту."

	if _pending_mine() and _mode == MODE_PENDING_CARD and _responded_sig != _compute_pending_sig():
		show_cancel = true
		cancel_text = "← Назад"
	elif _is_my_play_phase():
		can_end = true
		if _mode == MODE_TARGET:
			show_cancel = true
		if ability_visible:
			if _my_resilience() >= 2:
				can_ability = true
			else:
				ability_tip = "Нужна стойкость не ниже 2."
	elif _is_my_discard_phase():
		end_tip = "Сначала сбросьте лишние карты до 7."
	elif not _pending.is_empty():
		end_tip = "Ожидается ответ."
	elif _active_id != _my_id:
		end_tip = "Сейчас ход другого игрока."

	if _lock:
		hint = "Ожидаем сервер…"
		can_end = false
		can_ability = false

	if show_cancel and not _lock:
		_cancel_btn.visible = true
		_cancel_btn.text = cancel_text
		_cancel_btn.disabled = false
	else:
		_cancel_btn.visible = show_cancel
		_cancel_btn.disabled = true

	_ability_btn.visible = ability_visible
	_ability_btn.disabled = not can_ability
	_ability_btn.tooltip_text = ability_tip
	if ability_visible:
		if not can_ability and _is_my_play_phase() and _my_resilience() < 2:
			_ability_btn.text = "Нобунага: стойкость < 2"
		else:
			_ability_btn.text = "Способность Нобунаги"

	_end_btn.disabled = not can_end
	if _lock:
		end_tip = "Ожидаем сервер…"
	_end_btn.tooltip_text = end_tip
	_hint_label.text = hint


func _refresh_log() -> void:
	UiKit.clear_children(_log_box)
	var events := GameView.events(_replica)
	var lines: Array = []
	for ev in events:
		var formatted: Dictionary = EventFormatter.format(ev, _names)
		if UiTexts.s(formatted.get("text", "")) != "":
			lines.append(formatted)
	var start := maxi(0, lines.size() - LOG_LIMIT)
	for i in range(start, lines.size()):
		var entry: Dictionary = lines[i]
		var lbl := UiKit.wrap_label(UiTexts.s(entry.get("text", "")), 12, entry.get("color", UiTheme.CREAM_DIM))
		_log_box.add_child(lbl)
	_log_empty.visible = lines.is_empty()
	_scroll_log_pending = true


# =============================================================================
# Actions
# =============================================================================

func _begin_target(uid: int) -> void:
	_mode = MODE_TARGET
	_selected_uid = uid
	refresh_all()


func _cancel_mode() -> void:
	if _mode == MODE_PENDING_CARD:
		_mode = MODE_IDLE
		_pending_decision = ""
	else:
		_mode = MODE_IDLE
		_selected_uid = -1
	refresh_all()


func _send_play(card_uid: int, params: Dictionary) -> void:
	if client == null or _lock or card_uid < 0:
		return
	_lock = true
	_lock_revision = _revision
	_mode = MODE_IDLE
	_selected_uid = -1
	client.play_card(card_uid, params)
	refresh_all()


func _send_respond(decision: String, card_uid: int) -> void:
	if client == null or _lock or not _pending_mine():
		return
	var sig := _compute_pending_sig()
	if _responded_sig == sig:
		return
	_responded_sig = sig
	_lock = true
	_lock_revision = _revision
	_mode = MODE_IDLE
	_pending_decision = ""
	_selected_uid = -1
	client.respond(decision, card_uid)
	refresh_all()


func _on_card_clicked(uid: int) -> void:
	if _lock or _status == "finished":
		return
	var ref := _hand_ref(uid)
	if ref.is_empty():
		return
	var def_id := UiTexts.s(ref.get("def", ""))

	# --- Pending card choice ---
	if _pending_mine():
		if _mode == MODE_PENDING_CARD and _responded_sig != _compute_pending_sig():
			if _card_matches_pending(_pending_decision, def_id):
				_send_respond(_pending_decision, uid)
		return

	# --- Discard phase ---
	if _is_my_discard_phase():
		if _discard_excess() > 0 and client != null:
			_lock = true
			_lock_revision = _revision
			client.discard_card(uid)
			refresh_all()
		return

	if not _is_my_play_phase():
		return

	# --- Target selection mode ---
	if _mode == MODE_TARGET:
		if uid == _selected_uid:
			_cancel_mode()
			return
		if _card_playable_in_play(def_id):
			_begin_target(uid)
		return

	# --- Idle play mode ---
	if not _card_playable_in_play(def_id):
		_explain_unplayable(def_id)
		return
	if SELF_PROPERTY_DEFS.has(def_id):
		_send_play(uid, {"target_id": _my_id})
	elif NO_TARGET_DEFS.has(def_id):
		_send_play(uid, {})
	else:
		_begin_target(uid)


func _explain_unplayable(def_id: String) -> void:
	if ui == null:
		return
	var text := "Эту карту сейчас нельзя сыграть."
	var ctype := UiTexts.card_type(def_id)
	if def_id == "parry":
		text = "«Парирование» — только в ответ на атаку или «Боевой клич»."
	elif def_id == "bushido" and _bushido_in_play():
		text = "«Бусидо» уже в игре."
	elif ctype == "weapon":
		if _weapons_depleted():
			text = "Лимит атак оружием исчерпан (%d из %d)." % [ UiTexts.i(_you.get("weapons_played", 0)), UiTexts.i(_you.get("weapons_limit", 1)) ]
		else:
			var any_alive := false
			for p in _players:
				if typeof(p) == TYPE_DICTIONARY and UiTexts.i((p as Dictionary).get("player_id", -1), -1) != _my_id and not UiTexts.b((p as Dictionary).get("is_harmless", false)):
					any_alive = true
					break
			if not any_alive:
				text = "Все соперники беззащитны — атаковать некого."
			else:
				text = "Сложность «%s» (макс. %d) мала для доступных целей." % [ UiTexts.card_name_ru(def_id), UiTexts.i(UiTexts.card(def_id).get("difficulty", 0)) ]
	else:
		text = "Для «%s» нет подходящих целей." % UiTexts.card_name_ru(def_id)
	ui.toast(text, "warn", 2.8)


func _on_seat_clicked(player_id: int) -> void:
	if _lock or _mode != MODE_TARGET:
		return
	if not _current_targets().has(player_id):
		return
	var ref := _hand_ref(_selected_uid)
	if ref.is_empty():
		_cancel_mode()
		return
	var def_id := UiTexts.s(ref.get("def", ""))
	if def_id == "geisha":
		_open_geisha_choice(player_id, _selected_uid)
		return
	_send_play(_selected_uid, {"target_id": player_id})


func _open_geisha_choice(target_id: int, card_uid: int) -> void:
	if ui == null:
		return
	var target: Dictionary = GameView.find_in(_players, target_id)
	if target.is_empty():
		return
	var options: Array = []
	for ref in UiTexts.a(target.get("in_play", [])):
		if typeof(ref) != TYPE_DICTIONARY:
			continue
		var def_id := UiTexts.s((ref as Dictionary).get("def", ""))
		var prop_uid := UiTexts.i((ref as Dictionary).get("uid", -1), -1)
		if prop_uid < 0:
			continue
		options.append({
			"text": "Сбросить свойство «%s»" % UiTexts.property_chip_name(def_id),
			"hint": UiTexts.card_tooltip(def_id),
			"value": {"mode": "property", "property_uid": prop_uid},
		})
	if UiTexts.i(target.get("hand_count", 0)) > 0:
		options.append({
			"text": "Случайная карта из руки",
			"hint": "Случайную карту выберет сервер.",
			"value": {"mode": "hand"},
		})
	if options.is_empty():
		_cancel_mode()
		return
	var target_name := UiTexts.s(target.get("name", "соперник"), "соперник")
	var text := "Что сбросит %s?" % target_name
	ui.modal_choice("Гейша", text, options, func(choice: Variant) -> void: _on_geisha_choice(card_uid, target_id, choice), "Отмена")


func _on_geisha_choice(card_uid: int, target_id: int, choice: Variant) -> void:
	if typeof(choice) != TYPE_DICTIONARY:
		# Cancelled: stay in target selection mode.
		refresh_all()
		return
	var mode := UiTexts.s((choice as Dictionary).get("mode", "hand"), "hand")
	var params := {"target_id": target_id, "mode": mode}
	if mode == "property":
		params["property_uid"] = UiTexts.i((choice as Dictionary).get("property_uid", -1), -1)
	_send_play(card_uid, params)


func _on_prompt_option(decision: String) -> void:
	if _lock or not _pending_mine():
		return
	if _responded_sig == _compute_pending_sig():
		return
	if not _pending_options().has(decision):
		return
	# Parry is automatic: play the first Parry card in hand without asking the
	# player to pick it. Manual card choice remains only as a fallback.
	if decision == "parry":
		var parry_uid := _first_matching_card_uid("parry")
		if parry_uid >= 0:
			_send_respond("parry", parry_uid)
			return
	if PendingPrompt.option_needs_card(decision):
		_pending_decision = decision
		_mode = MODE_PENDING_CARD
		refresh_all()
	else:
		_send_respond(decision, -1)


func _first_matching_card_uid(decision: String) -> int:
	for ref in _hand_refs:
		if typeof(ref) != TYPE_DICTIONARY:
			continue
		var def_id := UiTexts.s((ref as Dictionary).get("def", ""))
		if _card_matches_pending(decision, def_id):
			return UiTexts.i((ref as Dictionary).get("uid", -1), -1)
	return -1


func _on_prompt_cancel() -> void:
	if _mode == MODE_PENDING_CARD:
		_mode = MODE_IDLE
		_pending_decision = ""
		refresh_all()


func _on_cancel_pressed() -> void:
	if _lock:
		return
	_cancel_mode()


func _on_end_turn_pressed() -> void:
	if client == null or _lock or not _is_my_play_phase():
		return
	_lock = true
	_lock_revision = _revision
	client.end_turn()
	refresh_all()


func _on_ability_pressed() -> void:
	if client == null or _lock or not _is_my_play_phase():
		return
	if _my_character() != "nobunaga" or _my_resilience() < 2:
		return
	_lock = true
	_lock_revision = _revision
	client.use_ability("nobunaga_draw")
	refresh_all()


func _on_rules_pressed() -> void:
	_play_reference_sound()
	if ui != null and ui.has_method("modal_info"):
		ui.modal_info("Правила игры", RulesText.RULES_TEXT, "Понятно")


func _on_reference_pressed() -> void:
	_play_reference_sound()
	if ui == null or not ui.has_method("modal_custom"):
		return
	ui.call("modal_custom", "Персонажи и множители", ReferenceContent.build(), [
		{"text": "Понятно", "variation": "PrimaryButton", "value": "ok", "role": "cancel", "default": true},
	], Callable(), 860.0)


func _play_reference_sound() -> void:
	if ui != null and ui.has_method("play_ui_sound"):
		ui.call("play_ui_sound", "card_play")


func _on_admin_pressed() -> void:
	if ui == null or client == null:
		return
	var options: Array = []
	for raw in _players:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var p: Dictionary = raw
		var pid := UiTexts.i(p.get("player_id", -1), -1)
		if pid <= 0 or pid == _my_id:
			continue
		var pname := UiTexts.s(p.get("name", "Игрок %d" % pid))
		var alive_hint := "Место №%d" % (UiTexts.i(p.get("seat", 0)) + 1)
		options.append({"text": pname, "hint": alive_hint, "value": pid})
	if options.is_empty():
		ui.toast("В партии нет других игроков.", "info")
		return
	ui.modal_choice(
		"Исключить игрока",
		"Исключение прервёт текущую партию и вернёт всех в лобби.",
		options,
		Callable(self, "_on_admin_target_chosen")
	)


func _on_admin_target_chosen(value: Variant) -> void:
	if value == null or ui == null:
		return
	var target_id := UiTexts.i(value, -1)
	if target_id <= 0:
		return
	var target_name := "Игрок %d" % target_id
	for raw in _players:
		if typeof(raw) == TYPE_DICTIONARY and UiTexts.i((raw as Dictionary).get("player_id", -1), -1) == target_id:
			target_name = UiTexts.s((raw as Dictionary).get("name", target_name))
			break
	ui.modal_confirm(
		"Исключить %s?" % target_name,
		"Текущая партия будет отменена. Игрок будет исключён из комнаты и отключён от сервера.",
		"Исключить",
		_do_admin_kick.bind(target_id),
		"Отмена"
	)


func _do_admin_kick(player_id: int) -> void:
	if client != null:
		client.request_kick_player(player_id)


func _on_sound_pressed() -> void:
	if _settings_dialog == null:
		_settings_dialog = SettingsDialog.new()
		_settings_dialog.name = "SettingsDialog"
		_settings_dialog.connect("preview_requested", _on_settings_preview)
		add_child(_settings_dialog)
	_settings_dialog.call("open")


func _on_settings_preview(snd_name: String) -> void:
	if ui != null and ui.has_method("play_ui_sound"):
		ui.call("play_ui_sound", snd_name)


func _on_menu_pressed() -> void:
	if ui == null:
		return
	ui.modal_confirm(
		"Покинуть партию?",
		"Партия прервётся для всех. Вы вернётесь в главное меню.",
		"Покинуть",
		_do_leave,
		"Остаться"
	)


func _do_leave() -> void:
	if ui != null:
		ui.leave_to_menu("Вы покинули партию.")


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventKey:
		var key_event := event as InputEventKey
		if key_event.pressed and not key_event.echo and key_event.keycode == KEY_ESCAPE:
			get_viewport().set_input_as_handled()
			if _mode == MODE_PENDING_CARD:
				_on_prompt_cancel()
			elif _mode == MODE_TARGET:
				if not _lock:
					_cancel_mode()
			else:
				_on_menu_pressed()
