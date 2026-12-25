extends RefCounted
## Shared helpers for GameCore unit tests (white-box state preparation).

const GameEngine = preload("res://scripts/game/rules/game_engine.gd")
const GameRules = preload("res://scripts/game/rules/game_rules.gd")
const VictorySystem = preload("res://scripts/game/victory/victory_system.gd")
const CardCatalog = preload("res://scripts/game/core/card_catalog.gd")
const Enums = preload("res://scripts/shared/enums/game_enums.gd")
const Events = preload("res://scripts/shared/events/game_events.gd")


static func new_rng(seed_value: int = 123456) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	return rng


static func start(player_count: int = 4, seed_value: int = 42, rng: RandomNumberGenerator = null, allow_fewer_players: bool = false) -> Dictionary:
	var players: Array = []
	for i in player_count:
		players.append({"player_id": i + 1, "name": "P%d" % (i + 1)})
	var use_rng: RandomNumberGenerator = rng if rng != null else new_rng(seed_value)
	return GameEngine.start_game(players, use_rng, allow_fewer_players)


static func start_state(player_count: int = 4, seed_value: int = 42, allow_fewer_players: bool = false):
	return start(player_count, seed_value, null, allow_fewer_players)["state"]


static func act(state, player_id: int, action: Variant, rng: RandomNumberGenerator = null) -> Dictionary:
	var use_rng: RandomNumberGenerator = rng if rng != null else new_rng(999)
	return GameEngine.apply_action(state, player_id, action, use_rng)


static func _remove_uid_from_everywhere(state, uid: int) -> void:
	var idx: int = state.deck.cards.find(uid)
	if idx >= 0:
		state.deck.cards.remove_at(idx)
	idx = state.discard.find(uid)
	if idx >= 0:
		state.discard.remove_at(idx)
	for pid in state.seat_order:
		var p = state.players[pid]
		idx = p.hand.find(uid)
		if idx >= 0:
			p.hand.remove_at(idx)
		idx = p.in_play.find(uid)
		if idx >= 0:
			p.in_play.remove_at(idx)


## Moves a card with the given definition id into the player's hand (from deck/discard/anywhere).
static func give_card(state, player_id: int, def_id: String) -> int:
	var uid := -1
	for i in range(state.deck.cards.size() - 1, -1, -1):
		if state.card_def(int(state.deck.cards[i])) == def_id:
			uid = int(state.deck.cards[i])
			state.deck.cards.remove_at(i)
			break
	if uid < 0:
		for i in range(state.discard.size() - 1, -1, -1):
			if state.card_def(int(state.discard[i])) == def_id:
				uid = int(state.discard[i])
				state.discard.remove_at(i)
				break
	if uid < 0:
		for pid in state.seat_order:
			if int(pid) == player_id:
				continue  # do not steal back the card just given
			var p = state.players[pid]
			for i in range(p.hand.size() - 1, -1, -1):
				if state.card_def(int(p.hand[i])) == def_id:
					uid = int(p.hand[i])
					p.hand.remove_at(i)
					break
			if uid >= 0:
				break
			for i in range(p.in_play.size() - 1, -1, -1):
				if state.card_def(int(p.in_play[i])) == def_id:
					uid = int(p.in_play[i])
					p.in_play.remove_at(i)
					break
			if uid >= 0:
				break
	if uid < 0:
		push_error("Test helper: no card with def '%s' available" % def_id)
		return -1
	state.players[player_id].hand.append(uid)
	return uid


## Moves a card with the given definition id directly into the player's in_play zone.
static func give_in_play(state, player_id: int, def_id: String) -> int:
	var uid: int = give_card(state, player_id, def_id)
	if uid >= 0:
		state.players[player_id].hand.erase(uid)
		state.players[player_id].in_play.append(uid)
	return uid


## Moves a card with the given definition id to the discard pile (top).
static func discard_card(state, def_id: String) -> int:
	var uid: int = give_card(state, 0 if false else state.seat_order[0], def_id)
	if uid >= 0:
		var p = state.players[state.seat_order[0]]
		p.hand.erase(uid)
		state.discard.append(uid)
	return uid


## Puts a card with the given definition id on top of the deck and returns its uid.
static func deck_top(state, def_id: String) -> int:
	var uid := -1
	for i in range(state.deck.cards.size() - 1, -1, -1):
		if state.card_def(int(state.deck.cards[i])) == def_id:
			uid = int(state.deck.cards[i])
			state.deck.cards.remove_at(i)
			break
	if uid < 0:
		for pid in state.seat_order:
			var p = state.players[pid]
			for list in [p.hand, p.in_play]:
				var idx: int = list.find(uid)
				if idx >= 0:
					list.remove_at(idx)
					break
			if uid >= 0:
				break
	if uid < 0:
		uid = give_card(state, state.seat_order[0], def_id)
		if uid >= 0:
			state.players[state.seat_order[0]].hand.erase(uid)
	if uid >= 0:
		state.deck.cards.append(uid)
	return uid


static func hand_defs(state, player_id: int) -> Array:
	var out: Array = []
	for uid in state.players[player_id].hand:
		out.append(state.card_def(int(uid)))
	return out


static func count_def_in_hand(state, player_id: int, def_id: String) -> int:
	var count := 0
	for uid in state.players[player_id].hand:
		if state.card_def(int(uid)) == def_id:
			count += 1
	return count


static func count_def_in_play(state, player_id: int, def_id: String) -> int:
	var count := 0
	for uid in state.players[player_id].in_play:
		if state.card_def(int(uid)) == def_id:
			count += 1
	return count


static func set_role(state, player_id: int, role: String, ninja_stars: int = 0) -> void:
	var p = state.players[player_id]
	p.role = role
	p.ninja_stars = ninja_stars if role == Enums.ROLE_NINJA else 0
	p.team = CardCatalog.team_of_role(role)
	if role == Enums.ROLE_SHOGUN:
		state.shogun_id = player_id


static func set_character(state, player_id: int, char_id: String, keep_resilience: bool = false) -> void:
	var p = state.players[player_id]
	p.character = char_id
	var cdef: Dictionary = CardCatalog.get_character(char_id)
	p.max_resilience = int(cdef.get("resilience", 5))
	if not keep_resilience or p.resilience > p.max_resilience:
		p.resilience = p.max_resilience


## Makes player_id the active player in the Play phase with no pending, no weapon plays used.
static func make_active(state, player_id: int) -> void:
	state.turn.active_player_id = player_id
	state.turn.phase = Enums.PHASE_PLAY
	state.pending = {}
	state.players[player_id].weapons_played = 0


## Forces the state to be in the Play phase of prev(player_id) and strips excess hand cards,
## then ends that turn so the engine starts player_id's turn naturally.
static func prepare_turn_start(state, player_id: int, rng: RandomNumberGenerator = null) -> Dictionary:
	var prev_id: int = -1
	var idx: int = state.seat_order.find(player_id)
	var n: int = state.seat_order.size()
	prev_id = int(state.seat_order[(idx - 1 + n) % n])
	make_active(state, prev_id)
	var prev = state.players[prev_id]
	while prev.hand.size() > GameRules.HAND_LIMIT:
		var uid: int = int(prev.hand.pop_back())
		state.discard.append(uid)
	return act(state, prev_id, {"type": "end_turn"}, rng)


static func event_types(events: Array) -> Array:
	var out: Array = []
	for ev in events:
		out.append(str(ev.get("type", "")))
	return out


static func find_event(events: Array, event_type: String, fields: Dictionary = {}) -> Dictionary:
	for ev in events:
		if str(ev.get("type", "")) != event_type:
			continue
		var match_all := true
		for key in fields.keys():
			if ev.get(key, null) != fields[key]:
				match_all = false
				break
		if match_all:
			return ev
	return {}


static func count_events(events: Array, event_type: String) -> int:
	var count := 0
	for ev in events:
		if str(ev.get("type", "")) == event_type:
			count += 1
	return count


## Replaces the player's hand with cards of the given definition ids.
## Existing hand cards are returned to the deck (card conservation is preserved).
static func set_hand(state, player_id: int, defs: Array) -> void:
	var p = state.players[player_id]
	while not p.hand.is_empty():
		var old_uid: int = int(p.hand.pop_back())
		state.deck.cards.append(old_uid)
	for def_id in defs:
		give_card(state, player_id, str(def_id))


## Returns the first uid in player's hand with the given definition id, or -1.
static func hand_uid(state, player_id: int, def_id: String) -> int:
	for uid in state.players[player_id].hand:
		if state.card_def(int(uid)) == def_id:
			return int(uid)
	return -1


static func set_all_characters(state, char_id: String) -> void:
	for pid in state.seat_order:
		set_character(state, int(pid), char_id)


## role_specs: Array of role ids or [role_id, ninja_stars] per seat.
static func set_roles(state, role_specs: Array) -> void:
	for i in state.seat_order.size():
		var pid: int = int(state.seat_order[i])
		var spec: Variant = role_specs[i]
		if typeof(spec) == TYPE_ARRAY:
			set_role(state, pid, str(spec[0]), int(spec[1]))
		else:
			set_role(state, pid, str(spec), 0)


## Deterministic fingerprint of the whole authoritative state, used to verify that
## rejected actions do not mutate anything.
static func fingerprint(state) -> String:
	var players_snap: Array = []
	for pid in state.seat_order:
		var p = state.players[pid]
		players_snap.append({
			"id": p.player_id, "role": p.role, "stars": p.ninja_stars, "team": p.team,
			"char": p.character, "res": p.resilience, "max": p.max_resilience, "honor": p.honor,
			"hand": p.hand.duplicate(), "in_play": p.in_play.duplicate(), "wp": p.weapons_played,
		})
	var data: Dictionary = {
		"rev": state.revision, "status": state.status,
		"turn": [state.turn.active_player_id, state.turn.phase, state.turn.turn_number],
		"pending": state.pending, "deck": state.deck.cards.duplicate(), "discard": state.discard.duplicate(),
		"players": players_snap, "events": state.event_log.size(),
		"result": not state.result.is_empty(), "final_defeat": state.final_defeat,
	}
	return JSON.stringify(data)
