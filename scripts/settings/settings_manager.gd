extends Node
## Autoload "Settings": local client settings persisted in user://settings.cfg.
## Safe to load on a headless server (display settings are not applied there).

const SETTINGS_PATH := "user://settings.cfg"
const SECTION := "settings"
const DEFAULTS := {
	"player_name": "",
	"last_address": "127.0.0.1",
	"last_port": 24500,
	"fullscreen": false,
	"vsync": true,
	"master_volume": 1.0,
	"sfx_enabled": true,
	"sfx_volume": 1.0,
}

var _data: Dictionary = {}


func _ready() -> void:
	load_settings()
	apply_display()


func load_settings() -> void:
	_data = DEFAULTS.duplicate(true)
	var cfg := ConfigFile.new()
	var err := cfg.load(SETTINGS_PATH)
	if err != OK:
		return
	for key in DEFAULTS.keys():
		if cfg.has_section_key(SECTION, key):
			var value: Variant = cfg.get_value(SECTION, key)
			if _is_compatible(value, DEFAULTS[key]):
				_data[key] = value
	if not _is_valid_port(_data["last_port"]):
		_data["last_port"] = DEFAULTS["last_port"]
	_data["master_volume"] = clampf(float(_data["master_volume"]), 0.0, 1.0)
	_data["sfx_volume"] = clampf(float(_data["sfx_volume"]), 0.0, 1.0)


func save_settings() -> void:
	var cfg := ConfigFile.new()
	for key in _data.keys():
		cfg.set_value(SECTION, key, _data[key])
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		push_warning("Settings: failed to save %s (error %d)" % [SETTINGS_PATH, err])


func get_value(key: String, default_value: Variant = null) -> Variant:
	if _data.has(key):
		return _data[key]
	if DEFAULTS.has(key):
		return DEFAULTS[key]
	return default_value


func set_value(key: String, value: Variant, save_now: bool = true) -> void:
	if key == "master_volume" or key == "sfx_volume":
		value = clampf(float(value), 0.0, 1.0)
	_data[key] = value
	if key == "fullscreen":
		apply_display()
	elif key == "vsync":
		apply_vsync()
	elif key == "master_volume":
		apply_audio()
	if save_now:
		save_settings()


func reset_to_defaults() -> void:
	_data = DEFAULTS.duplicate(true)
	apply_display()
	apply_vsync()
	apply_audio()
	save_settings()


func apply_display() -> void:
	if _is_headless():
		return
	var want_fullscreen: bool = bool(get_value("fullscreen", false))
	var mode := DisplayServer.window_get_mode()
	if want_fullscreen and mode != DisplayServer.WINDOW_MODE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	elif not want_fullscreen and mode == DisplayServer.WINDOW_MODE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)


func apply_vsync() -> void:
	if _is_headless():
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if bool(get_value("vsync", true)) else DisplayServer.VSYNC_DISABLED)


func apply_audio() -> void:
	var master_idx := AudioServer.get_bus_index("Master")
	if master_idx < 0:
		return
	var volume: float = clampf(float(get_value("master_volume", 1.0)), 0.0, 1.0)
	AudioServer.set_bus_mute(master_idx, volume <= 0.001)
	AudioServer.set_bus_volume_db(master_idx, linear_to_db(maxf(volume, 0.001)))


func _is_headless() -> bool:
	return DisplayServer.get_name() == "headless"


func _is_valid_port(value: Variant) -> bool:
	return typeof(value) == TYPE_INT and int(value) >= 1 and int(value) <= 65535


func _is_compatible(value: Variant, reference: Variant) -> bool:
	match typeof(reference):
		TYPE_STRING:
			return typeof(value) == TYPE_STRING
		TYPE_BOOL:
			return typeof(value) == TYPE_BOOL
		TYPE_INT:
			return typeof(value) == TYPE_INT
		TYPE_FLOAT:
			return typeof(value) == TYPE_FLOAT or typeof(value) == TYPE_INT
		_:
			return typeof(value) == typeof(reference)
