class_name AudioService
extends Node

signal sound_enabled_changed(enabled: bool)

const MUSIC_DAY := &"music_day"
const MUSIC_NIGHT := &"music_night"
const SFX_CHEST := &"sfx_chest"
const SFX_DAMAGE := &"sfx_damage"
const SFX_DEATH := &"sfx_death"
const SFX_VICTORY := &"sfx_victory"
const FADE_OUT_MS := 250
const FADE_IN_MS := 300
const MUSIC_VOLUME := 0.5
const MUSIC := {MUSIC_DAY: preload("res://audio/music_day_theme.mp3"), MUSIC_NIGHT: preload("res://audio/music_night_theme.mp3")}
const EFFECTS := {
	SFX_CHEST: preload("res://audio/sfx_chest.wav"), SFX_DAMAGE: preload("res://audio/sfx_damage.wav"),
	SFX_DEATH: preload("res://audio/sfx_death.wav"), SFX_VICTORY: preload("res://audio/sfx_victory.wav")}

var _settings_path: String
var _enabled := true
var _music: Dictionary[StringName, AudioStreamPlayer] = {}
var _effects: Dictionary[StringName, AudioStreamPlayer] = {}
var _active_effects: Dictionary = {}
var _desired: StringName
var _fade: Tween
var _game_state: Node
var _boundary := Timer.new()

static func is_day_theme_time(hour: int) -> bool:
	return hour >= 5 and hour < 18

static func choose_music_track(asleep: bool, hour: int) -> StringName:
	return MUSIC_DAY if not asleep and is_day_theme_time(hour) else MUSIC_NIGHT

static func ms_until_next_theme_boundary(time_dict: Dictionary) -> int:
	var hour := int(time_dict.get("hour", 0))
	var boundary := 5 if hour < 5 else (18 if hour < 18 else 29)
	var seconds := (boundary - hour) * 3600 - int(time_dict.get("minute", 0)) * 60 - int(time_dict.get("second", 0))
	return maxi(1000, seconds * 1000 - int(time_dict.get("millisecond", 0)))

func _init(settings_path: String = "user://settings.cfg") -> void:
	_settings_path = settings_path
	var settings := ConfigFile.new()
	if settings.load(_settings_path) == OK:
		_enabled = settings.get_value("audio", "sound_enabled", true) != false
	add_child(_boundary)

func _ready() -> void:
	for key: StringName in MUSIC:
		var stream: AudioStreamMP3 = MUSIC[key]
		stream.loop = true
		_music[key] = _player(key, stream)
	for key: StringName in EFFECTS:
		_effects[key] = _player(key, EFFECTS[key])
		_effects[key].finished.connect(_finish_sfx.bind(key))
	_boundary.one_shot = true
	_boundary.ignore_time_scale = true
	_boundary.timeout.connect(_sync_theme)
	bind_game_state(_game_state if is_instance_valid(_game_state) else get_node_or_null("/root/GameState"))

func _player(key: StringName, stream: AudioStream) -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	player.name = key
	player.stream = stream
	add_child(player)
	return player

func bind_game_state(game_state: Node) -> void:
	if is_instance_valid(_game_state) and _game_state.is_connected(&"changed", _sync_theme):
		_game_state.disconnect(&"changed", _sync_theme)
	_game_state = game_state
	if game_state != null and game_state.has_signal(&"changed"):
		game_state.connect(&"changed", _sync_theme)
		_sync_theme()
	else:
		_boundary.stop()

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED and is_node_ready():
		_sync_theme()

func _sync_theme() -> void:
	if not is_instance_valid(_game_state) or not _boundary.is_inside_tree(): return
	var now := Time.get_time_dict_from_system()
	play_music(choose_music_track(_game_state.get("asleep") == true, now.hour))
	_boundary.start(ms_until_next_theme_boundary(now) / 1000.0)

func is_sound_enabled() -> bool:
	return _enabled

func set_sound_enabled(enabled: bool) -> void:
	if enabled == _enabled: return
	_enabled = enabled
	var settings := ConfigFile.new()
	settings.load(_settings_path)
	settings.set_value("audio", "sound_enabled", enabled)
	settings.save(_settings_path)
	if enabled:
		_resume_desired()
	else:
		_stop_players()
		for player: AudioStreamPlayer in _effects.values(): player.stop()
		_active_effects.clear()
	sound_enabled_changed.emit(enabled)

func play_music(key: StringName) -> void:
	if not MUSIC.has(key) or key == _desired: return
	_desired = key
	_resume_desired()

func stop_music() -> void:
	_desired = &""
	_stop_players()

func _stop_players() -> void:
	_cancel_fade()
	for player: AudioStreamPlayer in _music.values(): player.stop()

func _cancel_fade() -> void:
	if _fade != null: _fade.kill()
	_fade = null

func _resume_desired() -> void:
	if not _enabled or not _active_effects.is_empty() or not _music.has(_desired): return
	_cancel_fade()
	var incoming := _music[_desired]
	var outgoing := _music[MUSIC_NIGHT if _desired == MUSIC_DAY else MUSIC_DAY]
	_fade = create_tween()
	if outgoing.playing and not outgoing.stream_paused:
		_fade.tween_property(outgoing, "volume_linear", 0.0, FADE_OUT_MS / 1000.0)
		_fade.tween_callback(outgoing.stop)
	else:
		outgoing.stop()
	if incoming.stream_paused:
		incoming.stream_paused = false
		incoming.volume_db = linear_to_db(MUSIC_VOLUME)
	elif not incoming.playing:
		incoming.volume_linear = 0.0
		_fade.tween_callback(incoming.play)
	_fade.tween_property(incoming, "volume_linear", MUSIC_VOLUME, FADE_IN_MS / 1000.0)

func play_sfx(key: StringName) -> void:
	if not _enabled or not _effects.has(key): return
	_cancel_fade()
	for player: AudioStreamPlayer in _music.values():
		if player.playing: player.stream_paused = true
	_active_effects[key] = true
	var effect := _effects[key]
	effect.stop()
	effect.play()

func _finish_sfx(key: StringName) -> void:
	_active_effects.erase(key)
	if _active_effects.is_empty(): _resume_desired()
