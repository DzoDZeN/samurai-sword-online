extends RefCounted
## Builders for the ActionResult dictionary returned by GameEngine.apply_action.
## {success, code, message, events, revision, finished, result}

const Enums = preload("res://scripts/shared/enums/game_enums.gd")


static func success(state, events: Array) -> Dictionary:
	return {
		"success": true,
		"code": "",
		"message": "",
		"events": events.duplicate(),
		"revision": int(state.revision),
		"finished": state.status == Enums.STATUS_FINISHED,
		"result": state.result.duplicate(true),
	}


static func failure(code: String, message: String, state = null) -> Dictionary:
	var revision := 0
	var finished := false
	var result: Dictionary = {}
	if state != null:
		revision = int(state.revision)
		finished = state.status == Enums.STATUS_FINISHED
		result = state.result.duplicate(true)
	return {
		"success": false,
		"code": code,
		"message": message,
		"events": [],
		"revision": revision,
		"finished": finished,
		"result": result,
	}
