extends "res://tests/unit/test_framework.gd"
## Randomized playouts over the full rule set (3..7 players).
## Drives only legal actions (plus occasional invalid ones that must be rejected
## without side effects) and verifies structural invariants at every step.

const H = preload("res://tests/unit/test_helpers.gd")
const GameEngine = preload("res://scripts/game/rules/game_engine.gd")
const GameRules = preload("res://scripts/game/rules/game_rules.gd")
const CardCatalog = preload("res://scripts/game/core/card_catalog.gd")
const Enums = preload("res://scripts/shared/enums/game_enums.gd")
const Events = preload("res://scripts/shared/events/game_events.gd")
const NP = preload("res://scripts/network/network_protocol.gd")

const MAX_STEPS := 5000
const FULL_CHECK_EVERY := 40
const INVALID_CHANCE := 0.08
const TOTAL_CARDS := 90

const PENDING_TYPES := [
	Enums.PENDING_PARRY,
	Enums.PENDING_BATTLE_CRY,
	Enums.PENDING_JUJUTSU,
	Enums.PENDING_BUSHIDO,
	Enums.PENDING_IEYASU_DRAW,
]

## [player_count, game_seed, action_seed]
const GAMES := [
	[3, 1103, 903],
	[4, 2104, 904],
	[4, 7104, 914],
	[5, 3105, 905],
	[6, 4106, 906],
	[7, 5107, 907],
	[5, 8105, 925],
	[7, 9107, 927],
]

const DETERMINISM_GAMES := [
	[4, 2104, 904],
	[7, 9107, 927],
	[3, 1103, 903],
]


func run_all() -> void:
	test_random_playouts()
	test_determinism_replay()


# =====================================================================================
# TESTS
# =====================================================================================

func test_random_playouts() -> void:
	begin("playouts: random legal games keep invariants and terminate by themselves")
	var total_steps := 0
	var total_rejected := 0
	var finished := 0
	var honor_wins := 0
	var swordmaster_wins := 0
	for cfg_v in GAMES:
		var cfg: Array = cfg_v
		var n: int = int(cfg[0])
		var game_seed: int = int(cfg[1])
		var info: Dictionary = _play_game(n, game_seed, int(cfg[2]))
		total_steps += int(info["steps"])
		total_rejected += int(info["rejected"])
		var did_finish: bool = bool(info["finished"])
		check(did_finish, "%dp seed %d finished within %d steps (stopped at %d, reason=%s)" % [n, game_seed, MAX_STEPS, int(info["steps"]), str(info["reason"])])
		if did_finish:
			finished += 1
			var reason: String = str(info["reason"])
			if reason == Enums.REASON_VICTORY_OF_HONOR:
				honor_wins += 1
			elif reason == Enums.REASON_VICTORY_OF_SWORDMASTER:
				swordmaster_wins += 1
	print("  random playouts: %d/%d finished; %d steps, %d rejected; honor=%d, swordmaster=%d" % [finished, GAMES.size(), total_steps, total_rejected, honor_wins, swordmaster_wins])
	eq(finished, GAMES.size(), "every random game finishes by itself")
	check(total_steps > 1000, "playouts executed a substantial number of actions (%d)" % total_steps)
	check(total_rejected > 0, "invalid action attempts were exercised (%d)" % total_rejected)


func test_determinism_replay() -> void:
	begin("playouts: the same seeds and choices replay the exact same game")
	for cfg_v in DETERMINISM_GAMES:
		var cfg: Array = cfg_v
		var n: int = int(cfg[0])
		var game_seed: int = int(cfg[1])
		var action_seed: int = int(cfg[2])
		var tag := "%dp/%d" % [n, game_seed]
		var a: Dictionary = _play_game(n, game_seed, action_seed)
		var b: Dictionary = _play_game(n, game_seed, action_seed)
		eq(int(a["steps"]), int(b["steps"]), "%s: identical step count" % tag)
		eq(bool(a["finished"]), bool(b["finished"]), "%s: identical finished flag" % tag)
		eq(str(a["reason"]), str(b["reason"]), "%s: identical finish reason" % tag)
		eq(str(a["fingerprint"]), str(b["fingerprint"]), "%s: identical final state fingerprint" % tag)
		eq(str(a["result"]), str(b["result"]), "%s: identical result" % tag)
		eq(str(a["event_log"]), str(b["event_log"]), "%s: identical event log" % tag)
		check(int(a["steps"]) > 0, "%s: replay executed actions" % tag)


# =====================================================================================
# ONE PLAYOUT
# =====================================================================================

func _play_game(n: int, game_seed: int, action_seed: int) -> Dictionary:
	var players: Array = []
	for i in n:
		players.append({"player_id": i + 1, "name": "P%d" % (i + 1)})
	var game_rng: RandomNumberGenerator = H.new_rng(game_seed)
	var action_rng: RandomNumberGenerator = H.new_rng(action_seed)
	var tag := "%dp/%d" % [n, game_seed]
	var start_res: Dictionary = GameEngine.start_game(players, game_rng)
	eq(bool(start_res.get("ok", false)), true, "%s: start_game ok" % tag)
	var st: Variant = start_res.get("state", null)
	if st == null:
		check(false, "%s: start_game returned no state" % tag)
		return {"steps": 0, "rejected": 0, "finished": false, "reason": "", "fingerprint": "", "result": "", "event_log": ""}
	eq(int(st.revision), 1, "%s: start revision is 1" % tag)
	eq(st.event_log.size(), (start_res.get("events", []) as Array).size(), "%s: start events are logged" % tag)
	_check_invariants(st, tag + " start")

	var steps := 0
	var rejected := 0
	while steps < MAX_STEPS and str(st.status) == Enums.STATUS_IN_PROGRESS:
		if action_rng.randf() < INVALID_CHANCE:
			if _step_invalid(st, game_rng, action_rng, tag, steps):
				rejected += 1
			else:
				_step_legal(st, game_rng, action_rng, tag, steps)
		else:
			_step_legal(st, game_rng, action_rng, tag, steps)
		steps += 1
		_check_light(st, "%s step %d" % [tag, steps])
		if steps % FULL_CHECK_EVERY == 0:
			_check_invariants(st, "%s step %d" % [tag, steps])

	_check_invariants(st, tag + " final")
	return {
		"steps": steps,
		"rejected": rejected,
		"finished": str(st.status) == Enums.STATUS_FINISHED,
		"reason": str(st.result.get("reason", "")),
		"fingerprint": H.fingerprint(st),
		"result": JSON.stringify(st.result),
		"event_log": JSON.stringify(st.event_log),
	}


## Applies one legal action. Returns true if it succeeded.
func _step_legal(st, game_rng: RandomNumberGenerator, action_rng: RandomNumberGenerator, tag: String, step: int) -> bool:
	var actor: int
	var action: Dictionary
	if not st.pending.is_empty():
		actor = int(st.pending.get("actor_id", -1))
		action = _pick_response(st, actor, action_rng)
	else:
		actor = int(st.turn.active_player_id)
		action = _pick_turn_action(st, action_rng)
	var label := "%s step %d p%d %s" % [tag, step, actor, JSON.stringify(action)]
	var rev_before: int = int(st.revision)
	var log_before: int = int(st.event_log.size())
	var fin_before: bool = str(st.status) == Enums.STATUS_FINISHED
	var res: Dictionary = GameEngine.apply_action(st, actor, action, game_rng)
	if not check(bool(res.get("success", false)), "%s: legal action succeeds (code=%s, message=%s)" % [label, str(res.get("code", "")), str(res.get("message", ""))]):
		return false
	eq(str(res.get("code", "x")), "", "%s: success code is empty" % label)
	eq(str(res.get("message", "x")), "", "%s: success message is empty" % label)
	eq(int(st.revision), rev_before + 1, "%s: state revision +1" % label)
	eq(int(res.get("revision", -1)), int(st.revision), "%s: result revision matches state" % label)
	var evs: Array = res.get("events", [])
	check(evs.size() > 0, "%s: events non-empty" % label)
	eq(int(st.event_log.size()), log_before + evs.size(), "%s: events appended to event_log" % label)
	eq(JSON.stringify(res.get("result", {})), JSON.stringify(st.result), "%s: result mirrors state.result" % label)
	eq(bool(res.get("finished", not fin_before)), str(st.status) == Enums.STATUS_FINISHED, "%s: finished flag mirrors status" % label)
	var suffix_ok := evs.size() > 0 and int(st.event_log.size()) >= log_before + evs.size()
	if suffix_ok:
		for i in evs.size():
			var ev_a: Dictionary = evs[i]
			var ev_b: Dictionary = st.event_log[log_before + i]
			if JSON.stringify(ev_a) != JSON.stringify(ev_b):
				suffix_ok = false
				break
	check(suffix_ok, "%s: result events equal the appended event_log suffix" % label)
	if str(st.status) == Enums.STATUS_FINISHED:
		eq(st.pending, {}, "%s: pending cleared on finish" % label)
		check(not (st.result as Dictionary).is_empty(), "%s: result set on finish" % label)
		check(str((st.event_log.back() as Dictionary).get("type", "")) == Events.GAME_FINISHED, "%s: game_finished is the last event" % label)
		check(str(st.event_log.back().get("reason", "")) == str(st.result.get("reason", "")), "%s: game_finished.reason matches result" % label)
	return true


## Applies one deliberately invalid action and verifies it is rejected without side effects.
## Returns false if no invalid case is available for the current state.
func _step_invalid(st, game_rng: RandomNumberGenerator, action_rng: RandomNumberGenerator, tag: String, step: int) -> bool:
	var cases: Array = _invalid_cases(st)
	if cases.is_empty():
		return false
	var c: Dictionary = cases[action_rng.randi_range(0, cases.size() - 1)]
	var pid: int = int(c["pid"])
	var action: Variant = c["action"]
	var expected_code: String = str(c["code"])
	var label := "%s step %d reject[%s] p%d %s" % [tag, step, str(c["tag"]), pid, JSON.stringify(action)]
	var fp_before: String = H.fingerprint(st)
	var rev_before: int = int(st.revision)
	var log_before: int = int(st.event_log.size())
	var fin_before: bool = str(st.status) == Enums.STATUS_FINISHED
	var res: Dictionary = GameEngine.apply_action(st, pid, action, game_rng)
	eq(bool(res.get("success", true)), false, "%s: rejected" % label)
	eq(str(res.get("code", "")), expected_code, "%s: error code" % label)
	check(str(res.get("message", "")) != "", "%s: message non-empty" % label)
	eq(res.get("events", [1]), [], "%s: failure events []" % label)
	eq(int(res.get("revision", -1)), rev_before, "%s: failure revision = current" % label)
	eq(bool(res.get("finished", not fin_before)), fin_before, "%s: failure finished flag" % label)
	eq(res.get("result", {"_": 1}), st.result, "%s: failure result is a copy of state.result" % label)
	eq(H.fingerprint(st), fp_before, "%s: state fingerprint unchanged" % label)
	eq(int(st.revision), rev_before, "%s: state revision unchanged" % label)
	eq(st.event_log.size(), log_before, "%s: event log unchanged" % label)
	return true


# =====================================================================================
# LEGAL ACTION GENERATION
# =====================================================================================

func _pick_turn_action(st, rng: RandomNumberGenerator) -> Dictionary:
	var cands: Array = _legal_turn_actions(st)
	if cands.is_empty():
		return {"type": Enums.ACTION_END_TURN}
	var end_idx := -1
	for i in cands.size():
		if str((cands[i] as Dictionary).get("type", "")) == Enums.ACTION_END_TURN:
			end_idx = i
			break
	# Sometimes end the turn so that the game moves on even when other plays exist.
	if end_idx >= 0 and rng.randf() < 0.14:
		return cands[end_idx]
	return cands[rng.randi_range(0, cands.size() - 1)]


func _legal_turn_actions(st) -> Array:
	var out: Array = []
	var pid: int = int(st.turn.active_player_id)
	var player: Variant = st.players[pid]
	var phase: String = str(st.turn.phase)
	if phase == Enums.PHASE_DISCARD:
		if player.hand.size() > GameRules.HAND_LIMIT:
			for uid_v in player.hand:
				out.append({"type": Enums.ACTION_DISCARD_CARD, "card_uid": int(uid_v)})
		else:
			out.append({"type": Enums.ACTION_END_TURN})
		return out
	if phase != Enums.PHASE_PLAY:
		out.append({"type": Enums.ACTION_END_TURN})
		return out
	var bushido_in_play: bool = not GameRules.find_bushido(st).is_empty()
	for uid_v in player.hand:
		var uid: int = int(uid_v)
		var card: Variant = st.cards.get(uid, null)
		if card == null:
			continue
		var eff: String = card.effect()
		match eff:
			Enums.EFFECT_WEAPON:
				if int(player.weapons_played) < GameRules.weapons_limit(st, player):
					for tid_v in st.seat_order:
						var tid: int = int(tid_v)
						if tid == pid:
							continue
						if GameRules.is_harmless(st.players[tid]):
							continue
						if str(player.character) == Enums.CHAR_KOJIRO or int(card.difficulty()) >= GameRules.attack_difficulty(st, pid, tid):
							out.append({"type": Enums.ACTION_PLAY_CARD, "card_uid": uid, "target_id": tid})
			Enums.EFFECT_ARMOR, Enums.EFFECT_FOCUS, Enums.EFFECT_FAST_DRAW:
				out.append({"type": Enums.ACTION_PLAY_CARD, "card_uid": uid, "target_id": pid})
			Enums.EFFECT_BATTLE_CRY, Enums.EFFECT_JUJUTSU, Enums.EFFECT_TEA_CEREMONY, Enums.EFFECT_DAIMYO:
				out.append({"type": Enums.ACTION_PLAY_CARD, "card_uid": uid})
			Enums.EFFECT_BREATHING:
				for tid2_v in st.seat_order:
					if int(tid2_v) != pid:
						out.append({"type": Enums.ACTION_PLAY_CARD, "card_uid": uid, "target_id": int(tid2_v)})
			Enums.EFFECT_DIVERSION:
				for tid3_v in st.seat_order:
					if int(tid3_v) != pid and not st.players[int(tid3_v)].hand.is_empty():
						out.append({"type": Enums.ACTION_PLAY_CARD, "card_uid": uid, "target_id": int(tid3_v)})
			Enums.EFFECT_GEISHA:
				for tid4_v in st.seat_order:
					var tid4: int = int(tid4_v)
					if tid4 == pid:
						continue
					var target = st.players[tid4]
					if not target.in_play.is_empty():
						for prop_v in target.in_play:
							out.append({"type": Enums.ACTION_PLAY_CARD, "card_uid": uid, "target_id": tid4, "mode": "property", "property_uid": int(prop_v)})
					if not target.hand.is_empty():
						out.append({"type": Enums.ACTION_PLAY_CARD, "card_uid": uid, "target_id": tid4, "mode": "hand"})
			Enums.EFFECT_BUSHIDO:
				if not bushido_in_play:
					for tid5_v in st.seat_order:
						out.append({"type": Enums.ACTION_PLAY_CARD, "card_uid": uid, "target_id": int(tid5_v)})
			Enums.EFFECT_PARRY:
				pass
	if str(player.character) == Enums.CHAR_NOBUNAGA and int(player.resilience) >= 2:
		out.append({"type": Enums.ACTION_USE_ABILITY, "ability": Enums.ABILITY_NOBUNAGA_DRAW})
	out.append({"type": Enums.ACTION_END_TURN})
	return out


func _pick_response(st, actor: int, rng: RandomNumberGenerator) -> Dictionary:
	var opts: Array = GameEngine.get_pending_options(st, actor)
	var decision: String = str(opts[rng.randi_range(0, opts.size() - 1)])
	var action: Dictionary = {"type": Enums.ACTION_RESPOND, "decision": decision}
	var player: Variant = st.players[actor]
	if decision == Enums.DECISION_PARRY:
		action["card_uid"] = _hand_card_with_effect(st, player, Enums.EFFECT_PARRY, rng)
	elif decision == Enums.DECISION_WEAPON_PARRY or decision == Enums.DECISION_DISCARD_WEAPON:
		action["card_uid"] = _hand_weapon(st, player, rng)
	return action


func _hand_card_with_effect(st, player, effect: String, rng: RandomNumberGenerator) -> int:
	var cands: Array = []
	for uid_v in player.hand:
		var card: Variant = st.cards.get(int(uid_v), null)
		if card != null and card.effect() == effect:
			cands.append(int(uid_v))
	if cands.is_empty():
		return -1
	return int(cands[rng.randi_range(0, cands.size() - 1)])


func _hand_weapon(st, player, rng: RandomNumberGenerator) -> int:
	var cands: Array = []
	for uid_v in player.hand:
		var card: Variant = st.cards.get(int(uid_v), null)
		if card != null and card.is_weapon():
			cands.append(int(uid_v))
	if cands.is_empty():
		return -1
	return int(cands[rng.randi_range(0, cands.size() - 1)])


# =====================================================================================
# INVALID ACTION GENERATION
# =====================================================================================

func _invalid_decisions(ptype: String) -> Array:
	match ptype:
		Enums.PENDING_PARRY:
			return [Enums.DECISION_TAKE_WOUND, Enums.DECISION_DISCARD_WEAPON, Enums.DECISION_LOSE_HONOR, Enums.DECISION_TAKE_DISCARD, Enums.DECISION_DRAW_DECK]
		Enums.PENDING_BATTLE_CRY:
			return [Enums.DECISION_DECLINE, Enums.DECISION_DISCARD_WEAPON, Enums.DECISION_LOSE_HONOR, Enums.DECISION_TAKE_DISCARD, Enums.DECISION_DRAW_DECK]
		Enums.PENDING_JUJUTSU:
			return [Enums.DECISION_PARRY, Enums.DECISION_DECLINE, Enums.DECISION_WEAPON_PARRY, Enums.DECISION_LOSE_HONOR, Enums.DECISION_TAKE_DISCARD, Enums.DECISION_DRAW_DECK]
		Enums.PENDING_BUSHIDO:
			return [Enums.DECISION_PARRY, Enums.DECISION_DECLINE, Enums.DECISION_TAKE_WOUND, Enums.DECISION_TAKE_DISCARD, Enums.DECISION_DRAW_DECK]
		Enums.PENDING_IEYASU_DRAW:
			return [Enums.DECISION_PARRY, Enums.DECISION_DECLINE, Enums.DECISION_TAKE_WOUND, Enums.DECISION_DISCARD_WEAPON, Enums.DECISION_LOSE_HONOR]
	return [Enums.DECISION_PARRY, Enums.DECISION_DECLINE]


func _invalid_cases(st) -> Array:
	var cases: Array = []
	var active: int = int(st.turn.active_player_id)
	var phase: String = str(st.turn.phase)
	if not st.pending.is_empty():
		var actor: int = int(st.pending.get("actor_id", -1))
		var ptype: String = str(st.pending.get("type", ""))
		for pid_v in st.seat_order:
			var pid: int = int(pid_v)
			if pid == actor:
				continue
			cases.append({"pid": pid, "action": {"type": Enums.ACTION_RESPOND, "decision": Enums.DECISION_DECLINE}, "code": NP.ERR_NOT_PENDING_ACTOR, "tag": "non-actor respond"})
			cases.append({"pid": pid, "action": {"type": Enums.ACTION_RESPOND, "decision": "bogus"}, "code": NP.ERR_NOT_PENDING_ACTOR, "tag": "non-actor respond bogus"})
			cases.append({"pid": pid, "action": {"type": Enums.ACTION_END_TURN}, "code": NP.ERR_PENDING_RESPONSE, "tag": "non-actor end_turn while pending"})
			cases.append({"pid": pid, "action": {"type": Enums.ACTION_PLAY_CARD, "card_uid": 999999}, "code": NP.ERR_PENDING_RESPONSE, "tag": "non-actor play_card while pending"})
			cases.append({"pid": pid, "action": {"type": Enums.ACTION_DISCARD_CARD, "card_uid": 999999}, "code": NP.ERR_PENDING_RESPONSE, "tag": "non-actor discard while pending"})
			break
		cases.append({"pid": actor, "action": {"type": Enums.ACTION_END_TURN}, "code": NP.ERR_PENDING_RESPONSE, "tag": "actor end_turn while pending"})
		cases.append({"pid": actor, "action": {"type": Enums.ACTION_PLAY_CARD, "card_uid": 999999}, "code": NP.ERR_PENDING_RESPONSE, "tag": "actor play_card while pending"})
		cases.append({"pid": actor, "action": {"type": Enums.ACTION_DISCARD_CARD, "card_uid": 999999}, "code": NP.ERR_PENDING_RESPONSE, "tag": "actor discard while pending"})
		cases.append({"pid": actor, "action": {"type": Enums.ACTION_USE_ABILITY, "ability": Enums.ABILITY_NOBUNAGA_DRAW}, "code": NP.ERR_PENDING_RESPONSE, "tag": "actor use_ability while pending"})
		cases.append({"pid": actor, "action": {"type": Enums.ACTION_RESPOND, "decision": "definitely_not_a_decision"}, "code": NP.ERR_INVALID_DECISION, "tag": "unknown decision"})
		cases.append({"pid": actor, "action": {"type": Enums.ACTION_RESPOND}, "code": NP.ERR_INVALID_DECISION, "tag": "respond without decision"})
		cases.append({"pid": actor, "action": {"type": Enums.ACTION_RESPOND, "decision": Enums.DECISION_PARRY, "card_uid": "x"}, "code": NP.ERR_INVALID_PAYLOAD, "tag": "respond with non-int card_uid"})
		for dec_v in _invalid_decisions(ptype):
			cases.append({"pid": actor, "action": {"type": Enums.ACTION_RESPOND, "decision": str(dec_v)}, "code": NP.ERR_INVALID_DECISION, "tag": "%s invalid for %s" % [str(dec_v), ptype]})
		if ptype == Enums.PENDING_PARRY or ptype == Enums.PENDING_BATTLE_CRY:
			cases.append({"pid": actor, "action": {"type": Enums.ACTION_RESPOND, "decision": Enums.DECISION_PARRY, "card_uid": 999999}, "code": NP.ERR_CARD_NOT_IN_HAND, "tag": "%s parry with unknown card" % ptype})
		var player: Variant = st.players[actor]
		var non_parry_uid := -1
		var non_weapon_uid := -1
		var has_weapon := false
		for uid_v in player.hand:
			var c: Variant = st.cards.get(int(uid_v), null)
			if c == null:
				continue
			if c.effect() != Enums.EFFECT_PARRY and non_parry_uid < 0:
				non_parry_uid = int(uid_v)
			if not c.is_weapon():
				if non_weapon_uid < 0:
					non_weapon_uid = int(uid_v)
			else:
				has_weapon = true
		if (ptype == Enums.PENDING_PARRY or ptype == Enums.PENDING_BATTLE_CRY) and non_parry_uid >= 0:
			cases.append({"pid": actor, "action": {"type": Enums.ACTION_RESPOND, "decision": Enums.DECISION_PARRY, "card_uid": non_parry_uid}, "code": NP.ERR_INVALID_DECISION, "tag": "%s parry with non-Parry card" % ptype})
			if str(player.character) == Enums.CHAR_HANZO and player.hand.size() >= 2 and has_weapon:
				cases.append({"pid": actor, "action": {"type": Enums.ACTION_RESPOND, "decision": Enums.DECISION_WEAPON_PARRY, "card_uid": non_parry_uid}, "code": NP.ERR_INVALID_DECISION, "tag": "%s weapon_parry with non-Weapon card" % ptype})
		if (ptype == Enums.PENDING_JUJUTSU or ptype == Enums.PENDING_BUSHIDO) and non_weapon_uid >= 0:
			cases.append({"pid": actor, "action": {"type": Enums.ACTION_RESPOND, "decision": Enums.DECISION_DISCARD_WEAPON, "card_uid": non_weapon_uid}, "code": NP.ERR_INVALID_DECISION, "tag": "%s discard_weapon with non-Weapon card" % ptype})
		return cases

	# --- no pending: the active player may act, others must be rejected ---
	var other := -1
	for pid2_v in st.seat_order:
		if int(pid2_v) != active:
			other = int(pid2_v)
			break
	if other != -1:
		cases.append({"pid": other, "action": {"type": Enums.ACTION_END_TURN}, "code": NP.ERR_NOT_YOUR_TURN, "tag": "non-active end_turn"})
		cases.append({"pid": other, "action": {"type": Enums.ACTION_PLAY_CARD, "card_uid": 999999}, "code": NP.ERR_NOT_YOUR_TURN, "tag": "non-active play_card"})
		cases.append({"pid": other, "action": {"type": Enums.ACTION_USE_ABILITY, "ability": Enums.ABILITY_NOBUNAGA_DRAW}, "code": NP.ERR_NOT_YOUR_TURN, "tag": "non-active use_ability"})
		if not st.players[other].hand.is_empty():
			cases.append({"pid": active, "action": {"type": Enums.ACTION_PLAY_CARD, "card_uid": int(st.players[other].hand[0])}, "code": NP.ERR_CARD_NOT_IN_HAND, "tag": "play a card from another hand"})
	cases.append({"pid": active, "action": {"type": "teleport"}, "code": NP.ERR_UNKNOWN_ACTION, "tag": "unknown action type"})
	cases.append({"pid": active, "action": {"type": Enums.ACTION_RESPOND, "decision": Enums.DECISION_TAKE_WOUND}, "code": NP.ERR_NOT_APPLICABLE, "tag": "respond while nothing pending"})
	cases.append({"pid": active, "action": "not_an_action", "code": NP.ERR_INVALID_PAYLOAD, "tag": "action is a String"})
	cases.append({"pid": active, "action": {"type": Enums.ACTION_PLAY_CARD}, "code": NP.ERR_INVALID_PAYLOAD, "tag": "play_card without card_uid"})
	cases.append({"pid": active, "action": {"type": Enums.ACTION_PLAY_CARD, "card_uid": "x"}, "code": NP.ERR_INVALID_PAYLOAD, "tag": "play_card String card_uid"})
	cases.append({"pid": active, "action": {"type": Enums.ACTION_USE_ABILITY}, "code": NP.ERR_INVALID_PAYLOAD, "tag": "use_ability without ability"})
	var active_player: Variant = st.players[active]
	var hand: Array = active_player.hand
	var parry_uid := -1
	var weapon_uid := -1
	for uid2_v in hand:
		var card2: Variant = st.cards.get(int(uid2_v), null)
		if card2 == null:
			continue
		if card2.effect() == Enums.EFFECT_PARRY and parry_uid < 0:
			parry_uid = int(uid2_v)
		if card2.is_weapon() and weapon_uid < 0:
			weapon_uid = int(uid2_v)
	if phase == Enums.PHASE_PLAY:
		cases.append({"pid": active, "action": {"type": Enums.ACTION_PLAY_CARD, "card_uid": 999999}, "code": NP.ERR_CARD_NOT_IN_HAND, "tag": "play an unknown card"})
		if parry_uid >= 0:
			cases.append({"pid": active, "action": {"type": Enums.ACTION_PLAY_CARD, "card_uid": parry_uid}, "code": NP.ERR_PARRY_NOT_ACTIVE, "tag": "play a Parry card in own turn"})
		if weapon_uid >= 0:
			cases.append({"pid": active, "action": {"type": Enums.ACTION_PLAY_CARD, "card_uid": weapon_uid, "target_id": active}, "code": NP.ERR_INVALID_TARGET, "tag": "weapon targeting self"})
		if str(active_player.character) != Enums.CHAR_NOBUNAGA or int(active_player.resilience) < 2:
			cases.append({"pid": active, "action": {"type": Enums.ACTION_USE_ABILITY, "ability": Enums.ABILITY_NOBUNAGA_DRAW}, "code": NP.ERR_ABILITY_UNAVAILABLE, "tag": "unavailable Nobunaga ability"})
		cases.append({"pid": active, "action": {"type": Enums.ACTION_USE_ABILITY, "ability": "bogus_ability"}, "code": NP.ERR_ABILITY_UNAVAILABLE, "tag": "unknown ability"})
		var h0: int = 999999
		if not hand.is_empty():
			h0 = int(hand[0])
		cases.append({"pid": active, "action": {"type": Enums.ACTION_DISCARD_CARD, "card_uid": h0}, "code": NP.ERR_INVALID_DISCARD, "tag": "discard_card in Play phase"})
	elif phase == Enums.PHASE_DISCARD:
		cases.append({"pid": active, "action": {"type": Enums.ACTION_PLAY_CARD, "card_uid": 999999}, "code": NP.ERR_NOT_APPLICABLE, "tag": "play_card in Discard phase"})
		cases.append({"pid": active, "action": {"type": Enums.ACTION_USE_ABILITY, "ability": Enums.ABILITY_NOBUNAGA_DRAW}, "code": NP.ERR_ABILITY_UNAVAILABLE, "tag": "use_ability in Discard phase"})
		if hand.size() > GameRules.HAND_LIMIT:
			cases.append({"pid": active, "action": {"type": Enums.ACTION_DISCARD_CARD, "card_uid": 999999}, "code": NP.ERR_CARD_NOT_IN_HAND, "tag": "discard unknown card in Discard phase"})
			cases.append({"pid": active, "action": {"type": Enums.ACTION_END_TURN}, "code": NP.ERR_HAND_TOO_LARGE, "tag": "end_turn with more than 7 cards"})
		elif not hand.is_empty():
			cases.append({"pid": active, "action": {"type": Enums.ACTION_DISCARD_CARD, "card_uid": int(hand[0])}, "code": NP.ERR_INVALID_DISCARD, "tag": "discard_card with <= 7 cards"})
	return cases


# =====================================================================================
# INVARIANTS
# =====================================================================================

func _check_light(st, label: String) -> void:
	check(int(st.revision) >= 1, "%s: revision >= 1" % label)
	check(str(st.status) == Enums.STATUS_IN_PROGRESS or str(st.status) == Enums.STATUS_FINISHED, "%s: valid status (%s)" % [label, str(st.status)])
	var phase: String = str(st.turn.phase)
	check(phase == Enums.PHASE_RECOVER or phase == Enums.PHASE_DRAW or phase == Enums.PHASE_PLAY or phase == Enums.PHASE_DISCARD, "%s: valid phase (%s)" % [label, phase])
	check(int(st.turn.turn_number) >= 1, "%s: turn_number >= 1" % label)
	check(st.has_player(int(st.turn.active_player_id)), "%s: active player exists" % label)
	if str(st.status) == Enums.STATUS_FINISHED:
		eq(st.pending, {}, "%s: no pending after finish" % label)
		check(not (st.result as Dictionary).is_empty(), "%s: result present after finish" % label)
	else:
		eq(st.result, {}, "%s: result empty while in progress" % label)
	if st.pending.is_empty():
		for pid_v in st.seat_order:
			eq(GameEngine.get_pending_options(st, int(pid_v)), [], "%s: no options without pending (p%d)" % [label, int(pid_v)])
	else:
		var ptype: String = str(st.pending.get("type", ""))
		check(ptype in PENDING_TYPES, "%s: pending type valid (%s)" % [label, ptype])
		var actor: int = int(st.pending.get("actor_id", -1))
		check(st.has_player(actor), "%s: pending actor exists" % label)
		check(not (GameEngine.get_pending_options(st, actor) as Array).is_empty(), "%s: pending actor has options" % label)
		for pid2_v in st.seat_order:
			if int(pid2_v) != actor:
				eq(GameEngine.get_pending_options(st, int(pid2_v)), [], "%s: non-actor has no options (p%d)" % [label, int(pid2_v)])


func _check_invariants(st, tag: String) -> void:
	_check_light(st, tag)
	_check_cards(st, tag)
	_check_players(st, tag)
	if str(st.status) == Enums.STATUS_FINISHED:
		_check_result(st, tag)


func _check_cards(st, tag: String) -> void:
	eq(st.cards.size(), TOTAL_CARDS, "%s: 90 card objects in state.cards" % tag)
	var seen: Dictionary = {}
	var def_counts: Dictionary = {}
	var zones: Array = [st.deck.cards, st.discard]
	for pid in st.seat_order:
		var p = st.players[pid]
		zones.append(p.hand)
		zones.append(p.in_play)
	var zones_ok := true
	for zone_v in zones:
		var zone: Array = zone_v
		for uid_v in zone:
			var uid: int = int(uid_v)
			if seen.has(uid):
				zones_ok = false
				check(false, "%s: card uid %d appears in two zones" % [tag, uid])
			seen[uid] = true
			if uid < 1 or uid > TOTAL_CARDS:
				zones_ok = false
				check(false, "%s: card uid %d out of range 1..%d" % [tag, uid, TOTAL_CARDS])
			var def_id: String = st.card_def(uid)
			if def_id == "":
				zones_ok = false
				check(false, "%s: card uid %d has no definition" % [tag, uid])
			def_counts[def_id] = int(def_counts.get(def_id, 0)) + 1
	check(zones_ok, "%s: every zone card has a unique uid in 1..90 with a known definition" % tag)
	eq(seen.size(), TOTAL_CARDS, "%s: all 90 cards are in some zone" % tag)
	for key_v in st.cards.keys():
		if not seen.has(int(key_v)):
			check(false, "%s: state.cards has uid %d that is in no zone" % [tag, int(key_v)])
			break
	var copies_ok := true
	var total := 0
	for def_id2 in CardCatalog.CARD_ORDER:
		var expected_copies: int = int(CardCatalog.CARDS[def_id2].get("copies", 0))
		total += expected_copies
		if int(def_counts.get(def_id2, 0)) != expected_copies:
			copies_ok = false
			check(false, "%s: copies of %s (expected %d, got %d)" % [tag, str(def_id2), expected_copies, int(def_counts.get(def_id2, 0))])
	check(copies_ok, "%s: card copy counts match the catalog" % tag)
	eq(total, TOTAL_CARDS, "%s: catalog defines 90 cards in total" % tag)
	eq(def_counts.size(), CardCatalog.CARD_ORDER.size(), "%s: no unexpected card definitions in the zones" % tag)


func _check_players(st, tag: String) -> void:
	eq(st.seat_order.size(), int(st.player_count), "%s: seat_order size" % tag)
	eq(st.players.size(), int(st.player_count), "%s: players size" % tag)
	check(int(st.player_count) >= 3 and int(st.player_count) <= 7, "%s: player_count 3..7" % tag)
	var exp_roles: Dictionary = CardCatalog.ROLE_SETS.get(int(st.player_count), {})
	check(not exp_roles.is_empty(), "%s: ROLE_SETS covers this player count" % tag)
	var roles: Dictionary = {}
	var stars_seen: Dictionary = {}
	var shoguns: Array = []
	var bushido_in_play := 0
	var players_ok := true
	for i in st.seat_order.size():
		var pid: int = int(st.seat_order[i])
		var p: Variant = st.players.get(pid, null)
		if p == null:
			players_ok = false
			check(false, "%s: player %d missing from players" % [tag, pid])
			continue
		if int(p.player_id) != pid:
			players_ok = false
			check(false, "%s: player %d has player_id %d" % [tag, pid, int(p.player_id)])
		if int(p.seat) != i:
			players_ok = false
			check(false, "%s: player %d has seat %d, expected %d" % [tag, pid, int(p.seat), i])
		if not (str(p.role) in [Enums.ROLE_SHOGUN, Enums.ROLE_SAMURAI, Enums.ROLE_NINJA, Enums.ROLE_RONIN]):
			players_ok = false
			check(false, "%s: p%d has invalid role %s" % [tag, pid, str(p.role)])
		roles[str(p.role)] = int(roles.get(str(p.role), 0)) + 1
		if str(p.team) != CardCatalog.team_of_role(str(p.role)):
			players_ok = false
			check(false, "%s: p%d team %s does not match role %s" % [tag, pid, str(p.team), str(p.role)])
		var cdef: Dictionary = CardCatalog.get_character(str(p.character))
		if cdef.is_empty():
			players_ok = false
			check(false, "%s: p%d has unknown character %s" % [tag, pid, str(p.character)])
		elif int(p.max_resilience) != int(cdef.get("resilience", -1)):
			players_ok = false
			check(false, "%s: p%d max_resilience %d != character resilience %d" % [tag, pid, int(p.max_resilience), int(cdef.get("resilience", -1))])
		if int(p.resilience) < 0 or int(p.resilience) > int(p.max_resilience):
			players_ok = false
			check(false, "%s: p%d resilience %d outside 0..%d" % [tag, pid, int(p.resilience), int(p.max_resilience)])
		if int(p.honor) < 0:
			players_ok = false
			check(false, "%s: p%d honor %d < 0" % [tag, pid, int(p.honor)])
		# weapons_played may exceed the *current* limit if a Focus was discarded by
		# Geisha after the player already used it, so bound it by the highest limit
		# reachable with all Focus copies + character/3-player bonuses.
		var wlimit: int = GameRules.weapons_limit(st, p)
		var wlimit_max: int = 1 + int(CardCatalog.CARDS["focus"].get("copies", 0))
		if str(p.character) == Enums.CHAR_GOEMON:
			wlimit_max += 1
		if int(st.player_count) == 3 and str(p.role) == Enums.ROLE_SHOGUN:
			wlimit_max += 1
		if int(p.weapons_played) < 0 or int(p.weapons_played) > wlimit_max:
			players_ok = false
			check(false, "%s: p%d weapons_played %d outside 0..%d" % [tag, pid, int(p.weapons_played), wlimit_max])
		if int(p.weapons_played) < 0:
			players_ok = false
		if str(p.role) == Enums.ROLE_NINJA:
			if int(p.ninja_stars) < 1 or int(p.ninja_stars) > 3 or stars_seen.has(int(p.ninja_stars)):
				players_ok = false
				check(false, "%s: p%d ninja stars %d invalid or duplicated" % [tag, pid, int(p.ninja_stars)])
			stars_seen[int(p.ninja_stars)] = true
		elif int(p.ninja_stars) != 0:
			players_ok = false
			check(false, "%s: p%d non-ninja has %d stars" % [tag, pid, int(p.ninja_stars)])
		if str(p.role) == Enums.ROLE_SHOGUN:
			shoguns.append(pid)
		for uid_v in p.in_play:
			var def_in_play: String = st.card_def(int(uid_v))
			if not (def_in_play in ["armor", "focus", "fast_draw", "bushido"]):
				players_ok = false
				check(false, "%s: p%d has non-property %s in play" % [tag, pid, def_in_play])
			if def_in_play == "bushido":
				bushido_in_play += 1
	check(players_ok, "%s: per-player invariants hold" % tag)
	eq(shoguns.size(), 1, "%s: exactly one Shogun" % tag)
	if shoguns.size() == 1:
		eq(int(st.shogun_id), int(shoguns[0]), "%s: shogun_id points to the Shogun" % tag)
	eq(int(roles.get(Enums.ROLE_SHOGUN, 0)), int(exp_roles.get("shogun", -1)), "%s: Shogun count" % tag)
	eq(int(roles.get(Enums.ROLE_SAMURAI, 0)), int(exp_roles.get("samurai", -1)), "%s: Samurai count" % tag)
	eq(int(roles.get(Enums.ROLE_NINJA, 0)), int(exp_roles.get("ninja", -1)), "%s: Ninja count" % tag)
	eq(int(roles.get(Enums.ROLE_RONIN, 0)), int(exp_roles.get("ronin", -1)), "%s: Ronin count" % tag)
	check(bushido_in_play <= 1, "%s: at most one Bushido in play" % tag)

	# --- event log consistency ---
	check(st.event_log.size() > 0, "%s: event log non-empty" % tag)
	if st.event_log.size() > 0:
		eq(str((st.event_log[0] as Dictionary).get("type", "")), Events.GAME_STARTED, "%s: first event is game_started" % tag)
	eq(H.count_events(st.event_log, Events.GAME_STARTED), 1, "%s: exactly one game_started" % tag)
	eq(H.count_events(st.event_log, Events.TURN_STARTED), int(st.turn.turn_number), "%s: turn_started count == turn_number" % tag)
	var fin_count: int = H.count_events(st.event_log, Events.GAME_FINISHED)
	if str(st.status) == Enums.STATUS_FINISHED:
		eq(fin_count, 1, "%s: exactly one game_finished" % tag)
		eq(str((st.event_log.back() as Dictionary).get("type", "")), Events.GAME_FINISHED, "%s: game_finished is the last event" % tag)
	else:
		eq(fin_count, 0, "%s: no game_finished while in progress" % tag)
	var last_ts: Dictionary = {}
	var events_ok := true
	for ev_v in st.event_log:
		var ev: Dictionary = ev_v
		if str(ev.get("type", "")) == "":
			events_ok = false
			break
		if str(ev.get("type", "")) == Events.TURN_STARTED:
			last_ts = ev
	check(events_ok, "%s: every event has a type" % tag)
	eq(int(last_ts.get("player_id", -1)), int(st.turn.active_player_id), "%s: last turn_started is the active player" % tag)
	eq(int(last_ts.get("turn_number", -1)), int(st.turn.turn_number), "%s: last turn_started turn_number matches" % tag)


func _check_result(st, tag: String) -> void:
	var res: Dictionary = st.result
	if not check(not res.is_empty(), "%s: result is not empty" % tag):
		return
	for key in ["reason", "winner_team", "winner_player_ids", "swordmaster_player_id", "deadly_strike", "teams", "players"]:
		check(res.has(key), "%s: result has key %s" % [tag, str(key)])
	var reason: String = str(res.get("reason", ""))
	check(reason == Enums.REASON_VICTORY_OF_HONOR or reason == Enums.REASON_VICTORY_OF_SWORDMASTER, "%s: result.reason valid (%s)" % [tag, reason])
	var winner_team: String = str(res.get("winner_team", ""))
	check(winner_team in CardCatalog.TEAM_ORDER, "%s: result.winner_team valid (%s)" % [tag, winner_team])
	var winner_ids: Array = res.get("winner_player_ids", [])
	check(not winner_ids.is_empty(), "%s: winner_player_ids non-empty" % tag)
	var winner_ids_ok := true
	for wid_v in winner_ids:
		if not st.has_player(int(wid_v)):
			winner_ids_ok = false
	check(winner_ids_ok, "%s: winner ids are real players" % tag)

	var teams: Array = res.get("teams", [])
	eq(teams.size(), 3, "%s: three team rows" % tag)
	if teams.size() != 3:
		return
	var top_stars: int = GameRules.top_ninja_stars(st)
	var team_order_ok := true
	var penalties_total := 0
	var member_count := 0
	var member_total_score := 0
	var winner_team_row: Dictionary = {}
	for ti in 3:
		var row: Dictionary = teams[ti]
		if str(row.get("team", "")) != str(CardCatalog.TEAM_ORDER[ti]):
			team_order_ok = false
		for key2 in ["team", "base_score", "penalty", "score", "members"]:
			check(row.has(key2), "%s: team row %d has key %s" % [tag, ti, str(key2)])
		var members: Array = row.get("members", [])
		member_count += members.size()
		var sum_total := 0
		var member_ids: Array = []
		var exp_ids: Array = []
		for pid_v in st.seat_order:
			if str(st.players[int(pid_v)].team) == str(row.get("team", "")):
				exp_ids.append(int(pid_v))
		for m_v in members:
			var m: Dictionary = m_v
			member_ids.append(int(m.get("player_id", -1)))
			sum_total += int(m.get("total", 0))
			eq(str(m.get("team", "")), str(row.get("team", "")), "%s: member team matches its team row" % tag)
		eq(member_ids, exp_ids, "%s: team %s members are its players in seat order" % [tag, str(row.get("team", ""))])
		eq(int(row.get("base_score", -1)), sum_total, "%s: base_score == sum of member totals" % tag)
		member_total_score += sum_total
		var penalty: int = int(row.get("penalty", -1))
		check(penalty == 0 or penalty == 3, "%s: team penalty is 0 or 3 (%d)" % [tag, penalty])
		penalties_total += penalty
		eq(int(row.get("score", 0)), int(row.get("base_score", 0)) - penalty, "%s: score == base_score - penalty" % tag)
		if str(row.get("team", "")) == winner_team:
			winner_team_row = row
			eq(member_ids, winner_ids, "%s: winner_player_ids are the winning team members in seat order" % tag)
		else:
			for rid in member_ids:
				check(not winner_ids.has(int(rid)), "%s: only winning team players are winners" % tag)
	check(team_order_ok, "%s: teams ordered shogun_samurai, ninja, ronin" % tag)
	eq(member_count, int(st.player_count), "%s: team members cover every player" % tag)
	check(not winner_team_row.is_empty(), "%s: winning team row found" % tag)

	# --- Victory of Honor: highest score wins, ties: Ninja > Shogun/Samurai > Ronin ---
	if reason == Enums.REASON_VICTORY_OF_HONOR:
		var best_team := ""
		var best_score := -1000000
		var best_prio := -1
		for row3_v in teams:
			var row3: Dictionary = row3_v
			if (row3.get("members", []) as Array).is_empty():
				continue
			var sc: int = int(row3.get("score", -1))
			var pr := 1
			var tname: String = str(row3.get("team", ""))
			if tname == Enums.TEAM_NINJA:
				pr = 3
			elif tname == Enums.TEAM_SHOGUN_SAMURAI:
				pr = 2
			if sc > best_score or (sc == best_score and pr > best_prio):
				best_score = sc
				best_prio = pr
				best_team = tname
		eq(winner_team, best_team, "%s: winner = highest score with Ninja > SS > Ronin tie-break" % tag)

	# --- Swordmaster ---
	var sm: Variant = res.get("swordmaster_player_id", null)
	if reason == Enums.REASON_VICTORY_OF_SWORDMASTER:
		if check(sm != null, "%s: swordmaster_player_id is set" % tag):
			var sm_id: int = int(sm)
			if check(st.has_player(sm_id), "%s: swordmaster is a real player" % tag):
				eq(str(st.players[sm_id].team), winner_team, "%s: winner_team is the swordmaster's team" % tag)
				check(int(st.players[sm_id].resilience) > 0, "%s: swordmaster survived (resilience > 0)" % tag)
				eq(GameRules.survivors(st).size(), 1, "%s: swordmaster is the only survivor" % tag)
	else:
		eq(sm, null, "%s: swordmaster_player_id is null for Victory of Honor" % tag)

	# --- Deadly Strike ---
	var ds: Dictionary = res.get("deadly_strike", {})
	for key3 in ["applied", "team", "defeated_id", "by_id"]:
		check(ds.has(key3), "%s: deadly_strike has key %s" % [tag, str(key3)])
	var applied: bool = bool(ds.get("applied", false))
	var ds_team: String = str(ds.get("team", ""))
	var fd: Dictionary = st.final_defeat
	if applied:
		check(ds_team in CardCatalog.TEAM_ORDER, "%s: deadly_strike.team valid" % tag)
		eq(penalties_total, 3, "%s: exactly one team gets the -3 penalty" % tag)
		var pen_team := ""
		for row4_v in teams:
			if int((row4_v as Dictionary).get("penalty", 0)) == 3:
				pen_team = str((row4_v as Dictionary).get("team", ""))
		eq(ds_team, pen_team, "%s: penalty is applied to deadly_strike.team" % tag)
		var def_id: int = int(ds.get("defeated_id", -1))
		var by_id: int = int(ds.get("by_id", -1))
		check(st.has_player(def_id) and st.has_player(by_id), "%s: deadly ids are players" % tag)
		if st.has_player(def_id) and st.has_player(by_id):
			check(def_id != by_id, "%s: deadly defeated != by" % tag)
			eq(str(st.players[def_id].team), ds_team, "%s: defeated belongs to the deadly team" % tag)
			eq(str(st.players[by_id].team), ds_team, "%s: defeater belongs to the deadly team" % tag)
		eq(fd, {"defeated_id": def_id, "by_id": by_id}, "%s: final_defeat matches deadly_strike" % tag)
	else:
		check(ds_team == "", "%s: no deadly team when not applied" % tag)
		eq(int(ds.get("defeated_id", 0)), -1, "%s: deadly defeated_id is -1" % tag)
		eq(int(ds.get("by_id", 0)), -1, "%s: deadly by_id is -1" % tag)
		eq(penalties_total, 0, "%s: no team penalized when deadly not applied" % tag)
		if not fd.is_empty():
			check(st.has_player(int(fd.get("defeated_id", -1))) and st.has_player(int(fd.get("by_id", 0))), "%s: final_defeat ids are players" % tag)
		if reason == Enums.REASON_VICTORY_OF_SWORDMASTER:
			eq(fd, {}, "%s: no final_defeat for Victory of the Swordmaster" % tag)

	# --- Player rows ---
	var rows: Array = res.get("players", [])
	eq(rows.size(), int(st.player_count), "%s: players rows == player count" % tag)
	var flat_ids: Array = []
	var expected_ids: Array = []
	for team_id in CardCatalog.TEAM_ORDER:
		for pid6_v in st.seat_order:
			if str(st.players[int(pid6_v)].team) == str(team_id):
				expected_ids.append(int(pid6_v))
	var row_ok := true
	for row5_v in rows:
		var row5: Dictionary = row5_v
		var pid5: int = int(row5.get("player_id", -1))
		flat_ids.append(pid5)
		var p5: Variant = st.players.get(pid5, null)
		if p5 == null:
			row_ok = false
			check(false, "%s: result row for unknown player %d" % [tag, pid5])
			continue
		var mismatches: Array = []
		for key4 in ["player_id", "name", "role", "team", "ninja_stars", "character", "character_name", "honor", "multiplier", "honor_score", "daimyo_bonus", "total", "resilience", "max_resilience", "is_winner"]:
			if not row5.has(key4):
				mismatches.append("missing:" + str(key4))
		var cname: String = str(CardCatalog.get_character(str(p5.character)).get("name", ""))
		var mult: int = CardCatalog.multiplier(str(p5.role), int(st.player_count), int(p5.ninja_stars), top_stars)
		var daimyo := 0
		if str(p5.role) != Enums.ROLE_RONIN:
			for uid3_v in p5.hand:
				if st.card_def(int(uid3_v)) == "daimyo":
					daimyo += 1
		if str(row5.get("name", "")) != str(p5.name): mismatches.append("name")
		if str(row5.get("role", "")) != str(p5.role): mismatches.append("role")
		if str(row5.get("team", "")) != str(p5.team): mismatches.append("team")
		if int(row5.get("ninja_stars", -1)) != int(p5.ninja_stars): mismatches.append("ninja_stars")
		if str(row5.get("character", "")) != str(p5.character): mismatches.append("character")
		if str(row5.get("character_name", "")) != cname: mismatches.append("character_name")
		if int(row5.get("honor", -1)) != int(p5.honor): mismatches.append("honor")
		if int(row5.get("multiplier", -2)) != mult: mismatches.append("multiplier")
		if int(row5.get("honor_score", -1)) != int(p5.honor) * mult: mismatches.append("honor_score")
		if int(row5.get("daimyo_bonus", -1)) != daimyo: mismatches.append("daimyo_bonus")
		if int(row5.get("total", -1)) != int(p5.honor) * mult + daimyo: mismatches.append("total")
		if int(row5.get("resilience", -1)) != int(p5.resilience): mismatches.append("resilience")
		if int(row5.get("max_resilience", -1)) != int(p5.max_resilience): mismatches.append("max_resilience")
		if bool(row5.get("is_winner", false)) != winner_ids.has(pid5): mismatches.append("is_winner")
		if not mismatches.is_empty():
			row_ok = false
			check(false, "%s: result row for p%d mismatches: %s" % [tag, pid5, str(mismatches)])
	eq(flat_ids, expected_ids, "%s: result.players grouped by team, seat order inside" % tag)
	check(row_ok, "%s: all player rows match state and scoring" % tag)
