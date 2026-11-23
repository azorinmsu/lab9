extends Node
## Centralized original audio system for ARENA ZERO.
## A single music player and a reusable pool of short sound-effect players avoid
## creating AudioStreamPlayer nodes on every shot or UI interaction.

const MUSIC_PATH := "res://audio/music_loop.wav"
const SFX_PATHS := {
	"shot": "res://audio/sfx/shot.wav",
	"hit": "res://audio/sfx/hit.wav",
	"elimination": "res://audio/sfx/elimination.wav",
	"event": "res://audio/sfx/event.wav",
	"ui_click": "res://audio/sfx/ui_click.wav",
	"respawn": "res://audio/sfx/respawn.wav",
	"orbital": "res://audio/sfx/orbital.wav"
}
const PLAYER_POOL_SIZE := 10
const SFX_COOLDOWN_MS := {
	"shot": 105,
	"hit": 85,
	"elimination": 240,
	"event": 300,
	"ui_click": 45,
	"respawn": 120,
	"orbital": 450
}

var _music_player: AudioStreamPlayer
var _sfx_players: Array[AudioStreamPlayer] = []
var _sfx_streams: Dictionary = {}
var _last_played_ms: Dictionary = {}
var _next_player := 0
var _muted := false
var _music_started := false

func _ready() -> void:
	_music_player = AudioStreamPlayer.new()
	_music_player.name = "BackgroundMusic"
	_music_player.volume_db = -16.0
	add_child(_music_player)

	var music_stream := load(MUSIC_PATH) as AudioStreamWAV
	if music_stream != null:
		music_stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
		music_stream.loop_begin = 0
		var bytes_per_frame := 4 if music_stream.stereo else 2
		music_stream.loop_end = int(music_stream.data.size() / bytes_per_frame)
		_music_player.stream = music_stream
		start_music()

	for sound_name in SFX_PATHS:
		_sfx_streams[sound_name] = load(str(SFX_PATHS[sound_name]))

	for index in range(PLAYER_POOL_SIZE):
		var player := AudioStreamPlayer.new()
		player.name = "SFXPlayer%02d" % index
		player.volume_db = -12.0
		add_child(player)
		_sfx_players.append(player)

	AudioServer.set_bus_mute(0, _muted)

func start_music() -> void:
	if _music_player == null or _music_player.stream == null:
		return
	if not _music_started:
		_music_player.play()
		_music_started = true

func play_sfx(sound_name: String, volume_db: float = -12.0, pitch_scale: float = 1.0) -> void:
	if _muted or not _sfx_streams.has(sound_name) or _sfx_players.is_empty():
		return
	var now := Time.get_ticks_msec()
	var previous := int(_last_played_ms.get(sound_name, -1000000))
	var cooldown := int(SFX_COOLDOWN_MS.get(sound_name, 80))
	if now - previous < cooldown:
		return
	_last_played_ms[sound_name] = now

	var player := _sfx_players[_next_player]
	_next_player = (_next_player + 1) % _sfx_players.size()
	player.stop()
	player.stream = _sfx_streams[sound_name]
	player.volume_db = volume_db
	player.pitch_scale = clampf(pitch_scale, 0.7, 1.35)
	player.play()

func toggle_mute() -> bool:
	set_muted(not _muted)
	return _muted

func set_muted(value: bool) -> void:
	_muted = value
	AudioServer.set_bus_mute(0, _muted)

func is_muted() -> bool:
	return _muted
