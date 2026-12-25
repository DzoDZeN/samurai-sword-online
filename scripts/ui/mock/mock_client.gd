extends Node
## Local stand-in for ClientController used ONLY by --ui-mock previews.
## Implements the same signals/commands/state surface as the real client and
## evaluates a tiny subset of actions locally so screens can be previewed and
## clicked without a server. Never used in normal client/server mode.

signal connection_state_changed(state: String, message: String)
signal join_failed(code: String, message: String)
signal lobby_changed(lobby: Dictionary)
signal game_started()
signal game_updated(events: Array)
signal game_aborted(reason: String, message: String)
signal game_finished(result: Dictionary)
signal session_reset()
signal disconnected(reason: String, message: String)
signal action_rejected(request_id: int, code: String, message: String)
signal notice(text: String, kind: String)

const MockReplica = preload("res://scripts/ui/mock/mock_replica.gd")
const UiTexts = preload("res://scripts/ui/ui_texts.gd")

const LOCAL_ID := 1
const SESSION_NONE := "none"
const SESSION_LOBBY := "lobby"
const SESSION_IN_GAME := "in_game"
const SESSION_FINISHED := "finished"
const HAND_LIMIT := 7
const OPPONENT_DELAY := 1.5
const SEATS := [1, 2, 3, 4]
const MOCK_NAMES := {1: "Vlad", 2: "Akira", 3: "Kenji", 4: "Mika"}
const DECK_CYCLE := ["bo", "wakizashi", "shuriken", "parry", "battle_cry", "armor", "focus", "diversion", "breathing", "naginata"]

# --- Read-only state for UI (same names as ClientController) ---
var lobby: Dictionary = {}
var replica = MockReplica.new()
var result: Dictionary = {}
var player_id: int = LOCAL_ID
var in_game: bool = false
var session_state: String = SESSION_NONE
var last_join_params: Dictionary = {}
var session_id: String = "mock-session"
var resume_token: String = ""
var is_admin: bool = false

# --- Internal mock state ---
var _players: Dictionary = {}
var _seat_order: Array = []
var _table: Dictionary = {}
var _events: Array = []
var _revision: int = 16
var _uid: int = 700
var _request_seq: int = 0
var _lobby_ready: Dictionary = {}
var _lobby_connected: Dictionary = {}
var _lobby_ids: Array = []
var _opponent_tick_scheduled: bool = false
var _pending_admin: bool = false


# =============================================================================
# Preview scenarios
# =============================================================================

## screen: menu | connection | lobby | table | pending | result
## pending_type: parry | battle_cry | jujutsu | bushido | ieyasu_draw
## state_name: ready | waiting | discard | nobunaga | error | finished | swordmaster
func prepare(screen: String, pending_type: String = "", state_name: String = "") -> void:
	_reset_all()
	var scr := screen.strip_edges().to_lower()
	var ptype := pending_type.strip_edges().to_lower()
	var st := state_name.strip_edges().to_lower()
	# "admin" / "admin_<state>" enables the admin preview mode (e.g. admin_ready).
	var admin_preview := st == "admin" or st.begins_with("admin_")
	if admin_preview:
		st = st.substr(6)
		if st.begins_with("_"):
			st = st.substr(1)
		is_admin = true
	if scr == "pending":
		scr = "table"
		if ptype == "":
			ptype = "parry"
	match scr:
		"lobby":
			_build_lobby_state(st)
			lobby = _lobby_view("finished" if st == "finished" else "lobby")
			session_state = SESSION_FINISHED if st == "finished" else SESSION_LOBBY
		"table":
			if st == "finished":
				_build_finished_table()
				_publish_initial_table()
				result = _build_result("victory_of_swordmaster" if st == "swordmaster" else "victory_of_honor")
				replica.set_result(result)
				session_state = SESSION_FINISHED
				in_game = false
				lobby = _lobby_view("finished")
			else:
				_build_table_state(ptype, st)
				_publish_initial_table()
				session_state = SESSION_IN_GAME
				in_game = true
				lobby = _lobby_view("in_game")
		"result":
			_build_finished_table()
			_publish_initial_table()
			result = _build_result("victory_of_swordmaster" if st == "swordmaster" else "victory_of_honor")
			replica.set_result(result)
			session_state = SESSION_FINISHED
			in_game = false
			lobby = _lobby_view("finished")
		_:
			pass


func _reset_all() -> void:
	lobby = {}
	result = {}
	_players = {}
	_seat_order = []
	_table = {}
	_events = []
	_lobby_ready = {}
	_lobby_connected = {}
	_lobby_ids = []
	_revision = 16
	_uid = 700
	_request_seq = 0
	_opponent_tick_scheduled = false
	player_id = LOCAL_ID
	in_game = false
	session_state = SESSION_NONE
	is_admin = false
	_pending_admin = false
	replica.clear()
	last_join_params = {}


## Emits a demo rejection + notice so --ui-mock-state=error can show toasts.
func emit_demo_error() -> void:
	_request_seq += 1
	call_deferred("_defer_rejected", _request_seq, "STALE_REVISION", "Состояние партии устарело — запрошена актуальная версия.")
	call_deferred("_defer_notice", "Соединение стабильно: задержка 24 мс.", "info")


# =============================================================================
# Commands (UI -> mock server)
# =============================================================================

func connect_to_server(address: String, port: int, player_name: String, password: String, _resume: bool = true, admin_password: String = "") -> void:
	last_join_params = {
		"address": address,
		"port": port,
		"player_name": player_name,
		"password": password,
		"admin_password": admin_password,
	}
	_pending_admin = admin_password != ""
	call_deferred("_defer_conn", "connecting", "")
	_schedule(0.45, _mock_join_accept)


func disconnect_from_server() -> void:
	_reset_session_only()
	call_deferred("_defer_conn", "idle", "")


func set_ready(ready: bool) -> void:
	if session_state != SESSION_LOBBY:
		_reject("NOT_IN_LOBBY", "Сейчас нельзя изменить готовность.")
		return
	_lobby_ready[LOCAL_ID] = ready
	_revision += 1
	lobby = _lobby_view("lobby")
	call_deferred("_defer_lobby", lobby)


func request_start_game() -> void:
	if session_state != SESSION_LOBBY or not bool(lobby.get("can_start", false)):
		_reject("CANNOT_START", "Не все игроки готовы к игре.")
		return
	session_state = SESSION_IN_GAME
	in_game = true
	_result_mode_off()
	_build_table_state("", "")
	_revision += 1
	publish_initial_table_now()
	lobby = _lobby_view("in_game")
	call_deferred("_defer_game_started")


func request_rematch() -> void:
	if session_state != SESSION_FINISHED:
		_reject("NOT_IN_LOBBY", "Реванш доступен только после окончания партии.")
		return
	if not _is_owner():
		_reject("NOT_OWNER", "Реванш может запросить только владелец лобби.")
		return
	_lobby_ready = {1: false, 2: false, 3: false, 4: false}
	call_deferred("_mock_rematch_reset")


func request_kick_all() -> void:
	if session_state != SESSION_LOBBY:
		_reject("NOT_IN_LOBBY", "Исключить всех можно только в лобби.")
		return
	if not _is_owner():
		_reject("NOT_OWNER", "Это действие может выполнить только владелец лобби.")
		return
	if _lobby_ids.size() <= 1:
		call_deferred("_defer_lobby", lobby)
		return
	_lobby_ids = [LOCAL_ID]
	_lobby_ready = {LOCAL_ID: bool(_lobby_ready.get(LOCAL_ID, false))}
	_lobby_connected = {LOCAL_ID: true}
	_revision += 1
	lobby = _lobby_view("lobby")
	call_deferred("_defer_lobby", lobby)


func request_kick_player(player_id: int) -> void:
	if not is_admin:
		_reject("NOT_ADMIN", "Это действие может выполнить только администратор.")
		return
	if player_id <= 0 or player_id == LOCAL_ID or not _lobby_ids.has(player_id):
		_reject("INVALID_TARGET", "Игрок не найден.")
		return
	var was_in_game: bool = session_state == SESSION_IN_GAME
	_lobby_ids.erase(player_id)
	_lobby_ready.erase(player_id)
	_lobby_connected.erase(player_id)
	_revision += 1
	if was_in_game:
		# Kick during a match aborts it and returns everyone to the lobby.
		session_state = SESSION_LOBBY
		in_game = false
		_table = {}
		_players = {}
		_seat_order = []
		_events = []
		result = {}
		replica.clear()
		_lobby_ready = {}
		for raw_id in _lobby_ids:
			_lobby_ready[int(raw_id)] = false
		lobby = _lobby_view("lobby")
		call_deferred("_defer_game_aborted", "player_kicked", "Игрок исключён администратором. Партия отменена.")
		call_deferred("_defer_lobby", lobby)
		return
	lobby = _lobby_view("finished" if session_state == SESSION_FINISHED else "lobby")
	call_deferred("_defer_lobby", lobby)


func request_state() -> void:
	if session_state == SESSION_IN_GAME:
		call_deferred("_defer_game_updated", [])
	elif session_state == SESSION_LOBBY or session_state == SESSION_FINISHED:
		call_deferred("_defer_lobby", lobby)


func leave_session() -> void:
	_reset_session_only()
	call_deferred("_defer_conn", "idle", "")
	call_deferred("_defer_disconnected", "left", "Вы покинули сессию.")


func clear_resume() -> void:
	resume_token = ""


func play_card(card_uid: int, params: Dictionary = {}) -> void:
	if session_state != SESSION_IN_GAME or _table.is_empty():
		_reject("NOT_IN_GAME", "Партия ещё не началась.")
		return
	var raw_pending: Variant = _table.get("pending", null)
	if typeof(raw_pending) == TYPE_DICTIONARY and not (raw_pending as Dictionary).is_empty():
		_reject("ACTION_NOT_ALLOWED", "Сейчас ожидается ответ игрока.")
		return
	if str(_table.get("status", "")) != "in_progress":
		_reject("GAME_ALREADY_FINISHED", "Партия уже завершена.")
		return
	if int(_table.get("active_player_id", 0)) != player_id:
		_reject("NOT_YOUR_TURN", "Сейчас не ваш ход.")
		return
	if str(_table.get("phase", "")) != "play":
		_reject("ACTION_NOT_ALLOWED", "Сейчас нельзя играть карты.")
		return
	var me: Dictionary = _players[player_id]
	var hand: Array = me["hand"]
	var idx := _find_hand_index(hand, card_uid)
	if idx < 0:
		_reject("CARD_NOT_IN_HAND", "Этой карты нет в руке.")
		return
	var ref: Dictionary = hand[idx]
	var def_id := str(ref.get("def", ""))
	var info: Dictionary = UiTexts.card(def_id)
	var ctype := str(info.get("type", "action"))
	var target_id := UiTexts.i(params.get("target_id", 0), 0)

	if def_id == "parry":
		_reject("ACTION_NOT_ALLOWED", "«Парирование» играется только в ответ на атаку или «Боевой клич».")
		return
	if def_id == "bushido" and _bushido_in_play():
		_reject("ACTION_NOT_ALLOWED", "«Бусидо» уже лежит в игре.")
		return
	if ctype == "weapon":
		if int(me.get("weapons_played", 0)) >= int(me.get("weapons_limit", 1)):
			_reject("ACTION_NOT_ALLOWED", "Лимит атак оружием в этом ходу исчерпан.")
			return
		if target_id == player_id or not _players.has(target_id):
			_reject("INVALID_TARGET", "Выберите другого игрока целью атаки.")
			return

	hand.remove_at(idx)
	var events: Array = []
	if ctype == "weapon":
		me["in_play"].append(ref)
		me["weapons_played"] = int(me.get("weapons_played", 0)) + 1
		events.append({"type": "card_played", "player_id": player_id, "card": ref, "target_id": target_id})
		var target: Dictionary = _players[target_id]
		var dmg := UiTexts.i(info.get("damage", 1), 1)
		for raw_prop in me["in_play"]:
			if typeof(raw_prop) == TYPE_DICTIONARY and str((raw_prop as Dictionary).get("def", "")) == "fast_draw":
				dmg += 1
		if str(me.get("character", "")) == "musashi":
			dmg += 1
		if str(target.get("character", "")) == "ginchiyo":
			dmg = maxi(1, dmg - 1)
		var rp_before := int(target.get("resilience", 0))
		target["resilience"] = maxi(0, rp_before - dmg)
		var rp_lost := rp_before - int(target["resilience"])
		var defeated := rp_before > 0 and int(target["resilience"]) <= 0
		events.append({
			"type": "attack_resolved", "attacker_id": player_id, "target_id": target_id,
			"wounds": dmg, "rp_lost": rp_lost, "parried": false, "defeated": defeated,
		})
		if defeated:
			events.append({"type": "player_defeated", "player_id": target_id, "by_player_id": player_id})
			events.append({"type": "honor_transferred", "from_id": target_id, "to_id": player_id, "amount": 1})
			target["honor"] = maxi(0, int(target.get("honor", 0)) - 1)
			me["honor"] = int(me.get("honor", 0)) + 1
			target["in_play"] = []
	elif ctype == "property":
		me["in_play"].append(ref)
		events.append({"type": "card_played", "player_id": player_id, "card": ref})
	else:
		match def_id:
			"breathing":
				events.append({"type": "card_played", "player_id": player_id, "card": ref, "target_id": target_id})
				var before_res := int(me.get("resilience", 0))
				me["resilience"] = int(me.get("max_resilience", before_res))
				if int(me["resilience"]) > before_res:
					events.append({"type": "healed", "player_id": player_id, "amount": int(me["resilience"]) - before_res})
				_draw_cards(target_id, 1, events)
			"diversion":
				events.append({"type": "card_played", "player_id": player_id, "card": ref, "target_id": target_id})
				events.append({"type": "diversion", "player_id": player_id, "target_id": target_id})
				if _players.has(target_id):
					var th: Array = _players[target_id]["hand"]
					if not th.is_empty():
						var stolen: Dictionary = th.pop_back()
						hand.append(stolen)
			"geisha":
				events.append({"type": "card_played", "player_id": player_id, "card": ref, "target_id": target_id})
				if _players.has(target_id):
					var gt: Dictionary = _players[target_id]
					var removed: Dictionary = {}
					if UiTexts.s(params.get("mode", "hand")) == "property":
						var prop_uid := UiTexts.i(params.get("property_uid", -1), -1)
						var in_play: Array = gt["in_play"]
						for i in range(in_play.size() - 1, -1, -1):
							if typeof(in_play[i]) == TYPE_DICTIONARY and int((in_play[i] as Dictionary).get("uid", -2)) == prop_uid:
								removed = in_play[i]
								in_play.remove_at(i)
								break
					if removed.is_empty():
						var gh: Array = gt["hand"]
						if not gh.is_empty():
							removed = gh.pop_back()
					if not removed.is_empty():
						_table["discard"].append(removed)
						events.append({"type": "card_discarded", "player_id": target_id, "card": removed, "reason": "geisha"})
			"battle_cry", "jujutsu":
				events.append({"type": "card_played", "player_id": player_id, "card": ref})
			"tea_ceremony":
				events.append({"type": "card_played", "player_id": player_id, "card": ref})
				_draw_cards(player_id, 3, events)
				for raw_pid in _seat_order:
					var pid := int(raw_pid)
					if pid != player_id:
						_draw_cards(pid, 1, events)
			"daimyo":
				events.append({"type": "card_played", "player_id": player_id, "card": ref})
				_draw_cards(player_id, 2, events)
			_:
				events.append({"type": "card_played", "player_id": player_id, "card": ref})
	_publish(events)


func end_turn() -> void:
	if session_state != SESSION_IN_GAME or _table.is_empty():
		_reject("NOT_IN_GAME", "Партия ещё не началась.")
		return
	var raw_pending: Variant = _table.get("pending", null)
	if typeof(raw_pending) == TYPE_DICTIONARY and not (raw_pending as Dictionary).is_empty():
		_reject("ACTION_NOT_ALLOWED", "Нельзя завершить ход, пока ожидается ответ.")
		return
	if int(_table.get("active_player_id", 0)) != player_id:
		_reject("NOT_YOUR_TURN", "Сейчас не ваш ход.")
		return
	if str(_table.get("phase", "")) != "play":
		_reject("ACTION_NOT_ALLOWED", "Сейчас не фаза игры.")
		return
	var me: Dictionary = _players[player_id]
	var hand: Array = me["hand"]
	if hand.size() > HAND_LIMIT:
		_table["phase"] = "discard"
		_publish([{"type": "phase_changed", "phase": "discard"}])
		return
	var events: Array = []
	_advance_from_local(events)
	_publish(events)
	_schedule(OPPONENT_DELAY, _mock_opponent_tick)


func discard_card(card_uid: int) -> void:
	if session_state != SESSION_IN_GAME or _table.is_empty():
		_reject("NOT_IN_GAME", "Партия ещё не началась.")
		return
	if int(_table.get("active_player_id", 0)) != player_id or str(_table.get("phase", "")) != "discard":
		_reject("ACTION_NOT_ALLOWED", "Сейчас не фаза сброса.")
		return
	var raw_pending: Variant = _table.get("pending", null)
	if typeof(raw_pending) == TYPE_DICTIONARY and not (raw_pending as Dictionary).is_empty():
		_reject("ACTION_NOT_ALLOWED", "Сейчас ожидается ответ.")
		return
	var me: Dictionary = _players[player_id]
	var hand: Array = me["hand"]
	if hand.size() <= HAND_LIMIT:
		_reject("ACTION_NOT_ALLOWED", "В руке уже не больше 7 карт.")
		return
	var idx := _find_hand_index(hand, card_uid)
	if idx < 0:
		_reject("CARD_NOT_IN_HAND", "Этой карты нет в руке.")
		return
	var ref: Dictionary = hand[idx]
	hand.remove_at(idx)
	_table["discard"].append(ref)
	_publish([{"type": "card_discarded", "player_id": player_id, "card": ref, "reason": "excess"}])
	if hand.size() <= HAND_LIMIT:
		_schedule(0.35, _mock_after_discard)


func use_ability(ability: String) -> void:
	if session_state != SESSION_IN_GAME or _table.is_empty():
		_reject("NOT_IN_GAME", "Партия ещё не началась.")
		return
	var raw_pending: Variant = _table.get("pending", null)
	if typeof(raw_pending) == TYPE_DICTIONARY and not (raw_pending as Dictionary).is_empty():
		_reject("ACTION_NOT_ALLOWED", "Сейчас ожидается ответ.")
		return
	if int(_table.get("active_player_id", 0)) != player_id or str(_table.get("phase", "")) != "play":
		_reject("ACTION_NOT_ALLOWED", "Способность доступна только в вашу фазу игры.")
		return
	var me: Dictionary = _players[player_id]
	if ability != "nobunaga_draw" or str(me.get("character", "")) != "nobunaga":
		_reject("ABILITY_NOT_AVAILABLE", "У вашего персонажа нет этой способности.")
		return
	if int(me.get("resilience", 0)) < 2:
		_reject("ABILITY_NOT_AVAILABLE", "Недостаточно стойкости: нужно минимум 2.")
		return
	me["resilience"] = int(me["resilience"]) - 1
	var events: Array = [{"type": "resilience_discarded", "player_id": player_id, "amount": 1, "resilience_left": int(me["resilience"])}]
	_draw_cards(player_id, 1, events)
	_publish(events)


func respond(decision: String, card_uid: int = -1) -> void:
	if session_state != SESSION_IN_GAME or _table.is_empty():
		_reject("NOT_IN_GAME", "Партия ещё не началась.")
		return
	var raw_pending: Variant = _table.get("pending", null)
	if typeof(raw_pending) != TYPE_DICTIONARY or (raw_pending as Dictionary).is_empty():
		_reject("NO_PENDING", "Сейчас не требуется ваш ответ.")
		return
	var pending: Dictionary = raw_pending
	if UiTexts.i(pending.get("actor_id", -1), -1) != player_id:
		_reject("NOT_PENDING_ACTOR", "Сейчас отвечает другой игрок.")
		return
	var opts: Array = _pending_options()
	if not opts.has(decision):
		_reject("INVALID_DECISION", "Такой вариант ответа сейчас недоступен.")
		return
	var ptype := UiTexts.s(pending.get("type", ""))
	var pub: Dictionary = UiTexts.d(pending.get("public", {}))
	var me: Dictionary = _players[player_id]
	var events: Array = []
	match ptype:
		"parry":
			if decision == "parry" or decision == "weapon_parry":
				if not _respond_parry_card(me, card_uid, decision == "weapon_parry", events):
					_reject("INVALID_CARD", "Выберите подходящую карту для ответа.")
					return
			else:
				var dmg := maxi(1, UiTexts.i(pub.get("weapon_damage", 1), 1))
				var rp_before := int(me.get("resilience", 0))
				me["resilience"] = maxi(0, rp_before - dmg)
				events.append({
					"type": "attack_resolved",
					"attacker_id": UiTexts.i(pub.get("attacker_id", -1), -1),
					"target_id": player_id, "wounds": dmg, "rp_lost": rp_before - int(me["resilience"]),
					"parried": false, "defeated": rp_before > 0 and int(me["resilience"]) <= 0,
				})
		"battle_cry":
			if decision == "parry" or decision == "weapon_parry":
				if not _respond_parry_card(me, card_uid, decision == "weapon_parry", events):
					_reject("INVALID_CARD", "Выберите подходящую карту для ответа.")
					return
			else:
				_wound(me, 1, "battle_cry", events)
		"jujutsu":
			if decision == "discard_weapon":
				if not _discard_response_weapon(me, card_uid, "jujutsu", events):
					_reject("INVALID_CARD", "Выберите оружие в руке, чтобы сбросить его.")
					return
			else:
				_wound(me, 1, "jujutsu", events)
		"bushido":
			if decision == "discard_weapon":
				if not _discard_response_weapon(me, card_uid, "bushido", events):
					_reject("INVALID_CARD", "Выберите оружие в руке, чтобы сбросить его.")
					return
			else:
				me["honor"] = maxi(0, int(me.get("honor", 0)) - 1)
				events.append({"type": "honor_lost", "player_id": player_id, "amount": 1, "reason": "bushido", "honor_left": int(me["honor"])})
		"ieyasu_draw":
			if decision == "take_discard":
				var discard: Array = _table.get("discard", [])
				if discard.is_empty():
					_reject("INVALID_DECISION", "Сброс пуст — взять карту нельзя.")
					return
				var top: Dictionary = discard.pop_back()
				me["hand"].append(top)
				events.append({"type": "card_taken_from_discard", "player_id": player_id, "card": top})
			else:
				_draw_cards(player_id, 1, events)
		_:
			pass
	_table["pending"] = null
	_publish(events)
	if int(_table.get("active_player_id", -1)) != player_id:
		_schedule(OPPONENT_DELAY, _mock_opponent_tick)


# =============================================================================
# Mock server flow (timers)
# =============================================================================

func _mock_join_accept() -> void:
	session_state = SESSION_LOBBY
	in_game = false
	is_admin = _pending_admin
	_build_lobby_state("")
	lobby = _lobby_view("lobby")
	call_deferred("_defer_join_ok")


func _defer_join_ok() -> void:
	connection_state_changed.emit("joined", "")
	lobby_changed.emit(lobby)


func _mock_rematch_reset() -> void:
	session_state = SESSION_LOBBY
	in_game = false
	_table = {}
	_players = {}
	_events = []
	result = {}
	replica.clear()
	_lobby_ids = SEATS.duplicate()
	lobby = _lobby_view("lobby")
	session_reset.emit()
	lobby_changed.emit(lobby)


func _mock_after_discard() -> void:
	if session_state != SESSION_IN_GAME or _table.is_empty():
		return
	if int(_table.get("active_player_id", 0)) != player_id or str(_table.get("phase", "")) != "discard":
		return
	var raw_pending: Variant = _table.get("pending", null)
	if typeof(raw_pending) == TYPE_DICTIONARY and not (raw_pending as Dictionary).is_empty():
		return
	var me: Dictionary = _players[player_id]
	if (me["hand"] as Array).size() > HAND_LIMIT:
		return
	var events: Array = []
	_advance_from_local(events)
	_publish(events)
	_schedule(OPPONENT_DELAY, _mock_opponent_tick)


func _mock_opponent_tick() -> void:
	_opponent_tick_scheduled = false
	if session_state != SESSION_IN_GAME or _table.is_empty():
		return
	if str(_table.get("status", "")) != "in_progress":
		return
	var raw_pending: Variant = _table.get("pending", null)
	if typeof(raw_pending) == TYPE_DICTIONARY and not (raw_pending as Dictionary).is_empty():
		return
	var cur := int(_table.get("active_player_id", 0))
	if cur == player_id:
		return
	var events: Array = [{"type": "turn_ended", "player_id": cur}]
	var next_id := _next_player_id(cur)
	_table["active_player_id"] = next_id
	_table["turn_number"] = int(_table.get("turn_number", 1)) + 1
	_table["phase"] = "play"
	if _players.has(next_id):
		_players[next_id]["weapons_played"] = 0
	events.append({"type": "turn_started", "turn_number": int(_table["turn_number"]), "player_id": next_id})
	events.append({"type": "phase_changed", "phase": "play"})
	_publish(events)
	if next_id != player_id:
		_schedule(OPPONENT_DELAY, _mock_opponent_tick)


func _schedule(seconds: float, callback: Callable) -> void:
	var tree := get_tree()
	if tree == null:
		return
	var timer := tree.create_timer(seconds, true, false, true)
	if timer != null:
		timer.timeout.connect(callback)


# =============================================================================
# Deferred signal emitters
# =============================================================================

func _defer_conn(state: String, message: String) -> void:
	connection_state_changed.emit(state, message)


func _defer_lobby(lobby_arg: Dictionary) -> void:
	lobby_changed.emit(lobby_arg)


func _defer_game_started() -> void:
	game_started.emit()


func _defer_game_updated(events: Array) -> void:
	game_updated.emit(events)


func _defer_disconnected(reason: String, message: String) -> void:
	disconnected.emit(reason, message)


func _defer_game_aborted(reason: String, message: String) -> void:
	game_aborted.emit(reason, message)


func _defer_rejected(request_id: int, code: String, message: String) -> void:
	action_rejected.emit(request_id, code, message)


func _defer_notice(text: String, kind: String) -> void:
	notice.emit(text, kind)


func _reject(code: String, message: String) -> void:
	_request_seq += 1
	call_deferred("_defer_rejected", _request_seq, code, message)


func _reset_session_only() -> void:
	lobby = {}
	result = {}
	_players = {}
	_seat_order = []
	_table = {}
	_events = []
	in_game = false
	session_state = SESSION_NONE
	is_admin = false
	_pending_admin = false
	replica.clear()


func _result_mode_off() -> void:
	result = {}
	replica.set_result({})


# =============================================================================
# Table helpers
# =============================================================================

func _find_hand_index(hand: Array, uid: int) -> int:
	for i in hand.size():
		if typeof(hand[i]) == TYPE_DICTIONARY and int((hand[i] as Dictionary).get("uid", -2)) == uid:
			return i
	return -1


func _has_def_in_hand(player: Dictionary, def_id: String) -> bool:
	for raw in player.get("hand", []):
		if typeof(raw) == TYPE_DICTIONARY and str((raw as Dictionary).get("def", "")) == def_id:
			return true
	return false


func _has_weapon_in_hand(player: Dictionary) -> bool:
	for raw in player.get("hand", []):
		if typeof(raw) == TYPE_DICTIONARY and UiTexts.card_type(str((raw as Dictionary).get("def", ""))) == "weapon":
			return true
	return false


func _bushido_in_play() -> bool:
	for pid in _players.keys():
		var p: Dictionary = _players[pid]
		for raw in p.get("in_play", []):
			if typeof(raw) == TYPE_DICTIONARY and str((raw as Dictionary).get("def", "")) == "bushido":
				return true
	return false


func _next_player_id(cur: int) -> int:
	var idx := _seat_order.find(cur)
	if idx < 0:
		return player_id
	return int(_seat_order[(idx + 1) % _seat_order.size()])


func _mk_cards(defs: Array, start_uid: int) -> Array:
	var out: Array = []
	for i in defs.size():
		out.append({"uid": start_uid + i, "def": str(defs[i])})
	return out


func _draw_cards(pid: int, count: int, events: Array) -> void:
	if not _players.has(pid) or count <= 0:
		return
	var p: Dictionary = _players[pid]
	var deck := int(_table.get("deck_count", 0))
	var n := mini(count, deck)
	if n <= 0:
		return
	var hand: Array = p["hand"]
	for i in n:
		_uid += 1
		var def_id: String = DECK_CYCLE[_uid % DECK_CYCLE.size()]
		hand.append({"uid": _uid, "def": def_id})
	_table["deck_count"] = deck - n
	events.append({"type": "card_drawn", "player_id": pid, "count": n})


func _wound(me: Dictionary, amount: int, source_type: String, events: Array) -> void:
	var rp_before := int(me.get("resilience", 0))
	me["resilience"] = maxi(0, rp_before - amount)
	events.append({"type": "wounds_dealt", "target_id": player_id, "source_type": source_type, "rp_left": int(me["resilience"])})


func _respond_parry_card(me: Dictionary, uid: int, weapon_parry: bool, events: Array) -> bool:
	if weapon_parry:
		if not _has_weapon_in_hand(me) or (me["hand"] as Array).size() < 2:
			return false
	else:
		if not _has_def_in_hand(me, "parry"):
			return false
	var idx := _find_hand_index(me["hand"], uid)
	if idx < 0:
		return false
	var ref: Dictionary = me["hand"][idx]
	var def_id := str(ref.get("def", ""))
	if weapon_parry and UiTexts.card_type(def_id) != "weapon":
		return false
	if not weapon_parry and def_id != "parry":
		return false
	(me["hand"] as Array).remove_at(idx)
	(_table["discard"] as Array).append(ref)
	events.append({"type": "parry_played", "player_id": player_id, "card": ref, "weapon_parry": weapon_parry})
	return true


func _discard_response_weapon(me: Dictionary, uid: int, reason: String, events: Array) -> bool:
	if not _has_weapon_in_hand(me):
		return false
	var idx := _find_hand_index(me["hand"], uid)
	if idx < 0:
		return false
	var ref: Dictionary = me["hand"][idx]
	if UiTexts.card_type(str(ref.get("def", ""))) != "weapon":
		return false
	(me["hand"] as Array).remove_at(idx)
	(_table["discard"] as Array).append(ref)
	events.append({"type": "card_discarded", "player_id": player_id, "card": ref, "reason": reason})
	return true


func _advance_from_local(events: Array) -> void:
	var cur := int(_table.get("active_player_id", player_id))
	events.append({"type": "turn_ended", "player_id": cur})
	var next_id := _next_player_id(cur)
	_table["active_player_id"] = next_id
	_table["turn_number"] = int(_table.get("turn_number", 1)) + 1
	_table["phase"] = "play"
	if _players.has(next_id):
		_players[next_id]["weapons_played"] = 0
	events.append({"type": "turn_started", "turn_number": int(_table["turn_number"]), "player_id": next_id})
	events.append({"type": "phase_changed", "phase": "play"})


func _publish(events: Array = []) -> void:
	if not replica.has_view():
		return
	_revision += 1
	var view := _build_view(player_id)
	replica.apply_update(view, events)
	call_deferred("_defer_game_updated", events)


func publish_initial_table_now() -> void:
	_revision += 1
	_uid = 700
	var view := _build_view(player_id)
	replica.start_view(view, _events.duplicate(true))


func _publish_initial_table() -> void:
	_revision += 1
	var view := _build_view(player_id)
	replica.start_view(view, _events.duplicate(true))


# =============================================================================
# Scenario data builders
# =============================================================================

func _make_player(pid: int, seat: int, role: String, team: String, stars: int, character: String, resilience: int, max_resilience: int, honor: int, hand: Array, in_play: Array, weapons_played: int, weapons_limit: int, connected: bool = true) -> Dictionary:
	return {
		"player_id": pid,
		"name": UiTexts.s(MOCK_NAMES.get(pid, "Игрок %d" % pid)),
		"seat": seat,
		"connected": connected,
		"role": role,
		"team": team,
		"ninja_stars": stars,
		"character": character,
		"character_name": UiTexts.character_name(character),
		"max_resilience": max_resilience,
		"resilience": resilience,
		"honor": honor,
		"hand": hand,
		"in_play": in_play,
		"weapons_played": weapons_played,
		"weapons_limit": weapons_limit,
	}


func _build_lobby_state(state_name: String) -> void:
	_lobby_ids = SEATS.duplicate()
	_lobby_ready = {1: false, 2: true, 3: true, 4: false}
	_lobby_connected = {1: true, 2: true, 3: true, 4: true}
	if state_name == "ready" or state_name == "all_ready" or state_name == "start":
		_lobby_ready = {1: true, 2: true, 3: true, 4: true}


func _is_owner() -> bool:
	return int(player_id) == LOCAL_ID


func _lobby_view(state_override: String = "") -> Dictionary:
	var state := state_override if state_override != "" else SESSION_LOBBY
	var players_out: Array = []
	var all_ready := true
	var ids: Array = _lobby_ids if not _lobby_ids.is_empty() else SEATS
	for i in ids.size():
		var pid := int(ids[i])
		var ready := bool(_lobby_ready.get(pid, false))
		if not ready:
			all_ready = false
		players_out.append({
			"player_id": pid,
			"name": UiTexts.s(MOCK_NAMES.get(pid, "Игрок %d" % pid)),
			"seat": i,
			"ready": ready,
			"is_owner": pid == LOCAL_ID,
			"connected": bool(_lobby_connected.get(pid, true)),
		})
	var you := {
		"player_id": LOCAL_ID,
		"seat": 0,
		"is_owner": _is_owner(),
		"is_admin": is_admin,
		"ready": bool(_lobby_ready.get(LOCAL_ID, false)),
	}
	var n := players_out.size()
	var can_start := false
	if state == SESSION_LOBBY and _is_owner():
		if is_admin:
			can_start = n >= 1 and n <= 7
		else:
			can_start = bool(you["ready"]) and all_ready and n >= 3 and n <= 7
	return {
		"state": state,
		"session_id": session_id,
		"lobby_revision": _revision,
		"owner_id": LOCAL_ID,
		"min_players": 3,
		"max_players": 7,
		"can_start": can_start,
		"players": players_out,
		"you": you,
	}


func _build_log_events() -> Array:
	return [
		{"type": "game_started", "player_count": 4},
		{"type": "turn_started", "turn_number": 1, "player_id": 1},
		{"type": "phase_changed", "phase": "draw"},
		{"type": "card_drawn", "player_id": 1, "count": 2},
		{"type": "phase_changed", "phase": "play"},
		{"type": "card_played", "player_id": 1, "card": {"uid": 801, "def": "kusarigama"}, "target_id": 4},
		{"type": "attack_resolved", "attacker_id": 1, "target_id": 4, "wounds": 2, "rp_lost": 2, "parried": false, "defeated": false},
		{"type": "parry_played", "player_id": 4, "card": {"uid": 802, "def": "parry"}, "weapon_parry": false},
		{"type": "card_played", "player_id": 1, "card": {"uid": 803, "def": "armor"}},
		{"type": "turn_ended", "player_id": 1},
		{"type": "turn_started", "turn_number": 2, "player_id": 2},
		{"type": "card_played", "player_id": 2, "card": {"uid": 804, "def": "armor"}},
		{"type": "turn_ended", "player_id": 2},
		{"type": "turn_started", "turn_number": 3, "player_id": 3},
		{"type": "card_drawn", "player_id": 3, "count": 2},
		{"type": "turn_ended", "player_id": 3},
		{"type": "turn_started", "turn_number": 4, "player_id": 4},
		{"type": "bushido_flipped", "player_id": 4, "card": {"uid": 805, "def": "focus"}},
		{"type": "card_played", "player_id": 4, "card": {"uid": 806, "def": "bushido"}},
		{"type": "card_played", "player_id": 4, "card": {"uid": 807, "def": "battle_cry"}},
		{"type": "wounds_dealt", "target_id": 1, "source_type": "battle_cry", "rp_left": 4},
		{"type": "player_defeated", "player_id": 4, "by_player_id": 1},
		{"type": "honor_transferred", "from_id": 4, "to_id": 1, "amount": 1},
		{"type": "turn_ended", "player_id": 4},
		{"type": "turn_started", "turn_number": 5, "player_id": 1},
		{"type": "phase_changed", "phase": "recover"},
		{"type": "recovered", "player_id": 1, "amount": 1},
		{"type": "phase_changed", "phase": "draw"},
		{"type": "card_drawn", "player_id": 1, "count": 2},
		{"type": "phase_changed", "phase": "play"},
		{"type": "turn_ended", "player_id": 1},
		{"type": "turn_started", "turn_number": 6, "player_id": 1},
		{"type": "phase_changed", "phase": "play"},
	]


func _build_table_state(pending_type: String, state_name: String) -> void:
	_uid = 700
	_seat_order = [1, 2, 3, 4]
	_players = {}
	_players[1] = _make_player(
		1, 0, "shogun", "shogun_samurai", 0, "musashi", 4, 5, 5,
		_mk_cards(["nodachi", "kusarigama", "parry", "battle_cry", "breathing", "tea_ceremony", "armor", "diversion", "geisha"], 101),
		[], 0, 1
	)
	_players[2] = _make_player(
		2, 1, "samurai", "shogun_samurai", 0, "benkei", 5, 5, 3,
		_mk_cards(["bo", "parry", "armor", "diversion"], 151),
		[{"uid": 201, "def": "armor"}, {"uid": 202, "def": "armor"}], 0, 1
	)
	_players[3] = _make_player(
		3, 2, "ninja", "ninja", 2, "hanzo", 3, 4, 2,
		_mk_cards(["shuriken", "shuriken", "parry", "battle_cry", "bo"], 161),
		[{"uid": 211, "def": "focus"}, {"uid": 212, "def": "fast_draw"}], 1, 2, false
	)
	_players[4] = _make_player(
		4, 3, "ronin", "ronin", 0, "ginchiyo", 0, 4, 1,
		[],
		[{"uid": 221, "def": "bushido"}], 0, 1
	)
	_table = {
		"status": "in_progress",
		"turn_number": 6,
		"active_player_id": 1,
		"phase": "play",
		"deck_count": 41,
		"discard": _mk_cards(["bo", "wakizashi", "shuriken", "parry", "battle_cry", "breathing", "diversion", "armor", "naginata"], 301),
		"pending": null,
	}
	_events = _build_log_events()

	match state_name:
		"waiting":
			_table["active_player_id"] = 2
		"discard":
			_table["phase"] = "discard"
		"nobunaga":
			_players[1]["character"] = "nobunaga"
			_players[1]["character_name"] = UiTexts.character_name("nobunaga")
			_players[1]["resilience"] = 4
			_players[1]["max_resilience"] = 5
		_:
			pass

	if pending_type != "" and pending_type != "none":
		_apply_pending(pending_type)


func _apply_pending(pending_type: String) -> void:
	match pending_type:
		"parry":
			_table["active_player_id"] = 2
			_table["pending"] = {
				"type": "parry",
				"actor_id": 1,
				"public": {
					"attacker_id": 2,
					"target_id": 1,
					"card": {"uid": 9001, "def": "nodachi"},
					"weapon_damage": 2,
				},
			}
		"battle_cry":
			_table["active_player_id"] = 2
			_table["pending"] = {
				"type": "battle_cry",
				"actor_id": 1,
				"public": {"source_id": 2, "card": {"uid": 9002, "def": "battle_cry"}},
			}
		"jujutsu":
			_table["active_player_id"] = 3
			_table["pending"] = {
				"type": "jujutsu",
				"actor_id": 1,
				"public": {"source_id": 3, "card": {"uid": 9003, "def": "jujutsu"}},
			}
		"bushido":
			# Bushido belongs to the local player in this scenario (start-of-turn flip).
			_players[1]["in_play"] = [{"uid": 221, "def": "bushido"}]
			_players[4]["in_play"] = []
			_table["active_player_id"] = 1
			_table["pending"] = {
				"type": "bushido",
				"actor_id": 1,
				"public": {
					"player_id": 1,
					"flipped": {"uid": 9004, "def": "parry"},
					"bushido_uid": 221,
				},
			}
		"ieyasu_draw":
			_players[1]["character"] = "ieyasu"
			_players[1]["character_name"] = UiTexts.character_name("ieyasu")
			_players[1]["resilience"] = 5
			_players[1]["max_resilience"] = 5
			_table["active_player_id"] = 1
			_table["pending"] = {
				"type": "ieyasu_draw",
				"actor_id": 1,
				"public": {
					"player_id": 1,
					"draws": 1,
					"discard_top": {"uid": 234, "def": "naginata"},
				},
			}
		_:
			pass


func _pending_options() -> Array:
	var raw_pending: Variant = _table.get("pending", null)
	if typeof(raw_pending) != TYPE_DICTIONARY or (raw_pending as Dictionary).is_empty():
		return []
	var pending: Dictionary = raw_pending
	if UiTexts.i(pending.get("actor_id", -1), -1) != player_id:
		return []
	if not _players.has(player_id):
		return []
	var me: Dictionary = _players[player_id]
	var opts: Array = []
	match UiTexts.s(pending.get("type", "")):
		"parry":
			if _has_def_in_hand(me, "parry"):
				opts.append("parry")
			if _has_weapon_in_hand(me) and (me["hand"] as Array).size() >= 2:
				opts.append("weapon_parry")
			opts.append("decline")
		"battle_cry":
			if _has_def_in_hand(me, "parry"):
				opts.append("parry")
			if _has_weapon_in_hand(me) and (me["hand"] as Array).size() >= 2:
				opts.append("weapon_parry")
			opts.append("take_wound")
		"jujutsu":
			if _has_weapon_in_hand(me):
				opts.append("discard_weapon")
			opts.append("take_wound")
		"bushido":
			if _has_weapon_in_hand(me):
				opts.append("discard_weapon")
			opts.append("lose_honor")
		"ieyasu_draw":
			opts.append("take_discard")
			opts.append("draw_deck")
		_:
			pass
	return opts


func _build_finished_table() -> void:
	_build_table_state("", "")
	_table["status"] = "finished"
	_table["active_player_id"] = 1
	_table["phase"] = "play"
	_table["pending"] = null
	_table["deck_count"] = 17
	# Final values tuned to produce: ninja wins with 10, shogun/samurai 12 - 3 = 9.
	_players[1]["role"] = "shogun"
	_players[1]["team"] = "shogun_samurai"
	_players[1]["honor"] = 5
	_players[1]["resilience"] = 4
	_players[1]["in_play"] = [{"uid": 107, "def": "armor"}, {"uid": 401, "def": "focus"}]
	_players[1]["hand"] = _mk_cards(["daimyo", "parry"], 111)
	_players[2]["role"] = "samurai"
	_players[2]["team"] = "shogun_samurai"
	_players[2]["honor"] = 3
	_players[2]["resilience"] = 0
	_players[2]["in_play"] = []
	_players[2]["hand"] = _mk_cards(["bo"], 152)
	_players[3]["role"] = "ninja"
	_players[3]["team"] = "ninja"
	_players[3]["ninja_stars"] = 2
	_players[3]["honor"] = 5
	_players[3]["resilience"] = 3
	_players[3]["connected"] = true
	_players[3]["hand"] = _mk_cards(["shuriken", "parry"], 171)
	_players[4]["role"] = "ronin"
	_players[4]["team"] = "ronin"
	_players[4]["honor"] = 4
	_players[4]["resilience"] = 0
	_players[4]["in_play"] = []
	_players[4]["hand"] = []
	_events.append({"type": "game_finished", "reason": "victory_of_honor", "winner_team": "ninja"})


func _build_result(reason: String) -> Dictionary:
	var c1 := UiTexts.s(MOCK_NAMES[1])
	var c2 := UiTexts.s(MOCK_NAMES[2])
	var c3 := UiTexts.s(MOCK_NAMES[3])
	var c4 := UiTexts.s(MOCK_NAMES[4])
	var p1 := {
		"player_id": 1, "name": c1, "role": "shogun", "team": "shogun_samurai", "ninja_stars": 0,
		"character": "musashi", "character_name": UiTexts.character_name("musashi"),
		"honor": 5, "multiplier": 1, "honor_score": 5, "daimyo_bonus": 1, "total": 6,
		"resilience": 4, "max_resilience": 5,
	}
	var p2 := {
		"player_id": 2, "name": c2, "role": "samurai", "team": "shogun_samurai", "ninja_stars": 0,
		"character": "benkei", "character_name": UiTexts.character_name("benkei"),
		"honor": 3, "multiplier": 2, "honor_score": 6, "daimyo_bonus": 0, "total": 6,
		"resilience": 0, "max_resilience": 5,
	}
	var p3 := {
		"player_id": 3, "name": c3, "role": "ninja", "team": "ninja", "ninja_stars": 2,
		"character": "hanzo", "character_name": UiTexts.character_name("hanzo"),
		"honor": 5, "multiplier": 2, "honor_score": 10, "daimyo_bonus": 0, "total": 10,
		"resilience": 3, "max_resilience": 4,
	}
	var p4 := {
		"player_id": 4, "name": c4, "role": "ronin", "team": "ronin", "ninja_stars": 0,
		"character": "ginchiyo", "character_name": UiTexts.character_name("ginchiyo"),
		"honor": 4, "multiplier": 0, "honor_score": 0, "daimyo_bonus": 0, "total": 0,
		"resilience": 0, "max_resilience": 4,
	}
	var winner_team := "ninja"
	if reason == "victory_of_swordmaster":
		# Alternate preview: the lone survivor (local ronin) wins as Swordmaster.
		p1["role"] = "ronin"
		p1["team"] = "ronin"
		p1["character"] = "musashi"
		p1["character_name"] = UiTexts.character_name("musashi")
		p1["honor"] = 5
		p1["multiplier"] = 0
		p1["honor_score"] = 0
		p1["daimyo_bonus"] = 0
		p1["total"] = 0
		p1["resilience"] = 3
		p3["resilience"] = 0
		p3["honor"] = 4
		p3["multiplier"] = 2
		p3["honor_score"] = 8
		p3["total"] = 8
		winner_team = "ronin"

	var teams_def := [
		{"team": "shogun_samurai", "members": [p1, p2] if winner_team == "ninja" else [p2]},
		{"team": "ninja", "members": [p3]},
		{"team": "ronin", "members": [p4] if winner_team == "ninja" else [p1]},
	]
	var teams_out: Array = []
	var players_out: Array = []
	var winner_ids: Array = []
	for raw_t in teams_def:
		var td: Dictionary = raw_t
		var members: Array = td["members"]
		var base := 0
		for raw_m in members:
			var m: Dictionary = raw_m
			base += UiTexts.i(m.get("total", 0))
		var penalty := 0
		if winner_team == "ninja" and str(td["team"]) == "shogun_samurai":
			penalty = 3
		var score := base - penalty
		var team_id := str(td["team"])
		teams_out.append({"team": team_id, "base_score": base, "penalty": penalty, "score": score, "members": members})
		for raw_m in members:
			var m2: Dictionary = (raw_m as Dictionary).duplicate(true)
			var is_winner := team_id == winner_team
			m2["is_winner"] = is_winner
			players_out.append(m2)
			if is_winner:
				winner_ids.append(UiTexts.i(m2.get("player_id", -1), -1))
	var deadly := {"applied": false, "team": "", "defeated_id": -1, "by_id": -1}
	if winner_team == "ninja":
		deadly = {"applied": true, "team": "shogun_samurai", "defeated_id": 2, "by_id": 1}
	return {
		"reason": reason,
		"winner_team": winner_team,
		"winner_player_ids": winner_ids,
		"swordmaster_player_id": 1 if reason == "victory_of_swordmaster" else null,
		"deadly_strike": deadly,
		"teams": teams_out,
		"players": players_out,
	}


# =============================================================================
# View builder (mirrors PlayerViewBuilder privacy rules)
# =============================================================================

func _build_view(viewer_id: int) -> Dictionary:
	var finished: bool = str(_table.get("status", "in_progress")) == "finished"
	var players_out: Array = []
	for raw_pid in _seat_order:
		var pid := int(raw_pid)
		if not _players.has(pid):
			continue
		var p: Dictionary = _players[pid]
		var did_reveal: bool = finished or str(p.get("role", "")) == "shogun"
		var is_self: bool = pid == viewer_id
		var hand_arr: Array = p.get("hand", [])
		players_out.append({
			"player_id": pid,
			"name": str(p.get("name", "Игрок %d" % pid)),
			"seat": int(p.get("seat", 0)),
			"connected": bool(p.get("connected", true)),
			"role": str(p.get("role", "hidden")) if did_reveal else "hidden",
			"role_revealed": did_reveal,
			"team": str(p.get("team", "hidden")) if (did_reveal or is_self) else "hidden",
			"ninja_stars": int(p.get("ninja_stars", 0)) if did_reveal else 0,
			"character": str(p.get("character", "")),
			"character_name": str(p.get("character_name", "")),
			"max_resilience": int(p.get("max_resilience", 0)),
			"resilience": int(p.get("resilience", 0)),
			"honor": int(p.get("honor", 0)),
			"hand_count": hand_arr.size(),
			"in_play": (p.get("in_play", []) as Array).duplicate(true),
			"is_harmless": int(p.get("resilience", 0)) <= 0 or hand_arr.size() == 0,
			"is_defeated": int(p.get("resilience", 0)) <= 0,
			"is_active": int(_table.get("active_player_id", 0)) == pid,
			"weapons_played": int(p.get("weapons_played", 0)),
			"weapons_limit": int(p.get("weapons_limit", 1)),
		})
	var viewer: Dictionary = _players.get(viewer_id, {})
	var raw_pending: Variant = _table.get("pending", null)
	var has_pending: bool = typeof(raw_pending) == TYPE_DICTIONARY and not (raw_pending as Dictionary).is_empty()
	var pending_dict: Dictionary = raw_pending if has_pending else {}
	var pending_actor := UiTexts.i(pending_dict.get("actor_id", 0), 0) if has_pending else 0
	var active := int(_table.get("active_player_id", 0))
	var phase := str(_table.get("phase", "play"))
	var can_act := false
	if has_pending:
		can_act = pending_actor == viewer_id
	elif not finished and active == viewer_id and (phase == "play" or phase == "discard"):
		can_act = true
	var opts: Array = []
	if has_pending and pending_actor == viewer_id:
		opts = _pending_options()
	return {
		"state_revision": _revision,
		"status": str(_table.get("status", "in_progress")),
		"player_count": _seat_order.size(),
		"turn_number": int(_table.get("turn_number", 1)),
		"active_player_id": active,
		"phase": phase,
		"deck_count": int(_table.get("deck_count", 0)),
		"discard": (_table.get("discard", []) as Array).duplicate(true),
		"players": players_out,
		"pending": pending_dict.duplicate(true) if has_pending else null,
		"you": {
			"player_id": viewer_id,
			"seat": int(viewer.get("seat", 0)),
			"role": str(viewer.get("role", "")),
			"ninja_stars": int(viewer.get("ninja_stars", 0)),
			"team": str(viewer.get("team", "")),
			"hand": (viewer.get("hand", []) as Array).duplicate(true),
			"can_act": can_act,
			"weapons_played": int(viewer.get("weapons_played", 0)),
			"weapons_limit": int(viewer.get("weapons_limit", 1)),
			"pending_options": opts,
		},
	}
