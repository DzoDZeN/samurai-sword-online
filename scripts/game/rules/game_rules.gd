extends RefCounted
## Pure rule queries. These functions NEVER mutate game state.
## See docs/game-rules.md for the rule references.

const Enums = preload("res://scripts/shared/enums/game_enums.gd")
const CardCatalog = preload("res://scripts/game/core/card_catalog.gd")

const HAND_LIMIT := 7
const MAX_STARS := 3


# --- Players / seats ---------------------------------------------------------

## Harmless: 0 Resilience OR no cards in hand (docs/game-rules.md §4).
static func is_harmless(player) -> bool:
	return player.resilience <= 0 or player.hand.is_empty()


static func seat_index(state, player_id: int) -> int:
	return state.seat_order.find(player_id)


## Player sitting to the left (next clockwise seat).
static func player_to_left(state, player_id: int) -> int:
	var n: int = state.seat_order.size()
	var idx: int = state.seat_order.find(player_id)
	if idx < 0 or n == 0:
		return -1
	return int(state.seat_order[(idx + 1) % n])


## All other players in clockwise order starting from the left neighbour.
static func players_clockwise_from(state, player_id: int) -> Array:
	var out: Array = []
	var n: int = state.seat_order.size()
	var idx: int = state.seat_order.find(player_id)
	if idx < 0:
		return out
	for step in range(1, n):
		out.append(int(state.seat_order[(idx + step) % n]))
	return out


static func same_team(a, b) -> bool:
	return a != null and b != null and a.player_id != b.player_id and a.team == b.team


# --- Card counting -----------------------------------------------------------

static func count_in_play(state, player_id: int, def_id: String) -> int:
	var player: Variant = state.get_player(player_id)
	if player == null:
		return 0
	var count := 0
	for uid in player.in_play:
		if state.card_def(int(uid)) == def_id:
			count += 1
	return count


static func count_effect_in_play(state, player_id: int, effect: String) -> int:
	var player: Variant = state.get_player(player_id)
	if player == null:
		return 0
	var count := 0
	for uid in player.in_play:
		var card: Variant = state.cards.get(int(uid), null)
		if card != null and card.effect() == effect:
			count += 1
	return count


static func hand_cards_with_effect(state, player, effect: String) -> Array:
	var out: Array = []
	for uid in player.hand:
		var card: Variant = state.cards.get(int(uid), null)
		if card != null and card.effect() == effect:
			out.append(int(uid))
	return out


static func hand_weapons(state, player) -> Array:
	var out: Array = []
	for uid in player.hand:
		var card: Variant = state.cards.get(int(uid), null)
		if card != null and card.is_weapon():
			out.append(int(uid))
	return out


static func hand_card_defs(state, player) -> Array:
	var out: Array = []
	for uid in player.hand:
		out.append(state.card_def(int(uid)))
	return out


# --- Parry / Bushido options ---------------------------------------------------

static func has_parry_card(state, player) -> bool:
	return not hand_cards_with_effect(state, player, Enums.EFFECT_PARRY).is_empty()


static func has_weapon_in_hand(state, player) -> bool:
	return not hand_weapons(state, player).is_empty()


## Hanzō: may play a Weapon from hand as a Parry if it is not the only card in hand.
static func can_weapon_parry(state, player) -> bool:
	return player.character == Enums.CHAR_HANZO and player.hand.size() >= 2 and has_weapon_in_hand(state, player)


static func has_any_parry_option(state, player) -> bool:
	return has_parry_card(state, player) or can_weapon_parry(state, player)


## Returns {"owner_id": int, "uid": int} for the Bushido in play, or {} when none.
static func find_bushido(state) -> Dictionary:
	for pid in state.seat_order:
		var player = state.players[pid]
		for uid in player.in_play:
			if state.card_def(int(uid)) == "bushido":
				return {"owner_id": int(pid), "uid": int(uid)}
	return {}


# --- Turn calculations ---------------------------------------------------------

## Maximum Weapon cards playable per turn: 1 + Focus + Goemon + (3-player Shogun).
static func weapons_limit(state, player) -> int:
	var limit := 1 + count_in_play(state, player.player_id, "focus")
	if player.character == Enums.CHAR_GOEMON:
		limit += 1
	if state.player_count == 3 and player.role == Enums.ROLE_SHOGUN:
		limit += 1
	return limit


## Number of cards drawn in the Draw phase: 2 + Hideyoshi + (3-player Shogun).
static func draw_count(state, player) -> int:
	var count := 2
	if player.character == Enums.CHAR_HIDEYOSHI:
		count += 1
	if state.player_count == 3 and player.role == Enums.ROLE_SHOGUN:
		count += 1
	return count


# --- Attack difficulty & damage -------------------------------------------------

## Difficulty of a Weapon attack (docs/game-rules.md §5):
## min over both directions of non-harmless players counted from attacker (exclusive) to target (inclusive),
## + Armor in front of the target, + Benkei (+1).
static func attack_difficulty(state, attacker_id: int, target_id: int) -> int:
	if attacker_id == target_id:
		return 0
	var n: int = state.seat_order.size()
	var a_idx: int = state.seat_order.find(attacker_id)
	var t_idx: int = state.seat_order.find(target_id)
	if a_idx < 0 or t_idx < 0 or n == 0:
		return 0
	var cw := 1  # the target itself
	var i: int = (a_idx + 1) % n
	while i != t_idx:
		if not is_harmless(state.players[state.seat_order[i]]):
			cw += 1
		i = (i + 1) % n
	var ccw := 1
	i = (a_idx - 1 + n) % n
	while i != t_idx:
		if not is_harmless(state.players[state.seat_order[i]]):
			ccw += 1
		i = (i - 1 + n) % n
	var difficulty: int = mini(cw, ccw)
	var target = state.players[target_id]
	difficulty += count_in_play(state, target_id, "armor")
	if target.character == Enums.CHAR_BENKEI:
		difficulty += 1
	return difficulty


## Final damage of a Weapon attack after all modifiers (docs/game-rules.md §6.1).
static func weapon_damage(state, attacker_id: int, target_id: int, weapon_card) -> int:
	var damage: int = weapon_card.damage()
	damage += count_in_play(state, attacker_id, "fast_draw")
	var attacker = state.players[attacker_id]
	if attacker.character == Enums.CHAR_MUSASHI:
		damage += 1
	var target = state.players[target_id]
	if target.character == Enums.CHAR_GINCHIYO:
		damage = maxi(1, damage - 1)
	return maxi(1, damage)


# --- Group actions (Battle Cry / Jujutsu) -----------------------------------------

## Players who must respond, clockwise from the source:
## non-harmless, not the source, not Chiyome.
static func group_response_queue(state, source_id: int) -> Array:
	var queue: Array = []
	for pid in players_clockwise_from(state, source_id):
		var p = state.players[pid]
		if is_harmless(p):
			continue
		if p.character == Enums.CHAR_CHIYOME:
			continue
		queue.append(int(pid))
	return queue


# --- Victory helpers -------------------------------------------------------------

static func top_ninja_stars(state) -> int:
	var top := 0
	for pid in state.seat_order:
		var p = state.players[pid]
		if p.role == Enums.ROLE_NINJA:
			top = maxi(top, int(p.ninja_stars))
	return top


## Player ids with Resilience > 0.
static func survivors(state) -> Array:
	var out: Array = []
	for pid in state.seat_order:
		if state.players[pid].resilience > 0:
			out.append(int(pid))
	return out
