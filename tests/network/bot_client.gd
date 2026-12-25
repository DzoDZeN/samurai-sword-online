extends Node
## Headless test bot driven by a JSON plan file (see tests/network/run_network_tests.py).
## Normal flow goes through the real ClientController; adversarial protocol tests use
## raw RPC calls on the Net autoload. Prints "BOT_SUMMARY {json}" on stdout at the end.

const ClientController = preload("res://scripts/client/client_controller.gd")
const NetworkProtocol = preload("res://scripts/network/network_protocol.gd")
const CardCatalog = preload("res://scripts/game/core/card_catalog.gd")

const SUMMARY_PREFIX := "BOT_SUMMARY "
const SMALL_PAYLOAD_TYPES := [
	"PLAYER_JOINED", "PLAYER_LEFT", "PLAYER_DISCONNECTED", "PLAYER_CONNECTED",
	"GAME_ABORTED", "SESSION_RESET", "ERROR", "ACTION_REJECTED", "JOIN_REJECTED",
]

var _host: String = "127.0.0.1"
var _port: int = 24500
var _bot_name: String = "bot"
var _marker_dir: String = ""
var _plan: Dictionary = {}
var _client = null

var _events: Array = []
var _envelopes: Array = []
var _rejects: Array = []
var _errors: Array = []
var _notices: Array = []
var _join_rejected: Dictionary = {}
var _join_accepted_history: Array = []
var _marks: Dictionary = {}
var _failed_steps: Array = []
var _privacy_violations: Array = []
var _protocol_issues: Array = []
var _last_seq: int = 0

var _auto_enabled: bool = false
var _auto_mode: String = "end_turn"
var _auto_bad_uids: Dictionary = {}
var _auto_last_acted_rev: int = -1
var _auto_last_kind: String = ""
var _auto_last_uid: int = -1
var _auto_in_call: bool = false

var _abort_plan: bool = false
var _exit_code: int = 0
var _done: bool = false


func _ready() -> void:
	var plan_path := ""
	for raw_arg in OS.get_cmdline_user_args():
		var a := str(raw_arg)
		if a.begins_with("--plan="):
			plan_path = a.substr(7)
	if plan_path == "":
		push_error("bot_client: --plan=<path> is required")
		get_tree().quit(2)
		return
	var raw_text := FileAccess.get_file_as_string(plan_path)
	var parsed: Variant = JSON.parse_string(raw_text)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("bot_client: invalid plan file: " + plan_path)
		get_tree().quit(2)
		return
	_plan = parsed
	_host = str(_plan.get("host", "127.0.0.1"))
	_port = int(_plan.get("port", 24500))
	_bot_name = str(_plan.get("name", "bot"))
	_marker_dir = str(_plan.get("marker_dir", ""))
	if _marker_dir != "":
		DirAccess.make_dir_recursive_absolute(_marker_dir)

	_client = ClientController.new()
	_client.name = "Client"
	add_child(_client)
	_client.connection_state_changed.connect(_on_cc_state)
	_client.join_failed.connect(_on_cc_join_failed)
	_client.lobby_changed.connect(_on_cc_lobby_changed)
	_client.game_started.connect(_on_cc_game_started)
	_client.game_updated.connect(_on_cc_game_updated)
	_client.game_aborted.connect(_on_cc_game_aborted)
	_client.game_finished.connect(_on_cc_game_finished)
	_client.session_reset.connect(_on_cc_session_reset)
	_client.disconnected.connect(_on_cc_disconnected)
	_client.action_rejected.connect(_on_cc_action_rejected)
	_client.notice.connect(_on_cc_notice)

	Net.envelope_received.connect(_on_raw_envelope)
	Net.connected_to_server.connect(_on_net_connected)
	Net.connection_failed.connect(_on_net_connection_failed)
	Net.server_disconnected.connect(_on_net_server_disconnected)
	Net.envelope_rejected.connect(_on_net_envelope_rejected)

	_run_plan()


# ---------------------------------------------------------------------------
# ClientController signal handlers
# ---------------------------------------------------------------------------

func _on_cc_state(state: String, message: String) -> void:
	_add_event({"ev": "cc_state", "state": state, "message": message})


func _on_cc_join_failed(code: String, message: String) -> void:
	_add_event({"ev": "join_failed", "code": code, "message": message})


func _on_cc_lobby_changed(lobby: Dictionary) -> void:
	var players: Array = lobby.get("players", [])
	_add_event({
		"ev": "lobby",
		"state": str(lobby.get("state", "")),
		"lobby_revision": int(lobby.get("lobby_revision", 0)),
		"owner_id": lobby.get("owner_id", null),
		"count": players.size(),
		"can_start": bool(lobby.get("can_start", false)),
		"lobby": lobby.duplicate(true),
	})


func _on_cc_game_started() -> void:
	_add_event({"ev": "game_started", "revision": _client.replica.state_revision})
	_auto_step()


func _on_cc_game_updated(events: Array) -> void:
	var types: Array = []
	for ev in events:
		if typeof(ev) == TYPE_DICTIONARY:
			types.append(str(ev.get("type", "")))
	var rev: int = _client.replica.state_revision
	if rev != _auto_last_acted_rev:
		_auto_bad_uids.clear()
		_auto_last_acted_rev = rev
	var offline: Array = []
	if _client.replica.has_view():
		for p in (_client.replica.get_view().get("players", []) as Array):
			if typeof(p) == TYPE_DICTIONARY and not bool((p as Dictionary).get("connected", true)):
				offline.append(int((p as Dictionary).get("player_id", 0)))
	_add_event({"ev": "game_updated", "revision": rev, "events_count": events.size(), "event_types": types, "offline": offline})
	_auto_step()


func _on_cc_game_aborted(reason: String, message: String) -> void:
	_auto_enabled = false
	_add_event({"ev": "game_aborted", "reason": reason, "message": message})


func _on_cc_game_finished(result: Dictionary) -> void:
	_auto_enabled = false
	_add_event({"ev": "game_finished", "reason": str(result.get("reason", "")), "winner_team": str(result.get("winner_team", ""))})


func _on_cc_session_reset() -> void:
	_auto_enabled = false
	_add_event({"ev": "session_reset"})


func _on_cc_disconnected(reason: String, message: String) -> void:
	_add_event({"ev": "disconnected", "reason": reason, "message": message})


func _on_cc_action_rejected(request_id: int, code: String, message: String) -> void:
	_add_event({"ev": "action_rejected", "request_id": request_id, "code": code, "message": message})
	_rejects.append({"request_id": request_id, "code": code, "message": message})
	if not _auto_enabled:
		return
	if code == NetworkProtocol.ERR_STALE_REVISION:
		return  # controller requests fresh state -> game_updated triggers the next step
	if _auto_last_kind == "play" and _auto_last_uid > 0:
		_auto_bad_uids[_auto_last_uid] = true
		_auto_step.call_deferred()
	elif _auto_last_kind == "end_turn":
		_auto_enabled = false
		_protocol_issues.append("auto_play disabled: end_turn rejected with " + code)


func _on_cc_notice(text: String, kind: String) -> void:
	_notices.append({"text": text, "kind": kind})
	_add_event({"ev": "notice", "text": text, "kind": kind})


# ---------------------------------------------------------------------------
# Raw Net signal handlers (privacy scan + raw helpers)
# ---------------------------------------------------------------------------

func _on_net_connected() -> void:
	_last_seq = 0
	_add_event({"ev": "net_connected"})


func _on_net_connection_failed() -> void:
	_add_event({"ev": "net_connection_failed"})


func _on_net_server_disconnected() -> void:
	_add_event({"ev": "net_server_disconnected"})


func _on_net_envelope_rejected(_peer_id: int, code: String, message: String, _request_id: int) -> void:
	_add_event({"ev": "net_envelope_rejected", "code": code, "message": message})
	_protocol_issues.append("server rejected event envelope: %s (%s)" % [code, message])


func _on_raw_envelope(envelope: Dictionary) -> void:
	var mtype := str(envelope.get("type", ""))
	var payload: Dictionary = envelope.get("payload", {})
	var seq := int(envelope.get("sequence_id", 0))
	var rev := int(envelope.get("state_revision", 0))
	if seq != _last_seq + 1:
		_protocol_issues.append("sequence gap: expected %d, got %d (%s)" % [_last_seq + 1, seq, mtype])
	_last_seq = seq
	var env_entry := {"type": mtype, "seq": seq, "rev": rev}
	var ev_entry := {"ev": "envelope", "type": mtype, "seq": seq, "rev": rev}
	if SMALL_PAYLOAD_TYPES.has(mtype):
		env_entry["payload"] = payload.duplicate(true)
		ev_entry["payload"] = payload.duplicate(true)
	_envelopes.append(env_entry)
	_add_event(ev_entry)
	_privacy_scan(mtype, payload)
	match mtype:
		NetworkProtocol.S2C_JOIN_ACCEPTED:
			var view: Variant = payload.get("view", null)
			var lobby: Variant = payload.get("lobby", null)
			_join_accepted_history.append({
				"has_view": typeof(view) == TYPE_DICTIONARY and not (view as Dictionary).is_empty(),
				"has_result": payload.has("result") and typeof(payload.get("result", null)) == TYPE_DICTIONARY and not (payload.get("result", {}) as Dictionary).is_empty(),
				"lobby_state": str((lobby as Dictionary).get("state", "")) if typeof(lobby) == TYPE_DICTIONARY else "",
				"player_id": int(payload.get("player_id", 0)),
				"view_revision": int((view as Dictionary).get("state_revision", 0)) if typeof(view) == TYPE_DICTIONARY and not (view as Dictionary).is_empty() else 0,
			})
		NetworkProtocol.S2C_JOIN_REJECTED:
			_join_rejected = {"code": str(payload.get("code", "")), "message": str(payload.get("message", ""))}
			_add_event({"ev": "join_rejected", "code": str(payload.get("code", "")), "message": str(payload.get("message", ""))})
		NetworkProtocol.S2C_ACTION_REJECTED:
			var rej := {"request_id": int(payload.get("request_id", 0)), "code": str(payload.get("code", ""))}
			if not _rejects_has(rej):
				_rejects.append(rej)
		NetworkProtocol.S2C_ERROR:
			_errors.append({"code": str(payload.get("code", "")), "message": str(payload.get("message", "")), "request_id": int(payload.get("request_id", 0))})


func _rejects_has(rej: Dictionary) -> bool:
	for r in _rejects:
		if typeof(r) == TYPE_DICTIONARY and int((r as Dictionary).get("request_id", 0)) == int(rej.get("request_id", 0)) \
				and str((r as Dictionary).get("code", "")) == str(rej.get("code", "")):
			return true
	return false


# ---------------------------------------------------------------------------
# Privacy scanner (runs on every S2C envelope payload)
# ---------------------------------------------------------------------------

func _privacy_scan(msg_type: String, payload: Dictionary) -> void:
	var own_token := str(_client.resume_token) if _client != null else ""
	_scan_generic(payload, "$", msg_type, own_token)
	var view: Variant = payload.get("view", null)
	if typeof(view) == TYPE_DICTIONARY and not (view as Dictionary).is_empty():
		_scan_view(view as Dictionary, msg_type)


func _scan_generic(value: Variant, path: String, msg_type: String, own_token: String) -> void:
	match typeof(value):
		TYPE_DICTIONARY:
			var d: Dictionary = value
			for key in d.keys():
				var k := str(key)
				var child_path := path + "." + k
				if k in ["deck", "deck_cards", "resume_token", "event_log", "event_logs", "hands", "deck_order"]:
					_privacy_violation("forbidden key '%s' at %s in %s" % [k, child_path, msg_type])
				if k == "token":
					var allowed := msg_type == NetworkProtocol.S2C_JOIN_ACCEPTED and path == "$"
					if not allowed:
						_privacy_violation("token key at %s in %s" % [child_path, msg_type])
				if k == "hand":
					if path != "$.view.you":
						_privacy_violation("hand key outside view.you at %s in %s" % [child_path, msg_type])
				_scan_generic(d[key], child_path, msg_type, own_token)
		TYPE_ARRAY:
			var arr: Array = value
			for i in arr.size():
				_scan_generic(arr[i], "%s[%d]" % [path, i], msg_type, own_token)
		TYPE_STRING:
			if own_token != "" and str(value) == own_token and path != "$.token":
				_privacy_violation("own resume token leaked at %s in %s" % [path, msg_type])


func _scan_view(view: Dictionary, msg_type: String) -> void:
	var status := str(view.get("status", ""))
	var finished := status == "finished"
	if not view.has("deck_count"):
		_privacy_violation("view has no deck_count in %s" % msg_type)
	var you: Variant = view.get("you", null)
	if typeof(you) != TYPE_DICTIONARY:
		_privacy_violation("view has no 'you' in %s" % msg_type)
		return
	var me := int((you as Dictionary).get("player_id", 0))
	var players: Variant = view.get("players", null)
	if typeof(players) != TYPE_ARRAY:
		_privacy_violation("view has no players array in %s" % msg_type)
		return
	for p in players:
		if typeof(p) != TYPE_DICTIONARY:
			continue
		var pd: Dictionary = p
		var pid := int(pd.get("player_id", 0))
		var role := str(pd.get("role", ""))
		var team := str(pd.get("team", ""))
		var revealed := bool(pd.get("role_revealed", false))
		var stars := int(pd.get("ninja_stars", 0))
		if pd.has("hand"):
			_privacy_violation("player %d entry has 'hand' in %s" % [pid, msg_type])
		if not finished:
			if role != "hidden" and role != "shogun":
				_privacy_violation("role '%s' leaked for player %d in %s" % [role, pid, msg_type])
			if role == "shogun" and not revealed:
				_privacy_violation("shogun role_revealed=false for player %d in %s" % [pid, msg_type])
			if role == "hidden" and revealed:
				_privacy_violation("hidden role_revealed=true for player %d in %s" % [pid, msg_type])
			if pid != me:
				if role == "hidden":
					if team != "hidden":
						_privacy_violation("team '%s' leaked for hidden player %d in %s" % [team, pid, msg_type])
					if stars != 0:
						_privacy_violation("ninja_stars %d leaked for hidden player %d in %s" % [stars, pid, msg_type])
			else:
				if team == "hidden" or team == "":
					_privacy_violation("own team hidden in players entry in %s" % msg_type)
				if role == "hidden" and stars != 0:
					_privacy_violation("own ninja_stars %d with hidden role in players entry in %s" % [stars, msg_type])
		else:
			if role == "hidden" or role == "":
				_privacy_violation("role hidden after finish for player %d in %s" % [pid, msg_type])
			if team == "hidden" or team == "":
				_privacy_violation("team hidden after finish for player %d in %s" % [pid, msg_type])
			if not revealed:
				_privacy_violation("role_revealed=false after finish for player %d in %s" % [pid, msg_type])
	# 'you' section checks
	var you_role := str((you as Dictionary).get("role", ""))
	var you_team := str((you as Dictionary).get("team", ""))
	if you_role == "" or you_team == "":
		_privacy_violation("view.you lacks role/team in %s" % msg_type)
	if not (you as Dictionary).has("hand"):
		_privacy_violation("view.you lacks hand in %s" % msg_type)


func _privacy_violation(msg: String) -> void:
	if _privacy_violations.size() < 50:
		_privacy_violations.append(msg)


# ---------------------------------------------------------------------------
# Plan execution
# ---------------------------------------------------------------------------

func _run_plan() -> void:
	var steps: Array = _plan.get("steps", [])
	for step_raw in steps:
		if _abort_plan:
			break
		if typeof(step_raw) != TYPE_DICTIONARY:
			continue
		var step: Dictionary = step_raw
		var cmd := str(step.get("cmd", ""))
		match cmd:
			"connect":
				_client.connect_to_server(
					_host,
					_port,
					str(step.get("name", _bot_name)),
					str(step.get("password", "")),
					bool(step.get("resume", true)),
					str(step.get("admin_password", ""))
				)
			"raw_connect":
				_last_seq = 0
				Net.connect_to_server(_host, _port)
			"wait":
				var ok: bool = await _wait_event(step)
				if not ok and not bool(step.get("optional", false)):
					_failed_steps.append("wait timed out: " + JSON.stringify(step))
					_abort_plan = true
			"wait_my_turn":
				var ok2: bool = await _wait_my_turn(float(step.get("timeout", 15.0)))
				if not ok2 and not bool(step.get("optional", false)):
					_failed_steps.append("wait_my_turn timed out")
					_abort_plan = true
			"raw_dup_end_turn":
				_send_raw_dup_end_turn()
			"set_ready":
				_client.set_ready(bool(step.get("ready", true)))
			"start_game":
				_client.request_start_game()
			"rematch":
				_client.request_rematch()
			"kick_all":
				_client.request_kick_all()
			"kick_player":
				_client.request_kick_player(int(step.get("player_id", 0)))
			"request_state":
				_client.request_state()
			"wait_state":
				var ok3: bool = await _wait_state(step)
				if not ok3 and not bool(step.get("optional", false)):
					_failed_steps.append("wait_state timed out: " + JSON.stringify(step) + " snapshot=" + JSON.stringify(_state_snapshot()))
					_abort_plan = true
			"wait_file":
				var ok4: bool = await _wait_file(step)
				if not ok4:
					_failed_steps.append("wait_file timed out: " + str(step.get("path", "")))
					_abort_plan = true
			"leave":
				_client.leave_session()
			"clear_resume":
				_client.clear_resume()
			"disconnect_local":
				_client.disconnect_from_server()
			"net_drop":
				_net_drop()
			"net_close":
				Net.close()
			"auto_play":
				_auto_mode = str(step.get("mode", "end_turn"))
				_auto_enabled = true
				_auto_step()
			"auto_off":
				_auto_enabled = false
			"end_turn":
				_client.end_turn()
			"play_card":
				_client.play_card(int(step.get("card_uid", 0)), step.get("params", {}))
			"discard_card":
				_client.discard_card(int(step.get("card_uid", 0)))
			"respond":
				_client.respond(str(step.get("decision", "")), int(step.get("card_uid", -1)))
			"use_ability":
				_client.use_ability(str(step.get("ability", "")))
			"raw_send":
				_send_raw(step)
			"mark":
				_mark(str(step.get("label", "mark")))
			"sleep":
				await _sleep(float(step.get("seconds", 0.1)))
			_:
				_failed_steps.append("unknown plan command: " + cmd)
				_abort_plan = true
	if _privacy_violations.size() > 0:
		_protocol_issues.append("privacy violations detected")
	_exit_code = 0 if (_failed_steps.is_empty() and _privacy_violations.is_empty() and _protocol_issues.is_empty()) else 1
	_finish()


func _finish() -> void:
	if _done:
		return
	_done = true
	var summary := {
		"bot": _bot_name,
		"exit_code": _exit_code,
		"failed_steps": _failed_steps,
		"protocol_issues": _protocol_issues,
		"privacy_violations": _privacy_violations,
		"envelopes": _envelopes,
		"rejects": _rejects,
		"errors": _errors,
		"notices": _notices,
		"join_rejected": _join_rejected,
		"join_accepted": _join_accepted_history,
		"marks": _marks,
		"event_names": _compact_events(),
	}
	print(SUMMARY_PREFIX + _escape_json_controls(JSON.stringify(summary)))
	await get_tree().process_frame
	await get_tree().process_frame
	get_tree().quit(_exit_code)


## Godot's JSON.stringify leaves raw control characters (< 0x20) in strings;
## replace them with \uXXXX so the summary line is always valid JSON.
static func _escape_json_controls(text: String) -> String:
	var out := ""
	for i in text.length():
		var code := text.unicode_at(i)
		if code < 0x20 or code == 0x7f:
			out += "\\u%04x" % code
		else:
			out += text[i]
	return out


func _compact_events() -> Array:
	var out: Array = []
	for e in _events:
		var d: Dictionary = e
		var short := {"ev": str(d.get("ev", ""))}
		for k in ["state", "code", "reason", "type", "revision", "count", "owner_id", "can_start", "events_count", "event_types", "offline", "payload", "message", "winner_player_ids"]:
			if d.has(k):
				short[k] = d[k]
		out.append(short)
	return out


func _add_event(ev: Dictionary) -> void:
	_events.append(ev)
	if _events.size() > 20000:
		_events = _events.slice(_events.size() - 10000)


func _match_where(event: Dictionary, where: Dictionary) -> bool:
	for key in where.keys():
		var actual: Variant = _get_path(event, str(key))
		if not _values_equal(actual, where[key]):
			return false
	return true


func _get_path(obj: Variant, path: String) -> Variant:
	var cur: Variant = obj
	for part in path.split("."):
		if typeof(cur) == TYPE_DICTIONARY and (cur as Dictionary).has(str(part)):
			cur = (cur as Dictionary)[str(part)]
		elif typeof(cur) == TYPE_ARRAY and str(part).is_valid_int():
			var idx := int(str(part))
			var arr: Array = cur
			if idx >= 0 and idx < arr.size():
				cur = arr[idx]
			else:
				return null
		else:
			return null
	return cur


func _values_equal(a: Variant, b: Variant) -> bool:
	var ta := typeof(a)
	var tb := typeof(b)
	if (ta == TYPE_INT or ta == TYPE_FLOAT) and (tb == TYPE_INT or tb == TYPE_FLOAT):
		return float(a) == float(b)
	if ta == TYPE_ARRAY and tb == TYPE_ARRAY:
		var aa: Array = a
		var ab: Array = b
		if aa.size() != ab.size():
			return false
		for i in aa.size():
			if not _values_equal(aa[i], ab[i]):
				return false
		return true
	if ta == TYPE_DICTIONARY and tb == TYPE_DICTIONARY:
		var da: Dictionary = a
		var db: Dictionary = b
		if da.size() != db.size():
			return false
		for k in da.keys():
			if not db.has(k):
				return false
			if not _values_equal(da[k], db[k]):
				return false
		return true
	return a == b


func _wait_event(step: Dictionary) -> bool:
	var ev_name := str(step.get("event", ""))
	var where: Dictionary = step.get("where", {})
	var where_in: Dictionary = step.get("where_in", {})
	var need := int(step.get("occurrence", 1))
	var timeout := float(step.get("timeout", 10.0))
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while true:
		var seen := 0
		for e in _events:
			if typeof(e) != TYPE_DICTIONARY:
				continue
			var ed: Dictionary = e
			if str(ed.get("ev", "")) != ev_name:
				continue
			if not _match_where(ed, where):
				continue
			if not _match_where_in(ed, where_in):
				continue
			seen += 1
			if seen == need:
				return true
		if Time.get_ticks_msec() >= deadline:
			return false
		await get_tree().process_frame
	return false


func _match_where_in(event: Dictionary, where_in: Dictionary) -> bool:
	for key in where_in.keys():
		var actual: Variant = _get_path(event, str(key))
		var allowed := false
		var cands: Variant = where_in[key]
		if typeof(cands) == TYPE_ARRAY:
			for cand in (cands as Array):
				if _values_equal(actual, cand):
					allowed = true
					break
		if not allowed:
			return false
	return true


func _wait_my_turn(timeout: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while true:
		if _client.session_state == "in_game" and _client.replica.has_view():
			var view: Dictionary = _client.replica.get_view()
			if str(view.get("status", "")) != "finished" \
					and int(view.get("active_player_id", 0)) == int(_client.player_id) \
					and str(view.get("phase", "")) == "play" \
					and (view.get("pending", null) == null or typeof(view.get("pending", null)) != TYPE_DICTIONARY):
				return true
		if Time.get_ticks_msec() >= deadline:
			return false
		await get_tree().process_frame
	return false


func _sleep(seconds: float) -> void:
	if get_tree() == null:
		return
	var t := get_tree().create_timer(maxf(seconds, 0.001), true, false, true)
	if t != null:
		await t.timeout


func _wait_state(step: Dictionary) -> bool:
	var where: Dictionary = step.get("where", {})
	var timeout := float(step.get("timeout", 10.0))
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while true:
		if _match_where(_state_snapshot(), where):
			return true
		if Time.get_ticks_msec() >= deadline:
			return false
		await get_tree().process_frame
	return false


func _state_snapshot() -> Dictionary:
	var lobby: Dictionary = _client.lobby if _client != null else {}
	var players: Array = lobby.get("players", [])
	var you: Dictionary = lobby.get("you", {})
	var ready_count := 0
	var player_ids: Array = []
	for p in players:
		if typeof(p) == TYPE_DICTIONARY:
			player_ids.append(int((p as Dictionary).get("player_id", 0)))
			if bool((p as Dictionary).get("ready", false)):
				ready_count += 1
	var snap := {
		"session_state": _client.session_state,
		"in_game": _client.in_game,
		"player_id": _client.player_id,
		"has_resume_token": _client.resume_token != "",
		"has_view": _client.replica.has_view(),
		"revision": _client.replica.state_revision,
		"result_reason": str(_client.result.get("reason", "")),
		"lobby_state": str(lobby.get("state", "")),
		"lobby_revision": int(lobby.get("lobby_revision", 0)),
		"lobby_count": players.size(),
		"lobby_player_ids": player_ids,
		"lobby_owner_id": lobby.get("owner_id", null),
		"lobby_can_start": bool(lobby.get("can_start", false)),
		"lobby_is_owner": bool(you.get("is_owner", false)),
		"lobby_is_admin": bool(you.get("is_admin", false)),
		"is_admin": bool(_client.is_admin),
		"lobby_self_ready": bool(you.get("ready", false)),
		"lobby_ready_count": ready_count,
		"connected": {},
		"hand_counts": {},
		"is_owner": bool(you.get("is_owner", false)),
	}
	if _client.replica != null and _client.replica.has_view():
		var view: Dictionary = _client.replica.get_view()
		var vy: Dictionary = view.get("you", {})
		var pending: Variant = view.get("pending", null)
		var hand: Array = vy.get("hand", [])
		snap["view_status"] = str(view.get("status", ""))
		snap["player_count"] = int(view.get("player_count", 0))
		snap["turn_number"] = int(view.get("turn_number", 0))
		snap["active_player_id"] = int(view.get("active_player_id", 0))
		snap["phase"] = str(view.get("phase", ""))
		snap["deck_count"] = int(view.get("deck_count", 0))
		snap["hand_size"] = hand.size()
		snap["can_act"] = bool(vy.get("can_act", false))
		snap["pending_type"] = str((pending as Dictionary).get("type", "")) if typeof(pending) == TYPE_DICTIONARY else ""
		snap["pending_actor"] = int((pending as Dictionary).get("actor_id", 0)) if typeof(pending) == TYPE_DICTIONARY else 0
		for p in (view.get("players", []) as Array):
			if typeof(p) == TYPE_DICTIONARY:
				var pd: Dictionary = p
				var pid_s := str(int(pd.get("player_id", 0)))
				snap["connected"][pid_s] = bool(pd.get("connected", true))
				snap["hand_counts"][pid_s] = int(pd.get("hand_count", 0))
	return snap


func _wait_file(step: Dictionary) -> bool:
	var path := str(step.get("path", ""))
	var timeout := float(step.get("timeout", 10.0))
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	if path == "":
		return false
	while true:
		if FileAccess.file_exists(path):
			return true
		if Time.get_ticks_msec() >= deadline:
			return false
		await get_tree().process_frame
	return false


func _mark(label: String) -> void:
	var view: Dictionary = {}
	if _client.replica != null and _client.replica.has_view():
		view = _client.replica.get_view().duplicate(true)
	var disc_count := 0
	for e in _events:
		if typeof(e) == TYPE_DICTIONARY and str((e as Dictionary).get("ev", "")) == "disconnected":
			disc_count += 1
	_marks[label] = {
		"t_ms": Time.get_ticks_msec(),
		"session_state": _client.session_state,
		"in_game": _client.in_game,
		"player_id": _client.player_id,
		"session_id": _client.session_id,
		"has_resume_token": _client.resume_token != "",
		"is_admin": bool(_client.is_admin),
		"revision": _client.replica.state_revision,
		"lobby": _client.lobby.duplicate(true),
		"view": view,
		"result": _client.result.duplicate(true),
		"result_reason": str(_client.result.get("reason", "")),
		"notices_count": _notices.size(),
		"envelopes_count": _envelopes.size(),
		"last_envelope": _envelopes[_envelopes.size() - 1].duplicate(true) if _envelopes.size() > 0 else {},
		"disconnected_count": disc_count,
	}
	var mark_data: Dictionary = _marks[label]
	if _marker_dir != "":
		var safe_name := _bot_name.replace(" ", "_").replace("/", "_")
		var path := _marker_dir.path_join("%s__%s.marker" % [safe_name, label])
		var tmp_path := path + ".tmp"
		var f := FileAccess.open(tmp_path, FileAccess.WRITE)
		if f != null:
			f.store_string(_escape_json_controls(JSON.stringify(mark_data)))
			f.close()
			if FileAccess.file_exists(path):
				DirAccess.remove_absolute(path)
			DirAccess.rename_absolute(tmp_path, path)


func _send_raw(step: Dictionary) -> void:
	var a: Dictionary = step
	var msg_type := str(a.get("type", ""))
	var payload: Variant = a.get("payload", {})
	if typeof(payload) != TYPE_DICTIONARY:
		payload = {}
	var count := int(a.get("count", 1))
	var rid_step := int(a.get("request_id_step", 0))
	var rid := int(a.get("request_id", 0))
	if rid <= 0:
		rid = Net.get_next_request_id() + 1
		# Reserve ids in Net so later normal requests never collide with raw ones.
		var last_id := rid + maxi(count - 1, 0) * maxi(rid_step, 0)
		Net.set("_next_request_id", maxi(Net.get_next_request_id(), last_id))
	var sid := str(a.get("session_id", _client.session_id))
	var rev := int(a.get("expected_revision", _client.replica.state_revision))
	var proto := int(a.get("protocol_version", NetworkProtocol.PROTOCOL_VERSION))
	var omit: Array = a.get("omit", [])
	for i in count:
		var env := {
			"protocol_version": proto,
			"type": msg_type,
			"request_id": rid + i * rid_step,
			"session_id": sid,
			"expected_state_revision": rev,
			"payload": payload,
		}
		for key in omit:
			env.erase(str(key))
		Net.rpc_id(NetworkProtocol.SERVER_PEER_ID, "_c2s", env)


func _send_raw_dup_end_turn() -> void:
	if not _client.replica.has_view():
		return
	var view: Dictionary = _client.replica.get_view()
	var rev := int(view.get("state_revision", 0))
	var rid := 77700 + int(_client.player_id)
	var env := {
		"protocol_version": NetworkProtocol.PROTOCOL_VERSION,
		"type": NetworkProtocol.C2S_END_TURN,
		"request_id": rid,
		"session_id": _client.session_id,
		"expected_state_revision": rev,
		"payload": {"action": {"type": "end_turn"}},
	}
	_auto_last_kind = ""
	Net.rpc_id(NetworkProtocol.SERVER_PEER_ID, "_c2s", env)
	Net.rpc_id(NetworkProtocol.SERVER_PEER_ID, "_c2s", env)


func _net_drop() -> void:
	var mp: MultiplayerAPI = Net.multiplayer
	if mp == null:
		return
	var peer: MultiplayerPeer = mp.multiplayer_peer
	if peer is ENetMultiplayerPeer:
		var packet_peer: ENetPacketPeer = (peer as ENetMultiplayerPeer).get_peer(NetworkProtocol.SERVER_PEER_ID)
		if packet_peer != null:
			packet_peer.peer_disconnect(false)
			return
	Net.close()


# ---------------------------------------------------------------------------
# Auto play (test bot behaviour; not part of the client)
# ---------------------------------------------------------------------------

func _auto_step() -> void:
	if not _auto_enabled or _auto_in_call:
		return
	if _client.session_state != "in_game" or not _client.replica.has_view():
		return
	_auto_in_call = true
	var view: Dictionary = _client.replica.get_view()
	if str(view.get("status", "")) == "finished":
		_auto_in_call = false
		return
	var me := int(_client.player_id)
	var you: Dictionary = view.get("you", {})
	var pending: Variant = view.get("pending", null)
	if typeof(pending) == TYPE_DICTIONARY and not (pending as Dictionary).is_empty():
		if int((pending as Dictionary).get("actor_id", 0)) == me:
			var choice := _choose_response(you)
			if not choice.is_empty():
				_auto_last_kind = "respond"
				_client.respond(str(choice["decision"]), int(choice.get("card_uid", -1)))
		_auto_in_call = false
		return
	if int(view.get("active_player_id", 0)) != me:
		_auto_in_call = false
		return
	var phase := str(view.get("phase", ""))
	if phase == "play":
		if _auto_mode == "aggressive":
			var pick := _choose_play(view, you)
			if not pick.is_empty():
				_auto_last_kind = "play"
				_auto_last_uid = int(pick["card_uid"])
				_client.play_card(_auto_last_uid, pick.get("params", {}))
				_auto_in_call = false
				return
		_auto_last_kind = "end_turn"
		_client.end_turn()
	elif phase == "discard":
		var hand: Array = you.get("hand", [])
		if not hand.is_empty():
			var uid := int((hand[hand.size() - 1] as Dictionary).get("uid", -1))
			if uid > 0:
				_auto_last_kind = "discard"
				_client.discard_card(uid)
	_auto_in_call = false


func _choose_response(you: Dictionary) -> Dictionary:
	var options: Array = you.get("pending_options", [])
	var hand: Array = you.get("hand", [])
	for opt_raw in options:
		var o := str(opt_raw)
		match o:
			"parry":
				var uid := _find_hand_uid_by_def(hand, "parry")
				if uid > 0:
					return {"decision": "parry", "card_uid": uid}
			"weapon_parry", "discard_weapon":
				var wuid := _find_hand_weapon_uid(hand)
				if wuid > 0:
					return {"decision": o, "card_uid": wuid}
			"decline", "take_wound", "lose_honor", "take_discard", "draw_deck":
				return {"decision": o}
	return {}


func _find_hand_uid_by_def(hand: Array, def_id: String) -> int:
	for c in hand:
		if typeof(c) == TYPE_DICTIONARY and str((c as Dictionary).get("def", "")) == def_id:
			return int((c as Dictionary).get("uid", -1))
	return -1


func _find_hand_weapon_uid(hand: Array) -> int:
	for c in hand:
		if typeof(c) != TYPE_DICTIONARY:
			continue
		var cd: Dictionary = c
		var info: Dictionary = CardCatalog.get_card(str(cd.get("def", "")))
		if str(info.get("type", "")) == "weapon":
			return int(cd.get("uid", -1))
	return -1


func _choose_play(view: Dictionary, you: Dictionary) -> Dictionary:
	var me := int(you.get("player_id", 0))
	var hand: Array = you.get("hand", [])
	var players: Array = view.get("players", [])
	for c in hand:
		if typeof(c) != TYPE_DICTIONARY:
			continue
		var cd: Dictionary = c
		var uid := int(cd.get("uid", -1))
		if uid <= 0 or _auto_bad_uids.has(uid):
			continue
		var info: Dictionary = CardCatalog.get_card(str(cd.get("def", "")))
		var eff := str(info.get("effect", ""))
		match eff:
			"weapon":
				if int(you.get("weapons_played", 0)) >= int(you.get("weapons_limit", 2)):
					continue
				for p in players:
					if typeof(p) != TYPE_DICTIONARY:
						continue
					var target: Dictionary = p
					if int(target.get("player_id", 0)) != me and not bool(target.get("is_harmless", false)):
						return {"card_uid": uid, "params": {"target_id": int(target.get("player_id", 0))}}
			"armor", "focus", "fast_draw":
				return {"card_uid": uid, "params": {"target_id": me}}
			"battle_cry", "jujutsu", "tea_ceremony", "daimyo":
				return {"card_uid": uid, "params": {}}
			"breathing":
				for p in players:
					if typeof(p) == TYPE_DICTIONARY and int((p as Dictionary).get("player_id", 0)) != me:
						return {"card_uid": uid, "params": {"target_id": int((p as Dictionary).get("player_id", 0))}}
			"diversion":
				for p in players:
					if typeof(p) == TYPE_DICTIONARY and int((p as Dictionary).get("player_id", 0)) != me and int((p as Dictionary).get("hand_count", 0)) > 0:
						return {"card_uid": uid, "params": {"target_id": int((p as Dictionary).get("player_id", 0))}}
			"geisha":
				for p in players:
					if typeof(p) != TYPE_DICTIONARY:
						continue
					var pd: Dictionary = p
					var pid := int(pd.get("player_id", 0))
					if pid == me:
						continue
					var in_play: Array = pd.get("in_play", [])
					if not in_play.is_empty() and typeof(in_play[0]) == TYPE_DICTIONARY:
						return {"card_uid": uid, "params": {"target_id": pid, "mode": "property", "property_uid": int((in_play[0] as Dictionary).get("uid", -1))}}
					if int(pd.get("hand_count", 0)) > 0:
						return {"card_uid": uid, "params": {"target_id": pid, "mode": "hand"}}
			_:
				pass
	return {}
