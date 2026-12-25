extends Node
## Root of scenes/server/server_main.tscn.
## Parses configuration from env / user args (after "--"), starts ServerSession
## and the ENet host, handles graceful shutdown. Never logs the invite password.

const NetworkProtocol = preload("res://scripts/network/network_protocol.gd")
const ServerSession = preload("res://scripts/server/server_session.gd")

var _session = null
var _shutting_down: bool = false


func _ready() -> void:
	get_tree().set_auto_accept_quit(false)
	var cfg: Dictionary = parse_config()
	var errors: Array = cfg.get("errors", [])
	_session = ServerSession.new()
	_session.name = "ServerSession"
	add_child(_session)
	if not errors.is_empty():
		for e in errors:
			_session.log_info("Ошибка конфигурации: " + str(e))
		_session.shutdown()
		_finish(1)
		return
	_session.setup(cfg)
	var port := int(cfg["port"])
	var err: Error = Net.host_server(port, NetworkProtocol.MAX_CLIENTS)
	if err != OK:
		_session.log_info("Не удалось запустить сервер на порту %d (ошибка %d)." % [port, int(err)])
		_session.shutdown()
		_finish(1)
		return
	_session.log_info("Samurai Sword Online — сервер запущен")
	_session.log_info("Конфигурация: port=%d, invite_password=%s, admin_password=%s, grace_seconds=%s, seed=%s, join_rate=%d/%sс, join_timeout=%sс, verbose=%s" % [
		port,
		"set" if str(cfg["invite_password"]) != "" else "not_set",
		"set" if str(cfg["admin_password"]) != "" else "not_set",
		str(cfg["grace_seconds"]),
		str(cfg["seed"]) if int(cfg["seed"]) >= 0 else "random",
		int(cfg["join_rate_max"]),
		str(cfg["join_rate_window"]),
		str(cfg["join_timeout"]),
		str(bool(cfg["verbose"])),
	])


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_shutdown("получен запрос на закрытие")
	elif what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_shutdown("получен запрос на закрытие")


func _shutdown(reason: String) -> void:
	if _shutting_down:
		return
	_shutting_down = true
	if _session != null:
		_session.log_info("Завершение работы сервера: " + reason)
		_session.shutdown()
	Net.close()
	_finish(0)


func _finish(code: int) -> void:
	_shutting_down = true
	var tree := get_tree()
	if tree != null:
		tree.quit(code)


func _exit_tree() -> void:
	if not _shutting_down:
		_shutting_down = true
		if _session != null:
			_session.shutdown()
		Net.close()


# ---------------------------------------------------------------------------
# Configuration (env + args after "--")
# ---------------------------------------------------------------------------

func parse_config() -> Dictionary:
	var cfg := {
		"port": NetworkProtocol.DEFAULT_PORT,
		"invite_password": "",
		"admin_password": "",
		"grace_seconds": NetworkProtocol.DEFAULT_RECONNECT_GRACE_SECONDS,
		"seed": -1,
		"verbose": false,
		"join_rate_max": NetworkProtocol.JOIN_RATE_MAX,
		"join_rate_window": NetworkProtocol.JOIN_RATE_WINDOW_SECONDS,
		"join_timeout": NetworkProtocol.JOIN_TIMEOUT_SECONDS,
		"errors": [],
	}
	var errors: Array = cfg["errors"]
	var password_file := ""
	var arg_password_file := ""
	var admin_password_file := ""
	var arg_admin_password_file := ""

	# --- Environment ---
	var env_port := OS.get_environment("SS_PORT")
	if env_port != "":
		_apply_int(cfg, "port", env_port, 1, 65535, "SS_PORT")
	var env_password := OS.get_environment("SS_INVITE_PASSWORD")
	if env_password != "":
		cfg["invite_password"] = env_password
	var env_password_file := OS.get_environment("SS_INVITE_PASSWORD_FILE")
	if env_password_file != "":
		password_file = env_password_file
	var env_admin_password := OS.get_environment("SS_ADMIN_PASSWORD")
	if env_admin_password != "":
		cfg["admin_password"] = env_admin_password
	var env_admin_password_file := OS.get_environment("SS_ADMIN_PASSWORD_FILE")
	if env_admin_password_file != "":
		admin_password_file = env_admin_password_file
	var env_grace := OS.get_environment("SS_GRACE_SECONDS")
	if env_grace != "":
		_apply_float(cfg, "grace_seconds", env_grace, 0.0, 86400.0, "SS_GRACE_SECONDS")
	var env_seed := OS.get_environment("SS_SEED")
	if env_seed != "":
		_apply_int(cfg, "seed", env_seed, -2147483648, 2147483647, "SS_SEED")
	var env_verbose := OS.get_environment("SS_VERBOSE")
	if env_verbose != "":
		cfg["verbose"] = _is_truthy(env_verbose)
	if OS.get_environment("SS_JOIN_RATE_MAX") != "":
		_apply_int(cfg, "join_rate_max", OS.get_environment("SS_JOIN_RATE_MAX"), 0, 1000000, "SS_JOIN_RATE_MAX")
	if OS.get_environment("SS_JOIN_RATE_WINDOW") != "":
		_apply_float(cfg, "join_rate_window", OS.get_environment("SS_JOIN_RATE_WINDOW"), 0.1, 86400.0, "SS_JOIN_RATE_WINDOW")
	if OS.get_environment("SS_JOIN_TIMEOUT") != "":
		_apply_float(cfg, "join_timeout", OS.get_environment("SS_JOIN_TIMEOUT"), 0.1, 3600.0, "SS_JOIN_TIMEOUT")

	# --- Command line (engine args first, then user args after "--": later wins) ---
	var all_args: Array = []
	all_args.append_array(OS.get_cmdline_args())
	all_args.append_array(OS.get_cmdline_user_args())
	for raw_arg in all_args:
		var arg := str(raw_arg)
		if arg == "--verbose":
			cfg["verbose"] = true
		elif arg.begins_with("--port="):
			_apply_int(cfg, "port", arg.substr(7), 1, 65535, "--port")
		elif arg.begins_with("--password-file="):
			arg_password_file = arg.substr(16)
		elif arg.begins_with("--admin-password-file="):
			arg_admin_password_file = arg.substr(22)
		elif arg.begins_with("--grace="):
			_apply_float(cfg, "grace_seconds", arg.substr(8), 0.0, 86400.0, "--grace")
		elif arg.begins_with("--seed="):
			_apply_int(cfg, "seed", arg.substr(7), -2147483648, 2147483647, "--seed")
		elif arg.begins_with("--join-rate-max="):
			_apply_int(cfg, "join_rate_max", arg.substr(16), 0, 1000000, "--join-rate-max")
		elif arg.begins_with("--join-rate-window="):
			_apply_float(cfg, "join_rate_window", arg.substr(19), 0.1, 86400.0, "--join-rate-window")
		elif arg.begins_with("--join-timeout="):
			_apply_float(cfg, "join_timeout", arg.substr(15), 0.1, 3600.0, "--join-timeout")
	# Argument file path overrides env file path.
	if arg_password_file != "":
		password_file = arg_password_file
	if arg_admin_password_file != "":
		admin_password_file = arg_admin_password_file

	# --- Password file takes precedence over SS_INVITE_PASSWORD ---
	if password_file != "":
		var file_password: Dictionary = _read_password_file(password_file)
		if bool(file_password.get("ok", false)):
			cfg["invite_password"] = str(file_password.get("password", ""))
		else:
			errors.append("не удалось прочитать файл пароля: " + str(file_password.get("error", "")))
	# --- Admin password file takes precedence over SS_ADMIN_PASSWORD ---
	if admin_password_file != "":
		var file_admin_password: Dictionary = _read_password_file(admin_password_file)
		if bool(file_admin_password.get("ok", false)):
			cfg["admin_password"] = str(file_admin_password.get("password", ""))
		else:
			errors.append("не удалось прочитать файл пароля администратора: " + str(file_admin_password.get("error", "")))
	return cfg


func _read_password_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": "файл не найден"}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"ok": false, "error": "ошибка открытия (%d)" % FileAccess.get_open_error()}
	var text := f.get_as_text()
	f.close()
	var nl := text.find("\n")
	var line := text if nl < 0 else text.substr(0, nl)
	while line.ends_with("\r"):
		line = line.substr(0, line.length() - 1)
	return {"ok": true, "error": "", "password": line}


func _apply_int(cfg: Dictionary, key: String, raw: String, min_value: int, max_value: int, source: String) -> void:
	var s := raw.strip_edges()
	if not s.is_valid_int():
		cfg["errors"].append("%s: ожидается целое число" % source)
		return
	var v := int(s)
	if v < min_value or v > max_value:
		cfg["errors"].append("%s: значение вне диапазона %d..%d" % [source, min_value, max_value])
		return
	cfg[key] = v


func _apply_float(cfg: Dictionary, key: String, raw: String, min_value: float, max_value: float, source: String) -> void:
	var s := raw.strip_edges()
	if not s.is_valid_float():
		cfg["errors"].append("%s: ожидается число" % source)
		return
	var v := float(s)
	if is_nan(v) or is_inf(v) or v < min_value or v > max_value:
		cfg["errors"].append("%s: значение вне диапазона %s..%s" % [source, str(min_value), str(max_value)])
		return
	cfg[key] = v


static func _is_truthy(value: String) -> bool:
	var v := value.strip_edges().to_lower()
	return v == "1" or v == "true" or v == "yes" or v == "on"
