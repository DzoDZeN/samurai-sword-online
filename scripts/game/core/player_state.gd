extends RefCounted
## Full state of one player during a game (see docs/architecture.md §3.4).

var player_id: int = 0
var name: String = ""
var seat: int = 0

var role: String = ""
var ninja_stars: int = 0
var team: String = ""
var character: String = ""

var max_resilience: int = 5
var resilience: int = 5
var honor: int = 3

var hand: Array = []      # Array[int] card uids
var in_play: Array = []   # Array[int] card uids (face-up properties in front of the player)

var connected: bool = true
var weapons_played: int = 0


func hand_size() -> int:
	return hand.size()


func has_card_in_hand(uid: int) -> bool:
	return hand.has(uid)


func has_card_in_play(uid: int) -> bool:
	return in_play.has(uid)


func is_defeated() -> bool:
	return resilience <= 0


func remove_from_hand(uid: int) -> bool:
	var idx := hand.find(uid)
	if idx < 0:
		return false
	hand.remove_at(idx)
	return true


func remove_from_play(uid: int) -> bool:
	var idx := in_play.find(uid)
	if idx < 0:
		return false
	in_play.remove_at(idx)
	return true
