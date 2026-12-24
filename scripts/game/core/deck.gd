extends RefCounted
## Draw deck: array of card uids with the top card at the END of the array.

const CardCatalog = preload("res://scripts/game/core/card_catalog.gd")

var cards: Array = []


func _init(initial_cards: Array = []) -> void:
	cards = initial_cards.duplicate()


func size() -> int:
	return cards.size()


func is_empty() -> bool:
	return cards.is_empty()


## Removes and returns the top card uid, or -1 when the deck is empty.
func draw() -> int:
	if cards.is_empty():
		return -1
	return int(cards.pop_back())


## Puts a card uid on top of the deck (used by reshuffle).
func push_top(uid: int) -> void:
	cards.append(uid)


func shuffle(rng: RandomNumberGenerator) -> void:
	CardCatalog.shuffle_array(cards, rng)
