extends RefCounted
## GameEngine: public facade of the game rules (docs/architecture.md §3.1–3.4).
## Pure rules: no network, no UI, no global RNG, no class_name.
##
##   static start_game(players, rng) -> {state, events, ok, code, message}
##   static apply_action(state, player_id, action, rng) -> ActionResult
##   static get_pending_options(state, player_id) -> Array[String]
##
## Rule specification: docs/game-rules.md.

const Enums = preload("res://scripts/shared/enums/game_enums.gd")
const Events = preload("res://scripts/shared/events/game_events.gd")
const NetworkProtocol = preload("res://scripts/network/network_protocol.gd")
const CardCatalog = preload("res://scripts/game/core/card_catalog.gd")
const Card = preload("res://scripts/game/core/card.gd")
const PlayerState = preload("res://scripts/game/core/player_state.gd")
const GameState = preload("res://scripts/game/core/game_state.gd")
const ActionParser = preload("res://scripts/game/actions/action_parser.gd")
const ActionResult = preload("res://scripts/game/actions/action_result.gd")
const GameRules = preload("res://scripts/game/rules/game_rules.gd")
const CardEffects = preload("res://scripts/game/effects/card_effects.gd")
const VictorySystem = preload("res://scripts/game/victory/victory_system.gd")

## Safety fuse for chained automatic turn passes (a real game ends by Honor long before).
const AUTO_PASS_FUSE := 512

# Engine instance state (one instance is used per start_game / apply_action call).
var state: GameState = null
var rng: RandomNumberGenerator = null
var events: Array = []
var _auto_loop_active := false


# =====================================================================================
# STATIC FACADE
# =====================================================================================

## Creates a new game.
## players: Array of {"player_id": int, "name": String} in seat order (seat = index), 3..7 entries.
## allow_fewer_players relaxes the lower bound to 1 (admin test matches, docs/game-rules.md §2.1).
static func start_game(players: Array, rng: RandomNumberGenerator, allow_fewer_players: bool = false) -> Dictionary:
	if rng == null:
		return {"state": null, "events": [], "ok": false, "code": NetworkProtocol.ERR_INVALID_PAYLOAD, "message": "Не передан генератор случайных чисел."}
	var n: int = players.size()
	var min_players: int = 1 if allow_fewer_players else NetworkProtocol.MIN_PLAYERS
	if n < min_players or n > NetworkProtocol.MAX_PLAYERS:
		var count_msg := "Нужно от 3 до 7 игроков."
		if allow_fewer_players:
			count_msg = "Для тестовой партии нужно от 1 до 7 игроков."
		return {"state": null, "events": [], "ok": false, "code": NetworkProtocol.ERR_INVALID_PAYLOAD, "message": count_msg}
	var seen_ids: Dictionary = {}
	for i in n:
		var entry: Variant = players[i]
		if typeof(entry) != TYPE_DICTIONARY:
			return {"state": null, "events": [], "ok": false, "code": NetworkProtocol.ERR_INVALID_PAYLOAD, "message": "Некорректные данные игрока."}
		var src: Dictionary = entry
		if typeof(src.get("player_id", null)) != TYPE_INT or typeof(src.get("name", null)) != TYPE_STRING:
			return {"state": null, "events": [], "ok": false, "code": NetworkProtocol.ERR_INVALID_PAYLOAD, "message": "Некорректные данные игрока."}
		var pid: int = int(src["player_id"])
		if pid <= 0 or seen_ids.has(pid):
			return {"state": null, "events": [], "ok": false, "code": NetworkProtocol.ERR_INVALID_PAYLOAD, "message": "Некорректный идентификатор игрока."}
		seen_ids[pid] = true

	var eng = new()
	eng.rng = rng
	eng.events = []
	var st := GameState.new()
	eng.state = st
	st.player_count = n

	for i in n:
		var src2: Dictionary = players[i]
		var ps := PlayerState.new()
		ps.player_id = int(src2["player_id"])
		ps.name = str(src2["name"])
		ps.seat = i
		st.players[ps.player_id] = ps
		st.seat_order.append(ps.player_id)

	# --- Roles (shuffled; ninja stars drawn from 1..3) ---
	var role_set: Dictionary = CardCatalog.ROLE_SETS[n]
	var star_pool: Array = CardCatalog.NINJA_STARS.duplicate()
	CardCatalog.shuffle_array(star_pool, rng)
	var role_entries: Array = []
	for i in int(role_set["shogun"]):
		role_entries.append({"role": Enums.ROLE_SHOGUN, "stars": 0})
	for i in int(role_set["samurai"]):
		role_entries.append({"role": Enums.ROLE_SAMURAI, "stars": 0})
	for i in int(role_set["ninja"]):
		role_entries.append({"role": Enums.ROLE_NINJA, "stars": int(star_pool[i % star_pool.size()])})
	for i in int(role_set["ronin"]):
		role_entries.append({"role": Enums.ROLE_RONIN, "stars": 0})
	CardCatalog.shuffle_array(role_entries, rng)
	for i in n:
		var ps2 = st.players[st.seat_order[i]]
		var re: Dictionary = role_entries[i]
		ps2.role = str(re["role"])
		ps2.ninja_stars = int(re["stars"])
		ps2.team = CardCatalog.team_of_role(ps2.role)
		if ps2.role == Enums.ROLE_SHOGUN:
			st.shogun_id = ps2.player_id

	# --- Characters (shuffled, one per player, face up) ---
	var char_pool: Array = CardCatalog.CHARACTER_IDS.duplicate()
	CardCatalog.shuffle_array(char_pool, rng)
	for i in n:
		var ps3 = st.players[st.seat_order[i]]
		ps3.character = str(char_pool[i])
		var cdef: Dictionary = CardCatalog.get_character(ps3.character)
		ps3.max_resilience = int(cdef.get("resilience", 5))
		ps3.resilience = ps3.max_resilience
		ps3.honor = CardCatalog.starting_honor(n, ps3.role == Enums.ROLE_SHOGUN)
		ps3.weapons_played = 0
		ps3.connected = true

	# --- Deck (90 cards, shuffled; top is the end of the array) ---
	var deck_list: Array = CardCatalog.build_initial_deck(rng)
	for entry in deck_list:
		var info: Dictionary = entry
		var c := Card.new(int(info["uid"]), str(info["def"]))
		st.cards[c.uid] = c
		st.deck.push_top(c.uid)

	# --- Starting hands: clockwise from the Shogun ---
	var shogun_seat: int = st.seat_index(st.shogun_id)
	for offset in n:
		var pid2: int = int(st.seat_order[(shogun_seat + offset) % n])
		var hand_size: int = CardCatalog.initial_hand_size(n, offset)
		for k in hand_size:
			var uid: int = st.deck.draw()
			if uid >= 0:
				st.players[pid2].hand.append(uid)

	st.status = Enums.STATUS_IN_PROGRESS
	st.revision = 1
	st.pending = {}
	st.result = {}
	st.final_defeat = {}

	eng.emit_event(Events.GAME_STARTED, {"player_count": n, "shogun_id": st.shogun_id})
	# Automatically starts the Shogun's first turn (Recover -> Bushido -> Draw -> Play / pending).
	eng.begin_turn(st.shogun_id)
	return {"state": st, "events": eng.events.duplicate(), "ok": true, "code": "", "message": ""}


## Applies one client action. On failure the state is NOT modified.
static func apply_action(state: GameState, player_id: int, action: Variant, rng: RandomNumberGenerator) -> Dictionary:
	if state == null:
		return ActionResult.failure(NetworkProtocol.ERR_INVALID_PAYLOAD, "Нет игрового состояния.")
	if not state.has_player(player_id):
		return ActionResult.failure(NetworkProtocol.ERR_INVALID_TARGET, "Игрок не найден в партии.", state)
	if state.status == Enums.STATUS_FINISHED:
		return ActionResult.failure(NetworkProtocol.ERR_GAME_OVER, NetworkProtocol.describe_error(NetworkProtocol.ERR_GAME_OVER), state)
	var parsed: Dictionary = ActionParser.parse(action)
	if not parsed["ok"]:
		return ActionResult.failure(str(parsed["code"]), str(parsed["message"]), state)
	var eng = new()
	eng.state = state
	eng.events = []
	if rng != null:
		eng.rng = rng
	else:
		eng.rng = RandomNumberGenerator.new()
	var outcome: Dictionary = eng.execute(player_id, parsed["action"])
	if not outcome["ok"]:
		return ActionResult.failure(str(outcome["code"]), str(outcome["message"]), state)
	state.revision += 1
	return ActionResult.success(state, eng.events)


## Allowed RESPOND.decision values for player_id ([] when nothing is expected from them).
static func get_pending_options(state: GameState, player_id: int) -> Array:
	if state == null or state.pending.is_empty():
		return []
	if int(state.pending.get("actor_id", -1)) != player_id:
		return []
	var player: Variant = state.get_player(player_id)
	if player == null:
		return []
	var options: Array = []
	match str(state.pending.get("type", "")):
		Enums.PENDING_PARRY:
			if GameRules.has_parry_card(state, player):
				options.append(Enums.DECISION_PARRY)
			if GameRules.can_weapon_parry(state, player):
				options.append(Enums.DECISION_WEAPON_PARRY)
			options.append(Enums.DECISION_DECLINE)
		Enums.PENDING_BATTLE_CRY:
			if GameRules.has_parry_card(state, player):
				options.append(Enums.DECISION_PARRY)
			if GameRules.can_weapon_parry(state, player):
				options.append(Enums.DECISION_WEAPON_PARRY)
			options.append(Enums.DECISION_TAKE_WOUND)
		Enums.PENDING_JUJUTSU:
			if GameRules.has_weapon_in_hand(state, player):
				options.append(Enums.DECISION_DISCARD_WEAPON)
			options.append(Enums.DECISION_TAKE_WOUND)
		Enums.PENDING_BUSHIDO:
			if GameRules.has_weapon_in_hand(state, player):
				options.append(Enums.DECISION_DISCARD_WEAPON)
			options.append(Enums.DECISION_LOSE_HONOR)
		Enums.PENDING_IEYASU_DRAW:
			options.append(Enums.DECISION_TAKE_DISCARD)
			options.append(Enums.DECISION_DRAW_DECK)
	return options


# =====================================================================================
# ENGINE HELPERS (instance)
# =====================================================================================

func _ok() -> Dictionary:
	return {"ok": true, "code": "", "message": ""}


func _fail(code: String, message: String) -> Dictionary:
	return {"ok": false, "code": code, "message": message}


func emit_event(event_type: String, fields: Dictionary = {}) -> Dictionary:
	var ev: Dictionary = {"type": event_type}
	for key in fields.keys():
		ev[key] = fields[key]
	events.append(ev)
	state.event_log.append(ev)
	return ev


# =====================================================================================
# ACTION DISPATCH (instance)
# =====================================================================================

func execute(player_id: int, action: Dictionary) -> Dictionary:
	var action_type: String = str(action.get("type", ""))
	if not state.pending.is_empty():
		if action_type != Enums.ACTION_RESPOND:
			return _fail(NetworkProtocol.ERR_PENDING_RESPONSE, NetworkProtocol.describe_error(NetworkProtocol.ERR_PENDING_RESPONSE))
		if int(state.pending.get("actor_id", -1)) != player_id:
			return _fail(NetworkProtocol.ERR_NOT_PENDING_ACTOR, NetworkProtocol.describe_error(NetworkProtocol.ERR_NOT_PENDING_ACTOR))
		return _execute_respond(player_id, action)
	match action_type:
		Enums.ACTION_PLAY_CARD, Enums.ACTION_USE_ABILITY, Enums.ACTION_END_TURN, Enums.ACTION_DISCARD_CARD:
			pass
		Enums.ACTION_RESPOND:
			return _fail(NetworkProtocol.ERR_NOT_APPLICABLE, "Сейчас нет ожидаемого ответа.")
		_:
			return _fail(NetworkProtocol.ERR_UNKNOWN_ACTION, NetworkProtocol.describe_error(NetworkProtocol.ERR_UNKNOWN_ACTION))
	if state.turn.active_player_id != player_id:
		return _fail(NetworkProtocol.ERR_NOT_YOUR_TURN, NetworkProtocol.describe_error(NetworkProtocol.ERR_NOT_YOUR_TURN))
	match action_type:
		Enums.ACTION_PLAY_CARD:
			if state.turn.phase != Enums.PHASE_PLAY:
				return _fail(NetworkProtocol.ERR_NOT_APPLICABLE, "Карты можно играть только в фазе игры.")
			return _execute_play_card(player_id, action)
		Enums.ACTION_USE_ABILITY:
			if state.turn.phase != Enums.PHASE_PLAY:
				return _fail(NetworkProtocol.ERR_ABILITY_UNAVAILABLE, "Способность доступна только в фазе игры.")
			return _execute_use_ability(player_id, action)
		Enums.ACTION_END_TURN:
			return _execute_end_turn(player_id)
		Enums.ACTION_DISCARD_CARD:
			return _execute_discard_card(player_id, action)
	return _fail(NetworkProtocol.ERR_UNKNOWN_ACTION, NetworkProtocol.describe_error(NetworkProtocol.ERR_UNKNOWN_ACTION))


func _execute_play_card(player_id: int, action: Dictionary) -> Dictionary:
	var player = state.players[player_id]
	var card_uid: int = int(action.get("card_uid", -1))
	var card: Variant = state.cards.get(card_uid, null)
	if card == null or not player.has_card_in_hand(card_uid):
		return _fail(NetworkProtocol.ERR_CARD_NOT_IN_HAND, NetworkProtocol.describe_error(NetworkProtocol.ERR_CARD_NOT_IN_HAND))
	var outcome: Dictionary = CardEffects.play_card(self, player, action)
	if outcome.get("ok", false) and state.pending.is_empty() and state.turn.phase == Enums.PHASE_PLAY:
		_maybe_auto_end_play_phase()
	return outcome


func _execute_use_ability(player_id: int, action: Dictionary) -> Dictionary:
	var player = state.players[player_id]
	var ability: String = str(action.get("ability", ""))
	if ability != Enums.ABILITY_NOBUNAGA_DRAW or player.character != Enums.CHAR_NOBUNAGA:
		return _fail(NetworkProtocol.ERR_ABILITY_UNAVAILABLE, "Способность недоступна для этого персонажа.")
	if state.turn.phase != Enums.PHASE_PLAY:
		return _fail(NetworkProtocol.ERR_ABILITY_UNAVAILABLE, "Способность доступна только в фазе игры.")
	if player.resilience < 2:
		return _fail(NetworkProtocol.ERR_ABILITY_UNAVAILABLE, "Нельзя сбросить последний пункт стойкости.")
	# --- mutate ---
	player.resilience -= 1
	emit_event(Events.RESILIENCE_DISCARDED, {"player_id": player_id, "amount": 1, "resilience_left": player.resilience})
	draw_cards(player_id, 1)
	if state.pending.is_empty() and state.turn.phase == Enums.PHASE_PLAY:
		_maybe_auto_end_play_phase()
	return _ok()


func _execute_end_turn(player_id: int) -> Dictionary:
	var player = state.players[player_id]
	if state.turn.phase == Enums.PHASE_PLAY:
		if player.hand.size() > GameRules.HAND_LIMIT:
			state.turn.phase = Enums.PHASE_DISCARD
			emit_event(Events.PHASE_CHANGED, {"player_id": player_id, "phase": Enums.PHASE_DISCARD})
			return _ok()
		finish_turn()
		return _ok()
	if state.turn.phase == Enums.PHASE_DISCARD:
		if player.hand.size() > GameRules.HAND_LIMIT:
			return _fail(NetworkProtocol.ERR_HAND_TOO_LARGE, NetworkProtocol.describe_error(NetworkProtocol.ERR_HAND_TOO_LARGE))
		finish_turn()
		return _ok()
	return _fail(NetworkProtocol.ERR_NOT_APPLICABLE, "Сейчас нельзя завершить ход.")


func _execute_discard_card(player_id: int, action: Dictionary) -> Dictionary:
	if state.turn.phase != Enums.PHASE_DISCARD:
		return _fail(NetworkProtocol.ERR_INVALID_DISCARD, "Сброс карт доступен только в фазе сброса.")
	var player = state.players[player_id]
	if player.hand.size() <= GameRules.HAND_LIMIT:
		return _fail(NetworkProtocol.ERR_INVALID_DISCARD, "В руке не больше 7 карт — сбрасывать нечего.")
	var card_uid: int = int(action.get("card_uid", -1))
	if card_uid <= 0 or not player.has_card_in_hand(card_uid):
		return _fail(NetworkProtocol.ERR_CARD_NOT_IN_HAND, NetworkProtocol.describe_error(NetworkProtocol.ERR_CARD_NOT_IN_HAND))
	# --- mutate ---
	player.remove_from_hand(card_uid)
	state.discard.append(card_uid)
	emit_event(Events.CARD_DISCARDED, {"player_id": player_id, "card": state.card_ref(card_uid), "reason": Events.DISCARD_EXCESS})
	if player.hand.size() <= GameRules.HAND_LIMIT:
		finish_turn()
	return _ok()


# =====================================================================================
# TURN / PHASE FLOW
# =====================================================================================

func finish_turn() -> void:
	var player_id: int = state.turn.active_player_id
	emit_event(Events.TURN_ENDED, {"player_id": player_id})
	var next_id: int = GameRules.player_to_left(state, player_id)
	begin_turn(next_id)


## Starts a player's turn: Recover -> Bushido check -> Draw -> Play (may stop at a pending reply).
func begin_turn(player_id: int) -> void:
	var player = state.players[player_id]
	state.turn.active_player_id = player_id
	state.turn.turn_number += 1
	state.turn.phase = Enums.PHASE_RECOVER
	player.weapons_played = 0
	emit_event(Events.TURN_STARTED, {"player_id": player_id, "turn_number": state.turn.turn_number})
	emit_event(Events.PHASE_CHANGED, {"player_id": player_id, "phase": Enums.PHASE_RECOVER})

	# --- Recover phase: restore full Resilience if defeated ---
	if player.resilience <= 0:
		player.resilience = player.max_resilience
		emit_event(Events.RECOVERED, {"player_id": player_id, "amount": player.max_resilience})

	# --- Bushido check at the end of Recover ---
	var bushido_info: Dictionary = GameRules.find_bushido(state)
	if bushido_info.is_empty() or int(bushido_info["owner_id"]) != player_id:
		_start_draw_phase(player_id)
		return
	var bushido_uid: int = int(bushido_info["uid"])
	var flipped_uid: int = take_top_card_for_flip()
	if state.is_finished():
		return
	if flipped_uid < 0:
		# Nothing to flip (deck and discard both empty): just pass Bushido left (assumption #10).
		_pass_bushido(player_id, bushido_uid)
		_start_draw_phase(player_id)
		return
	state.discard.append(flipped_uid)
	var flipped_def: String = state.card_def(flipped_uid)
	emit_event(Events.BUSHIDO_FLIPPED, {"player_id": player_id, "card": state.card_ref(flipped_uid)})
	var flipped_card: Variant = state.cards.get(flipped_uid, null)
	if flipped_card != null and flipped_card.is_weapon():
		state.pending = {
			"type": Enums.PENDING_BUSHIDO,
			"actor_id": player_id,
			"ctx": {
				"player_id": player_id,
				"bushido_uid": bushido_uid,
				"flipped_uid": flipped_uid,
				"flipped_def": flipped_def,
			},
		}
		return
	_pass_bushido(player_id, bushido_uid)
	_start_draw_phase(player_id)


func _pass_bushido(from_id: int, bushido_uid: int) -> void:
	var from_player = state.players[from_id]
	var to_id: int = GameRules.player_to_left(state, from_id)
	var to_player = state.players[to_id]
	from_player.remove_from_play(bushido_uid)
	to_player.in_play.append(bushido_uid)
	emit_event(Events.BUSHIDO_PASSED, {"from_id": from_id, "to_id": to_id})


func _start_draw_phase(player_id: int) -> void:
	if state.is_finished():
		return
	var player = state.players[player_id]
	state.turn.phase = Enums.PHASE_DRAW
	emit_event(Events.PHASE_CHANGED, {"player_id": player_id, "phase": Enums.PHASE_DRAW})
	var draws: int = GameRules.draw_count(state, player)
	# Ieyasu: may take the top discard card as the first draw, if the discard pile is not empty.
	if player.character == Enums.CHAR_IEYASU and not state.discard.is_empty():
		state.pending = {
			"type": Enums.PENDING_IEYASU_DRAW,
			"actor_id": player_id,
			"ctx": {"player_id": player_id, "draws": draws, "discard_top_uid": state.discard_top_uid()},
		}
		return
	draw_cards(player_id, draws)
	if state.is_finished():
		return
	_start_play_phase(player_id)


func _start_play_phase(player_id: int) -> void:
	if state.is_finished():
		return
	state.turn.phase = Enums.PHASE_PLAY
	emit_event(Events.PHASE_CHANGED, {"player_id": player_id, "phase": Enums.PHASE_PLAY})
	_maybe_auto_end_play_phase()


## [И] Auto-pass (docs/game-rules.md §3.3): while the active player is in the
## Play phase, has nothing pending and has no legal Play action (no playable
## card and no usable ability), end their turn immediately. If the hand is over
## the limit the turn goes to Discard (the player still chooses the discards);
## otherwise the next player's turn begins and the check repeats. The loop is
## iterative and guarded by AUTO_PASS_FUSE so a pathological state cannot hang.
func _maybe_auto_end_play_phase() -> void:
	if _auto_loop_active or state.is_finished():
		return
	_auto_loop_active = true
	var passes := 0
	while not state.is_finished() and state.pending.is_empty() and state.turn.phase == Enums.PHASE_PLAY:
		var active_id: int = state.turn.active_player_id
		var player = state.players[active_id]
		if GameRules.has_play_option(state, player):
			break
		passes += 1
		if passes > AUTO_PASS_FUSE:
			break
		emit_event(Events.TURN_AUTO_PASSED, {"player_id": active_id})
		if player.hand.size() > GameRules.HAND_LIMIT:
			state.turn.phase = Enums.PHASE_DISCARD
			emit_event(Events.PHASE_CHANGED, {"player_id": active_id, "phase": Enums.PHASE_DISCARD})
			break
		finish_turn()
	_auto_loop_active = false


# =====================================================================================
# DECK / DRAWING
# =====================================================================================

## Reshuffles the discard pile into the deck and applies "End of the Deck" Honor loss.
## Returns false if there is nothing to reshuffle. May finish the game (Victory of Honor).
func _reshuffle_discard() -> bool:
	if state.discard.is_empty():
		return false
	var new_deck: Array = state.discard.duplicate()
	state.discard.clear()
	CardCatalog.shuffle_array(new_deck, rng)
	state.deck.cards = new_deck
	emit_event(Events.DECK_RESHUFFLED, {"deck_count": state.deck.size()})
	var zero_honor := false
	for pid in state.seat_order:
		var p = state.players[pid]
		p.honor = maxi(0, p.honor - 1)
		emit_event(Events.HONOR_LOST, {"player_id": int(pid), "amount": 1, "reason": Events.HONOR_REASON_DECK, "honor_left": p.honor})
		if p.honor <= 0:
			zero_honor = true
	if zero_honor:
		# Simultaneous Honor loss: Victory of Honor, no Deadly Strike (nobody was defeated by a player).
		finish_game(Enums.REASON_VICTORY_OF_HONOR, {})
	return true


## Draws `count` cards for player_id one by one (may reshuffle and end the game).
## Returns the number of cards actually drawn.
func draw_cards(player_id: int, count: int) -> int:
	var batch := 0
	var total := 0
	for i in count:
		if state.is_finished():
			break
		if state.deck.is_empty():
			if batch > 0:
				emit_event(Events.CARD_DRAWN, {"player_id": player_id, "count": batch})
				batch = 0
			if not _reshuffle_discard():
				break
			if state.is_finished():
				break
		var uid: int = state.deck.draw()
		if uid < 0:
			break
		state.players[player_id].hand.append(uid)
		batch += 1
		total += 1
	if batch > 0:
		emit_event(Events.CARD_DRAWN, {"player_id": player_id, "count": batch})
	return total


## Takes (flips) the top card of the deck for the Bushido check. Returns -1 if none.
func take_top_card_for_flip() -> int:
	if state.deck.is_empty():
		if not _reshuffle_discard():
			return -1
		if state.is_finished():
			return -1
		if state.deck.is_empty():
			return -1
	return state.deck.draw()


# =====================================================================================
# WOUNDS / DEFEAT / GAME END
# =====================================================================================

## Applies wounds, handles defeat, Honor transfer, Deadly Strike information and game end.
## Returns {wounds, rp_lost, rp_left, defeated, honor_to, game_finished}.
func deal_wounds(target_id: int, source_id: int, source_type: String, amount: int) -> Dictionary:
	var target = state.players[target_id]
	var source = state.players[source_id]
	var info: Dictionary = {
		"wounds": amount,
		"rp_lost": 0,
		"rp_left": target.resilience,
		"defeated": false,
		"honor_to": 0,
		"game_finished": false,
	}
	if amount <= 0 or target.resilience <= 0:
		return info
	var lost: int = mini(amount, target.resilience)
	target.resilience -= lost
	info["rp_lost"] = lost
	info["rp_left"] = target.resilience
	emit_event(Events.WOUNDS_DEALT, {
		"source_id": source_id,
		"target_id": target_id,
		"source_type": source_type,
		"wounds": amount,
		"rp_lost": lost,
		"rp_left": target.resilience,
	})
	if target.resilience > 0:
		return info

	# --- Player defeated: 1 Honor goes to the player who defeated them ---
	info["defeated"] = true
	emit_event(Events.PLAYER_DEFEATED, {"player_id": target_id, "by_player_id": source_id})
	if target.honor > 0:
		target.honor -= 1
		source.honor += 1
		info["honor_to"] = 1
	emit_event(Events.HONOR_TRANSFERRED, {"from_id": target_id, "to_id": source_id, "amount": 1, "reason": Events.HONOR_TRANSFER_DEFEAT})

	# 1) Victory of Honor check has priority over Swordmaster.
	if target.honor <= 0:
		finish_game(Enums.REASON_VICTORY_OF_HONOR, {"defeated_id": target_id, "by_id": source_id})
		info["game_finished"] = true
		return info

	# 2) Victory of the Swordmaster: only one player left with Resilience > 0
	# (not in 3-player games; 2-player admin test matches count as a duel).
	if state.player_count == 2 or state.player_count >= 4:
		var alive: Array = GameRules.survivors(state)
		if alive.size() <= 1:
			if target.team == source.team:
				# Defeated by an ally: Swordmaster is not awarded; scored as Victory of Honor with Deadly Strike.
				finish_game(Enums.REASON_VICTORY_OF_HONOR, {"defeated_id": target_id, "by_id": source_id})
			else:
				finish_game(Enums.REASON_VICTORY_OF_SWORDMASTER, {})
			info["game_finished"] = true
	return info


## Weapon attack that was not parried: attack_resolved -> wounds -> Ushiwaka / Tomoe draws.
func resolve_attack_hit(ctx: Dictionary) -> void:
	var attacker_id: int = int(ctx["attacker_id"])
	var target_id: int = int(ctx["target_id"])
	var damage: int = int(ctx["damage"])
	var target = state.players[target_id]
	var will_lose: int = mini(damage, target.resilience)
	var will_be_defeated: bool = target.resilience - will_lose <= 0
	emit_event(Events.ATTACK_RESOLVED, {
		"attacker_id": attacker_id,
		"target_id": target_id,
		"parried": false,
		"wounds": damage,
		"rp_lost": will_lose,
		"defeated": will_be_defeated,
	})
	var info: Dictionary = deal_wounds(target_id, attacker_id, Events.SOURCE_WEAPON, damage)
	if state.is_finished():
		return
	# Ushiwaka: draws 1 card per Resilience actually lost from a Weapon attack.
	if target.character == Enums.CHAR_USHIWAKA and int(info.get("rp_lost", 0)) > 0:
		draw_cards(target_id, int(info["rp_lost"]))
		if state.is_finished():
			return
	# Tomoe: draws 1 card after a successful Weapon attack (even if the target was defeated, unless the game ended).
	var attacker = state.players[attacker_id]
	if attacker.character == Enums.CHAR_TOMOE:
		draw_cards(attacker_id, 1)


func resolve_attack_parried(ctx: Dictionary) -> void:
	emit_event(Events.ATTACK_RESOLVED, {
		"attacker_id": int(ctx["attacker_id"]),
		"target_id": int(ctx["target_id"]),
		"parried": true,
		"wounds": 0,
		"rp_lost": 0,
		"defeated": false,
	})


## Finishes the game: VictorySystem computes the Result. Safe to call once.
func finish_game(reason: String, final_defeat: Dictionary) -> void:
	if state.is_finished():
		return
	state.final_defeat = final_defeat.duplicate()
	state.pending = {}
	var result: Dictionary = VictorySystem.build_result(state, reason)
	state.status = Enums.STATUS_FINISHED
	state.result = result
	emit_event(Events.GAME_FINISHED, {"reason": reason, "winner_team": str(result.get("winner_team", ""))})


# =====================================================================================
# RESPOND HANDLERS
# =====================================================================================

func _execute_respond(player_id: int, action: Dictionary) -> Dictionary:
	var pending: Dictionary = state.pending
	var pending_type: String = str(pending.get("type", ""))
	var ctx: Dictionary = pending.get("ctx", {})
	var player = state.players[player_id]
	var decision: String = str(action.get("decision", ""))
	var card_uid: int = int(action.get("card_uid", -1))
	match pending_type:
		Enums.PENDING_PARRY:
			return _respond_parry(player, ctx, decision, card_uid)
		Enums.PENDING_BATTLE_CRY:
			return _respond_group(player, ctx, decision, card_uid, Enums.PENDING_BATTLE_CRY, Events.SOURCE_BATTLE_CRY)
		Enums.PENDING_JUJUTSU:
			return _respond_group(player, ctx, decision, card_uid, Enums.PENDING_JUJUTSU, Events.SOURCE_JUJUTSU)
		Enums.PENDING_BUSHIDO:
			return _respond_bushido(player, ctx, decision, card_uid)
		Enums.PENDING_IEYASU_DRAW:
			return _respond_ieyasu(player, decision)
	return _fail(NetworkProtocol.ERR_INVALID_DECISION, "Неизвестный тип ожидаемого ответа.")


func _respond_parry(player, ctx: Dictionary, decision: String, card_uid: int) -> Dictionary:
	# --- validate ---
	match decision:
		Enums.DECISION_PARRY:
			if not player.has_card_in_hand(card_uid):
				return _fail(NetworkProtocol.ERR_CARD_NOT_IN_HAND, NetworkProtocol.describe_error(NetworkProtocol.ERR_CARD_NOT_IN_HAND))
			var c1: Variant = state.cards.get(card_uid, null)
			if c1 == null or c1.effect() != Enums.EFFECT_PARRY:
				return _fail(NetworkProtocol.ERR_INVALID_DECISION, "Эта карта не является «Парированием».")
		Enums.DECISION_WEAPON_PARRY:
			if player.character != Enums.CHAR_HANZO:
				return _fail(NetworkProtocol.ERR_INVALID_DECISION, "Только Хандзо может парировать Оружием.")
			if player.hand.size() < 2:
				return _fail(NetworkProtocol.ERR_INVALID_DECISION, "Хандзо не может парировать Оружием, если это единственная карта в руке.")
			if not player.has_card_in_hand(card_uid):
				return _fail(NetworkProtocol.ERR_CARD_NOT_IN_HAND, NetworkProtocol.describe_error(NetworkProtocol.ERR_CARD_NOT_IN_HAND))
			var c2: Variant = state.cards.get(card_uid, null)
			if c2 == null or not c2.is_weapon():
				return _fail(NetworkProtocol.ERR_INVALID_DECISION, "Для парирования Оружием нужна карта Оружия из руки.")
		Enums.DECISION_DECLINE:
			pass
		_:
			return _fail(NetworkProtocol.ERR_INVALID_DECISION, NetworkProtocol.describe_error(NetworkProtocol.ERR_INVALID_DECISION))

	# --- mutate ---
	state.pending = {}
	if decision == Enums.DECISION_DECLINE:
		resolve_attack_hit(ctx)
		_maybe_auto_end_play_phase()
		return _ok()
	var is_weapon_parry: bool = decision == Enums.DECISION_WEAPON_PARRY
	var played_ref: Dictionary = state.card_ref(card_uid)
	player.remove_from_hand(card_uid)
	state.discard.append(card_uid)
	emit_event(Events.PARRY_PLAYED, {"player_id": player.player_id, "card": played_ref, "weapon_parry": is_weapon_parry})
	emit_event(Events.CARD_DISCARDED, {
		"player_id": player.player_id,
		"card": played_ref,
		"reason": Events.DISCARD_WEAPON_PARRY if is_weapon_parry else Events.DISCARD_PARRY,
	})
	resolve_attack_parried(ctx)
	_maybe_auto_end_play_phase()
	return _ok()


func _respond_group(player, ctx: Dictionary, decision: String, card_uid: int, pending_type: String, source_type: String) -> Dictionary:
	var is_battle_cry: bool = pending_type == Enums.PENDING_BATTLE_CRY
	var source_id: int = int(ctx.get("source_id", -1))
	var played_ref: Dictionary = {}

	# --- validate before any mutation ---
	match decision:
		Enums.DECISION_TAKE_WOUND:
			pass
		Enums.DECISION_PARRY:
			if not is_battle_cry:
				return _fail(NetworkProtocol.ERR_INVALID_DECISION, NetworkProtocol.describe_error(NetworkProtocol.ERR_INVALID_DECISION))
			if not player.has_card_in_hand(card_uid):
				return _fail(NetworkProtocol.ERR_CARD_NOT_IN_HAND, NetworkProtocol.describe_error(NetworkProtocol.ERR_CARD_NOT_IN_HAND))
			var c1: Variant = state.cards.get(card_uid, null)
			if c1 == null or c1.effect() != Enums.EFFECT_PARRY:
				return _fail(NetworkProtocol.ERR_INVALID_DECISION, "Эта карта не является «Парированием».")
			played_ref = c1.ref()
		Enums.DECISION_WEAPON_PARRY:
			if not is_battle_cry:
				return _fail(NetworkProtocol.ERR_INVALID_DECISION, NetworkProtocol.describe_error(NetworkProtocol.ERR_INVALID_DECISION))
			if player.character != Enums.CHAR_HANZO:
				return _fail(NetworkProtocol.ERR_INVALID_DECISION, "Только Хандзо может парировать Оружием.")
			if player.hand.size() < 2:
				return _fail(NetworkProtocol.ERR_INVALID_DECISION, "Хандзо не может парировать Оружием, если это единственная карта в руке.")
			if not player.has_card_in_hand(card_uid):
				return _fail(NetworkProtocol.ERR_CARD_NOT_IN_HAND, NetworkProtocol.describe_error(NetworkProtocol.ERR_CARD_NOT_IN_HAND))
			var c2: Variant = state.cards.get(card_uid, null)
			if c2 == null or not c2.is_weapon():
				return _fail(NetworkProtocol.ERR_INVALID_DECISION, "Для парирования Оружием нужна карта Оружия из руки.")
			played_ref = c2.ref()
		Enums.DECISION_DISCARD_WEAPON:
			if is_battle_cry:
				return _fail(NetworkProtocol.ERR_INVALID_DECISION, NetworkProtocol.describe_error(NetworkProtocol.ERR_INVALID_DECISION))
			if not player.has_card_in_hand(card_uid):
				return _fail(NetworkProtocol.ERR_CARD_NOT_IN_HAND, NetworkProtocol.describe_error(NetworkProtocol.ERR_CARD_NOT_IN_HAND))
			var c3: Variant = state.cards.get(card_uid, null)
			if c3 == null or not c3.is_weapon():
				return _fail(NetworkProtocol.ERR_INVALID_DECISION, "Для ответа на «Дзюдзюцу» нужно сбросить карту Оружия из руки.")
			played_ref = c3.ref()
		_:
			return _fail(NetworkProtocol.ERR_INVALID_DECISION, NetworkProtocol.describe_error(NetworkProtocol.ERR_INVALID_DECISION))

	# --- mutate ---
	if decision == Enums.DECISION_TAKE_WOUND:
		deal_wounds(player.player_id, source_id, source_type, 1)
	else:
		player.remove_from_hand(card_uid)
		state.discard.append(card_uid)
		if decision == Enums.DECISION_DISCARD_WEAPON:
			emit_event(Events.CARD_DISCARDED, {"player_id": player.player_id, "card": played_ref, "reason": Events.DISCARD_JUJUTSU})
		else:
			var is_weapon_parry: bool = decision == Enums.DECISION_WEAPON_PARRY
			emit_event(Events.PARRY_PLAYED, {"player_id": player.player_id, "card": played_ref, "weapon_parry": is_weapon_parry})
			emit_event(Events.CARD_DISCARDED, {
				"player_id": player.player_id,
				"card": played_ref,
				"reason": Events.DISCARD_WEAPON_PARRY if is_weapon_parry else Events.DISCARD_PARRY,
			})
	if state.is_finished():
		return _ok()

	# --- advance the response queue ---
	var queue: Array = []
	for pid in ctx.get("queue", []):
		queue.append(int(pid))
	if not queue.is_empty():
		queue.pop_front()
	if queue.is_empty():
		state.pending = {}
	else:
		state.pending = {
			"type": pending_type,
			"actor_id": int(queue[0]),
			"ctx": {"source_id": source_id, "card_uid": int(ctx.get("card_uid", -1)), "queue": queue},
		}
	if state.pending.is_empty():
		_maybe_auto_end_play_phase()
	return _ok()


func _respond_bushido(player, ctx: Dictionary, decision: String, card_uid: int) -> Dictionary:
	# --- validate ---
	var weapon_ref: Dictionary = {}
	match decision:
		Enums.DECISION_DISCARD_WEAPON:
			if not player.has_card_in_hand(card_uid):
				return _fail(NetworkProtocol.ERR_CARD_NOT_IN_HAND, NetworkProtocol.describe_error(NetworkProtocol.ERR_CARD_NOT_IN_HAND))
			var c: Variant = state.cards.get(card_uid, null)
			if c == null or not c.is_weapon():
				return _fail(NetworkProtocol.ERR_INVALID_DECISION, "Для передачи «Бусидо» нужно сбросить карту Оружия из руки.")
			weapon_ref = c.ref()
		Enums.DECISION_LOSE_HONOR:
			pass
		_:
			return _fail(NetworkProtocol.ERR_INVALID_DECISION, NetworkProtocol.describe_error(NetworkProtocol.ERR_INVALID_DECISION))

	# --- mutate ---
	var bushido_uid: int = int(ctx.get("bushido_uid", -1))
	state.pending = {}
	if decision == Enums.DECISION_DISCARD_WEAPON:
		player.remove_from_hand(card_uid)
		state.discard.append(card_uid)
		emit_event(Events.CARD_DISCARDED, {"player_id": player.player_id, "card": weapon_ref, "reason": Events.DISCARD_BUSHIDO})
		_pass_bushido(player.player_id, bushido_uid)
		_start_draw_phase(player.player_id)
		return _ok()

	# lose_honor: 3-player Shogun never loses Honor because of Bushido (just discards it).
	var free_discard: bool = state.player_count == 3 and player.role == Enums.ROLE_SHOGUN
	if not free_discard:
		player.honor = maxi(0, player.honor - 1)
		emit_event(Events.HONOR_LOST, {"player_id": player.player_id, "amount": 1, "reason": Events.HONOR_REASON_BUSHIDO, "honor_left": player.honor})
	player.remove_from_play(bushido_uid)
	state.discard.append(bushido_uid)
	emit_event(Events.BUSHIDO_DISCARDED, {"player_id": player.player_id})
	if player.honor <= 0:
		finish_game(Enums.REASON_VICTORY_OF_HONOR, {})
		return _ok()
	_start_draw_phase(player.player_id)
	return _ok()


func _respond_ieyasu(player, decision: String) -> Dictionary:
	# --- validate ---
	if decision == Enums.DECISION_TAKE_DISCARD:
		if state.discard.is_empty():
			return _fail(NetworkProtocol.ERR_INVALID_DECISION, "Сброс пуст — взять карту нельзя.")
	elif decision != Enums.DECISION_DRAW_DECK:
		return _fail(NetworkProtocol.ERR_INVALID_DECISION, NetworkProtocol.describe_error(NetworkProtocol.ERR_INVALID_DECISION))

	# --- mutate ---
	var ctx: Dictionary = state.pending.get("ctx", {})
	var draws: int = int(ctx.get("draws", 2))
	state.pending = {}
	if decision == Enums.DECISION_TAKE_DISCARD:
		var uid: int = int(state.discard.pop_back())
		player.hand.append(uid)
		emit_event(Events.CARD_TAKEN_FROM_DISCARD, {"player_id": player.player_id, "card": state.card_ref(uid)})
		draw_cards(player.player_id, draws - 1)
	else:
		draw_cards(player.player_id, draws)
	if state.is_finished():
		return _ok()
	_start_play_phase(player.player_id)
	return _ok()
