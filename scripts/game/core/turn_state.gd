extends RefCounted
## Turn pointer of a game.

const Enums = preload("res://scripts/shared/enums/game_enums.gd")

var active_player_id: int = 0
var phase: String = Enums.PHASE_RECOVER
var turn_number: int = 0


func is_play_phase() -> bool:
	return phase == Enums.PHASE_PLAY


func is_discard_phase() -> bool:
	return phase == Enums.PHASE_DISCARD
