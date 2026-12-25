extends Node
## Lightweight UI / game sound-effect player owned by UIManager.
## Uses a small pool of AudioStreamPlayer nodes and procedurally generated
## WAV assets (assets/audio/sfx/*.wav). Master volume is applied on the Master
## bus (Settings.master_volume); sound effects additionally honour
## Settings.sfx_enabled (full mute) and Settings.sfx_volume. Silent in headless runs.
## No class_name: use const SfxManager = preload("res://scripts/ui/sfx_manager.gd").

const SOUND_DIR := "res://assets/audio/sfx/"
const SOUND_NAMES := [
	"ui_click", "ui_hover", "card_play", "card_draw", "sword_slash",
	"parry_clang", "wound", "heal", "honor", "turn", "gong", "victory",
	"defeat", "error",
]
## Mix trim per effect (dB). WAV assets are RMS-normalised to target loudness
## by tools/generate_sound_effects.py; these trims compensate for the sounds
## whose peak ceiling kept them slightly below their RMS target so every effect
## lands in the same perceived loudness band.
const BASE_VOLUME_DB := {
	"ui_click": 0.0,
	"ui_hover": 0.0,
	"card_play": 0.0,
	"card_draw": 2.0,
	"sword_slash": 4.5,
	"parry_clang": 4.5,
	"wound": 0.0,
	"heal": 0.0,
	"honor": 0.0,
	"turn": 0.0,
	"gong": 4.0,
	"victory": 4.5,
	"defeat": 4.0,
	"error": 0.0,
}
const POOL_SIZE := 8
const SETTINGS_PATH := "/root/Settings"

var _players: Array[AudioStreamPlayer] = []
var _streams: Dictionary = {}
var _last_at_ms: Dictionary = {}
var _next_index := 0
var _enabled := false
var _settings: Node = null


func _ready() -> void:
	_enabled = DisplayServer.get_name() != "headless"
	_settings = get_node_or_null(SETTINGS_PATH)
	if not _enabled:
		return
	for snd_name in SOUND_NAMES:
		if not ResourceLoader.exists(SOUND_DIR + snd_name + ".wav"):
			continue
		var res: Resource = load(SOUND_DIR + snd_name + ".wav")
		if res is AudioStream:
			_streams[snd_name] = res
	for i in POOL_SIZE:
		var player := AudioStreamPlayer.new()
		player.name = "SfxPlayer%d" % i
		add_child(player)
		_players.append(player)


func has_sound(snd_name: String) -> bool:
	return _streams.has(snd_name)


## Plays a sound effect. `min_interval_ms` suppresses machine-gun repeats of the
## same sound (e.g. several cards drawn in one batch). `pitch_jitter` adds a
## small random pitch variation for variety (0 = exact pitch).
func play(snd_name: String, volume_db: float = 0.0, pitch: float = 1.0, min_interval_ms: int = 45, pitch_jitter: float = 0.0) -> void:
	if not _enabled or _players.is_empty():
		return
	if not _streams.has(snd_name):
		return
	var user_gain_db := 0.0
	if _settings != null and is_instance_valid(_settings):
		if not bool(_settings.call("get_value", "sfx_enabled", true)):
			return
		var sfx_volume := clampf(float(_settings.call("get_value", "sfx_volume", 1.0)), 0.0, 1.0)
		if sfx_volume <= 0.001:
			return
		user_gain_db = linear_to_db(sfx_volume)
	var now := Time.get_ticks_msec()
	var last := int(_last_at_ms.get(snd_name, -100000))
	if now - last < min_interval_ms:
		return
	_last_at_ms[snd_name] = now

	var player: AudioStreamPlayer = null
	for p in _players:
		if not p.playing:
			player = p
			break
	if player == null:
		player = _players[_next_index % _players.size()]
		_next_index = (_next_index + 1) % _players.size()

	var real_pitch := pitch
	if pitch_jitter > 0.0:
		real_pitch *= 1.0 + randf_range(-pitch_jitter, pitch_jitter)
	player.stream = _streams[snd_name]
	player.volume_db = float(BASE_VOLUME_DB.get(snd_name, 0.0)) + volume_db + user_gain_db
	player.pitch_scale = clampf(real_pitch, 0.5, 2.0)
	player.play()
