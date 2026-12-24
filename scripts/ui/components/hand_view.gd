extends Control
## Own hand layout: lays out CardView widgets in one row, overlapping them when
## there are many cards, and manages hover raise order. Emits card_clicked(uid).
## No class_name: use preload("res://scripts/ui/components/hand_view.gd").

signal card_clicked(uid: int)

const CardViewScript = preload("res://scripts/ui/components/card_view.gd")
const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")

## Keep in sync with CardView.CARD_SIZE.
const CARD_SIZE := Vector2(112, 160)
const CARD_GAP := 4.0
const BOTTOM_MARGIN := 8.0
const RAISED_LIFT := 10.0

var _cards: Array = []
var _empty_label: Label = null
var _by_uid: Dictionary = {}


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = false
	_empty_label = UiKit.label("Рука пуста", 15, UiTheme.MUTED, false, HORIZONTAL_ALIGNMENT_CENTER)
	_empty_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty_label.visible = false
	add_child(_empty_label)
	resized.connect(_on_resized)


## states: uid -> {interactive: bool, emphasized: bool, dimmed: bool, raised: bool}
func set_cards(cards: Array, states: Dictionary) -> void:
	for old in _cards:
		if is_instance_valid(old):
			remove_child(old)
			old.queue_free()
	_cards.clear()
	_by_uid.clear()
	for ref in cards:
		if typeof(ref) != TYPE_DICTIONARY:
			continue
		var uid := UiTextsSafe.i(ref.get("uid", 0))
		var state: Dictionary = UiTextsSafe.d(states.get(uid, {}))
		var card: Control = CardViewScript.new()
		card.configure(ref, UiTextsSafe.b(state.get("interactive", false)))
		card.set_dimmed(UiTextsSafe.b(state.get("dimmed", false)))
		card.set_emphasized(UiTextsSafe.b(state.get("emphasized", false)))
		card.set_meta("raised", UiTextsSafe.b(state.get("raised", false)))
		card.clicked.connect(_on_card_clicked)
		card.hover_changed.connect(_on_card_hover_changed)
		add_child(card)
		_cards.append(card)
		_by_uid[uid] = card
	if _empty_label != null:
		_empty_label.visible = _cards.is_empty()
	_layout_cards(false)


func _on_resized() -> void:
	_layout_cards(true)


func _layout_cards(animate: bool) -> void:
	var count := _cards.size()
	if count == 0:
		return
	# Never demand more width than the slot has: cards overlap as needed.
	var width := maxf(size.x, CARD_SIZE.x)
	var height := maxf(size.y, CARD_SIZE.y + BOTTOM_MARGIN + RAISED_LIFT)
	var step := CARD_SIZE.x + CARD_GAP
	if count > 1:
		var fit_step := (width - CARD_SIZE.x) / float(count - 1)
		step = minf(CARD_SIZE.x + CARD_GAP, fit_step)
	var total := CARD_SIZE.x + step * float(count - 1)
	var x0 := maxf(0.0, (width - total) * 0.5)
	for idx in count:
		var card: Control = _cards[idx]
		var raised := UiTextsSafe.b(card.get_meta("raised", false)) or bool(card.get("emphasized"))
		var y := height - CARD_SIZE.y - BOTTOM_MARGIN - (RAISED_LIFT if raised else 0.0)
		card.set_home(Vector2(x0 + step * float(idx), y), animate)
		card.set_meta("hand_index", idx)
		_apply_card_z(card, idx)


func _apply_card_z(card: Control, idx: int) -> void:
	var hovered := false
	if card.has_method("is_hovered"):
		hovered = bool(card.call("is_hovered"))
	card.z_index = 100 if hovered else idx


func _on_card_hover_changed(uid: int, hovered: bool) -> void:
	var card: Control = _by_uid.get(uid, null)
	if card == null or not is_instance_valid(card):
		return
	var idx := int(card.get_meta("hand_index", 0))
	if hovered:
		card.z_index = 100
	else:
		card.z_index = idx
	card.call("set_hovered", hovered)


func _on_card_clicked(uid: int) -> void:
	card_clicked.emit(uid)


const UiTextsSafe = preload("res://scripts/ui/ui_texts.gd")
