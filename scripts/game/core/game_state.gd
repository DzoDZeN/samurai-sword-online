extends RefCounted
## Complete authoritative state of one match (see docs/architecture.md §3.4).
## Contains hidden information (deck order, all hands, roles): never send it to clients as-is.

const Deck = preload("res://scripts/game/core/deck.gd")
const TurnState = preload("res://scripts/game/core/turn_state.gd")
const Enums = preload("res://scripts/shared/enums/game_enums.gd")

var players: Dictionary = {}      # player_id:int -> PlayerState
var seat_order: Array = []        # Array[int] player ids in seat order
var player_count: int = 0
var shogun_id: int = 0

var deck: Deck = null
var discard: Array = []           # Array[int] card uids, oldest first, back() is the top
var cards: Dictionary = {}        # uid:int -> Card

var turn: TurnState = null
var pending: Dictionary = {}      # {} or {type, actor_id, ctx}

var status: String = Enums.STATUS_IN_PROGRESS
var revision: int = 1
var result: Dictionary = {}
var final_defeat: Dictionary = {} # {} or {defeated_id, by_id}
var event_log: Array = []


func _init() -> void:
	deck = Deck.new()
	turn = TurnState.new()


func get_player(player_id: int) -> Variant:
	return players.get(player_id, null)


func has_player(player_id: int) -> bool:
	return players.has(player_id)


func is_finished() -> bool:
	return status == Enums.STATUS_FINISHED


func seat_index(player_id: int) -> int:
	return seat_order.find(player_id)


func card_def(uid: int) -> String:
	var card: Variant = cards.get(uid, null)
	if card == null:
		return ""
	return str(card.def)


## Public card reference {uid, def} for an existing card uid.
func card_ref(uid: int) -> Dictionary:
	return {"uid": uid, "def": card_def(uid)}


func discard_top_uid() -> int:
	if discard.is_empty():
		return -1
	return int(discard[discard.size() - 1])


## Oldest -> newest array of {uid, def} for the public discard pile.
func discard_refs() -> Array:
	var out: Array = []
	for uid in discard:
		out.append(card_ref(int(uid)))
	return out


func in_play_refs(player_id: int) -> Array:
	var out: Array = []
	var player: Variant = players.get(player_id, null)
	if player == null:
		return out
	for uid in player.in_play:
		out.append(card_ref(int(uid)))
	return out


func hand_refs(player_id: int) -> Array:
	var out: Array = []
	var player: Variant = players.get(player_id, null)
	if player == null:
		return out
	for uid in player.hand:
		out.append(card_ref(int(uid)))
	return out
