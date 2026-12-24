extends Node
## Lightweight UI / game sound-effect player owned by UIManager.
## Uses a small pool of AudioStreamPlayer nodes and procedurally generated
## WAV assets (assets/audio/sfx/*.wav). Volume follows the existing Master bus
## (Settings.master_volume). Silent in headless runs.
## No class_name: use const SfxManager = preload("res://scripts/ui/sfx_manager.gd").

const SOUND_DIR := "res://assets/audio/sfx/"
const SOUND_NAMES := [
	"ui_click", "ui_hover", "card_play", "card_draw", "sword_slash",
	"parry_clang", "wound", "heal", "honor", "turn", "gong", "victory",
	"defeat", "error",
]
## Base mix levels (dB) so individual effects sit well against each other.
const BASE_VOLUME_DB := {
	"ui_click": -7.0,
	"ui_hover": -16.0,
	"card_play": -5.0,
	"card_draw": -9.0,
	"sword_slash": -3.0,
	"parry_clang": -3.0,
	"wound": -3.0,
	"heal": -5.0,
	"honor": -6.0,
	"turn": -7.0,
	"gong": -2.0,
	"victory": -2.0,
	"defeat": -2.0,
	"error": -5.0,
}
const POOL_SIZE := 8

var _players: Array[AudioStreamPlayer] = []
var _streams: Dictionary = {}
var _last_at_ms: Dictionary = {}
var _next_index := 0
var _enabled := false


func _ready() -> void:
	_enabled = DisplayServer.get_name() != "headless"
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
	player.volume_db = float(BASE_VOLUME_DB.get(snd_name, -6.0)) + volume_db
	player.pitch_scale = clampf(real_pitch, 0.5, 2.0)
	player.play()
