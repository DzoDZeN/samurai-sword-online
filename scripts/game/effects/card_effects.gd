extends RefCounted
## Card and ability effect handlers, invoked by GameEngine after generic validation
## (turn, phase, pending, card is in hand). Each handler validates ALL its conditions
## BEFORE mutating the state. Instance helpers are provided by the engine object:
##   engine.state, engine.rng, engine.emit_event(type, fields), engine.draw_cards(player_id, count),
##   engine.resolve_attack_hit(ctx), engine.deal_wounds(...).
## This module never preloads game_engine.gd (avoids cyclic preloads).

const Enums = preload("res://scripts/shared/enums/game_enums.gd")
const Events = preload("res://scripts/shared/events/game_events.gd")
const NetworkProtocol = preload("res://scripts/network/network_protocol.gd")
const GameRules = preload("res://scripts/game/rules/game_rules.gd")


static func _ok() -> Dictionary:
	return {"ok": true, "code": "", "message": ""}


static func _fail(code: String, message: String) -> Dictionary:
	return {"ok": false, "code": code, "message": message}


static func _move_hand_card_to_discard(state, player, uid: int) -> void:
	player.remove_from_hand(uid)
	state.discard.append(uid)


# --- Entry point -----------------------------------------------------------------

static func play_card(engine, player, action: Dictionary) -> Dictionary:
	var state = engine.state
	var card_uid: int = int(action.get("card_uid", -1))
	var card: Variant = state.cards.get(card_uid, null)
	if card == null or not player.has_card_in_hand(card_uid):
		return _fail(NetworkProtocol.ERR_CARD_NOT_IN_HAND, NetworkProtocol.describe_error(NetworkProtocol.ERR_CARD_NOT_IN_HAND))
	match card.effect():
		Enums.EFFECT_WEAPON:
			return _play_weapon(engine, player, action, card)
		Enums.EFFECT_PARRY:
			return _fail(NetworkProtocol.ERR_PARRY_NOT_ACTIVE, "«Парирование» нельзя играть в свой ход — только в ответ на атаку или «Боевой клич».")
		Enums.EFFECT_BATTLE_CRY:
			return _play_group_card(engine, player, card, Enums.PENDING_BATTLE_CRY, Events.SOURCE_BATTLE_CRY)
		Enums.EFFECT_JUJUTSU:
			return _play_group_card(engine, player, card, Enums.PENDING_JUJUTSU, Events.SOURCE_JUJUTSU)
		Enums.EFFECT_BREATHING:
			return _play_breathing(engine, player, action, card)
		Enums.EFFECT_TEA_CEREMONY:
			return _play_tea_ceremony(engine, player, card)
		Enums.EFFECT_DAIMYO:
			return _play_daimyo(engine, player, card)
		Enums.EFFECT_DIVERSION:
			return _play_diversion(engine, player, action, card)
		Enums.EFFECT_GEISHA:
			return _play_geisha(engine, player, action, card)
		Enums.EFFECT_BUSHIDO:
			return _play_bushido(engine, player, action, card)
		Enums.EFFECT_ARMOR, Enums.EFFECT_FOCUS, Enums.EFFECT_FAST_DRAW:
			return _play_property(engine, player, action, card)
	return _fail(NetworkProtocol.ERR_NOT_APPLICABLE, "Эту карту нельзя разыграть.")


# --- Weapons -----------------------------------------------------------------------

static func _play_weapon(engine, player, action: Dictionary, card) -> Dictionary:
	var state = engine.state
	var target_id: int = int(action.get("target_id", -1))
	if target_id == player.player_id or not state.has_player(target_id):
		return _fail(NetworkProtocol.ERR_INVALID_TARGET, "Выберите другого игрока в качестве цели атаки.")
	if player.weapons_played >= GameRules.weapons_limit(state, player):
		return _fail(NetworkProtocol.ERR_WEAPON_LIMIT_REACHED, NetworkProtocol.describe_error(NetworkProtocol.ERR_WEAPON_LIMIT_REACHED))
	var target = state.players[target_id]
	if GameRules.is_harmless(target):
		return _fail(NetworkProtocol.ERR_TARGET_HARMLESS, NetworkProtocol.describe_error(NetworkProtocol.ERR_TARGET_HARMLESS))
	var difficulty: int = GameRules.attack_difficulty(state, player.player_id, target_id)
	if player.character != Enums.CHAR_KOJIRO and card.difficulty() < difficulty:
		return _fail(NetworkProtocol.ERR_TARGET_TOO_FAR, NetworkProtocol.describe_error(NetworkProtocol.ERR_TARGET_TOO_FAR))

	# --- mutate ---
	var card_ref: Dictionary = card.ref()
	_move_hand_card_to_discard(state, player, card.uid)
	player.weapons_played += 1
	engine.emit_event(Events.CARD_PLAYED, {"player_id": player.player_id, "card": card_ref, "target_id": target_id})
	var damage: int = GameRules.weapon_damage(state, player.player_id, target_id, card)
	var ctx: Dictionary = {
		"attacker_id": player.player_id,
		"target_id": target_id,
		"card_uid": card.uid,
		"damage": damage,
	}
	if GameRules.has_any_parry_option(state, target):
		state.pending = {"type": Enums.PENDING_PARRY, "actor_id": target_id, "ctx": ctx}
	else:
		# Target has no parry option at all: resolve immediately.
		engine.resolve_attack_hit(ctx)
	return _ok()


# --- Properties ---------------------------------------------------------------------

static func _play_property(engine, player, action: Dictionary, card) -> Dictionary:
	var state = engine.state
	var target_id: int = int(action.get("target_id", -1))
	if target_id != -1 and target_id != player.player_id:
		return _fail(NetworkProtocol.ERR_INVALID_TARGET, "Это свойство можно положить только перед собой.")
	# --- mutate ---
	player.remove_from_hand(card.uid)
	player.in_play.append(card.uid)
	engine.emit_event(Events.CARD_PLAYED, {"player_id": player.player_id, "card": card.ref(), "target_id": player.player_id})
	return _ok()


static func _play_bushido(engine, player, action: Dictionary, card) -> Dictionary:
	var state = engine.state
	if not GameRules.find_bushido(state).is_empty():
		return _fail(NetworkProtocol.ERR_BUSHIDO_ALREADY_IN_PLAY, NetworkProtocol.describe_error(NetworkProtocol.ERR_BUSHIDO_ALREADY_IN_PLAY))
	var target_id: int = int(action.get("target_id", -1))
	if not state.has_player(target_id):
		return _fail(NetworkProtocol.ERR_INVALID_TARGET, "Выберите игрока, перед которым положить «Бусидо».")
	var target = state.players[target_id]
	# --- mutate ---
	player.remove_from_hand(card.uid)
	target.in_play.append(card.uid)
	engine.emit_event(Events.CARD_PLAYED, {"player_id": player.player_id, "card": card.ref(), "target_id": target_id})
	return _ok()


# --- Actions without pending replies --------------------------------------------------

static func _play_breathing(engine, player, action: Dictionary, card) -> Dictionary:
	var state = engine.state
	var target_id: int = int(action.get("target_id", -1))
	if target_id == player.player_id or not state.has_player(target_id):
		return _fail(NetworkProtocol.ERR_INVALID_TARGET, "Выберите другого игрока, который возьмёт карту.")
	# --- mutate ---
	_move_hand_card_to_discard(state, player, card.uid)
	engine.emit_event(Events.CARD_PLAYED, {"player_id": player.player_id, "card": card.ref(), "target_id": target_id})
	if player.resilience < player.max_resilience:
		var healed: int = player.max_resilience - player.resilience
		player.resilience = player.max_resilience
		engine.emit_event(Events.HEALED, {"player_id": player.player_id, "amount": healed})
	engine.draw_cards(target_id, 1)
	return _ok()


static func _play_tea_ceremony(engine, player, card) -> Dictionary:
	var state = engine.state
	# --- mutate ---
	_move_hand_card_to_discard(state, player, card.uid)
	engine.emit_event(Events.CARD_PLAYED, {"player_id": player.player_id, "card": card.ref(), "target_id": -1})
	engine.draw_cards(player.player_id, 3)
	if state.is_finished():
		return _ok()
	for pid in GameRules.players_clockwise_from(state, player.player_id):
		if state.is_finished():
			break
		engine.draw_cards(int(pid), 1)
	return _ok()


static func _play_daimyo(engine, player, card) -> Dictionary:
	var state = engine.state
	# --- mutate ---
	_move_hand_card_to_discard(state, player, card.uid)
	engine.emit_event(Events.CARD_PLAYED, {"player_id": player.player_id, "card": card.ref(), "target_id": -1})
	engine.draw_cards(player.player_id, 2)
	return _ok()


static func _play_diversion(engine, player, action: Dictionary, card) -> Dictionary:
	var state = engine.state
	var target_id: int = int(action.get("target_id", -1))
	if target_id == player.player_id or not state.has_player(target_id):
		return _fail(NetworkProtocol.ERR_INVALID_TARGET, "Выберите другого игрока с картами в руке.")
	var target = state.players[target_id]
	if target.hand.is_empty():
		return _fail(NetworkProtocol.ERR_INVALID_TARGET, "У выбранного игрока нет карт в руке.")
	# --- mutate ---
	_move_hand_card_to_discard(state, player, card.uid)
	engine.emit_event(Events.CARD_PLAYED, {"player_id": player.player_id, "card": card.ref(), "target_id": target_id})
	var idx: int = engine.rng.randi_range(0, target.hand.size() - 1)
	var taken_uid: int = int(target.hand[idx])
	target.hand.remove_at(idx)
	player.hand.append(taken_uid)
	# The card identity is private: the event only says who took from whom.
	engine.emit_event(Events.DIVERSION, {"player_id": player.player_id, "target_id": target_id})
	return _ok()


static func _play_geisha(engine, player, action: Dictionary, card) -> Dictionary:
	var state = engine.state
	var target_id: int = int(action.get("target_id", -1))
	if target_id == player.player_id or not state.has_player(target_id):
		return _fail(NetworkProtocol.ERR_INVALID_TARGET, "Выберите другого игрока.")
	var target = state.players[target_id]
	var mode: String = str(action.get("mode", "property" if action.has("property_uid") else "hand"))
	var prop_uid: int = int(action.get("property_uid", -1))
	if mode == "property":
		if prop_uid == -1 or not target.in_play.has(prop_uid):
			return _fail(NetworkProtocol.ERR_CARD_NOT_IN_PLAY, "У выбранного игрока нет такой карты свойства.")
	elif mode == "hand":
		if target.hand.is_empty():
			return _fail(NetworkProtocol.ERR_INVALID_TARGET, "У выбранного игрока нет карт в руке.")
	else:
		return _fail(NetworkProtocol.ERR_INVALID_PAYLOAD, "Некорректный выбор для «Гейши».")
	# --- mutate ---
	_move_hand_card_to_discard(state, player, card.uid)
	engine.emit_event(Events.CARD_PLAYED, {"player_id": player.player_id, "card": card.ref(), "target_id": target_id})
	if mode == "property":
		target.remove_from_play(prop_uid)
		state.discard.append(prop_uid)
		engine.emit_event(Events.CARD_DISCARDED, {"player_id": target_id, "card": state.card_ref(prop_uid), "reason": Events.DISCARD_GEISHA})
	else:
		var idx: int = engine.rng.randi_range(0, target.hand.size() - 1)
		var discarded_uid: int = int(target.hand[idx])
		target.hand.remove_at(idx)
		state.discard.append(discarded_uid)
		engine.emit_event(Events.CARD_DISCARDED, {"player_id": target_id, "card": state.card_ref(discarded_uid), "reason": Events.DISCARD_GEISHA})
	return _ok()


# --- Group actions (pending replies, one player at a time) ---------------------------

static func _play_group_card(engine, player, card, pending_type: String, source_type: String) -> Dictionary:
	var state = engine.state
	# --- mutate ---
	_move_hand_card_to_discard(state, player, card.uid)
	engine.emit_event(Events.CARD_PLAYED, {"player_id": player.player_id, "card": card.ref(), "target_id": -1})
	var queue: Array = GameRules.group_response_queue(state, player.player_id)
	if not queue.is_empty():
		state.pending = {
			"type": pending_type,
			"actor_id": int(queue[0]),
			"ctx": {"source_id": player.player_id, "card_uid": card.uid, "queue": queue},
		}
	return _ok()
