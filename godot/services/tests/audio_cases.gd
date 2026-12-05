extends RefCounted

const Checks := preload("res://services/tests/checks.gd")
const AUDIO := "res://audio/"
const DAY := "music_day_theme.mp3"
const NIGHT := "music_night_theme.mp3"
const EFFECTS := ["sfx_chest", "sfx_damage", "sfx_death", "sfx_victory"]

func run(t: Checks) -> void:
	for file: String in [DAY, NIGHT]:
		t.check(ResourceLoader.exists(AUDIO + file, "AudioStreamMP3"), "import music: " + file)
	for key: String in EFFECTS:
		t.check(ResourceLoader.exists(AUDIO + key + ".wav", "AudioStreamWAV"), "import effect: " + key)
	var script := t.script_at("res://services/audio_service.gd")
	if not script: return
	for hour in 24:
		var day := hour in range(5, 18)
		t.check(script.is_day_theme_time(hour) == day, "day hour %d" % hour)
		t.check(script.choose_music_track(false, hour) == (&"music_day" if day else &"music_night"), "awake hour %d" % hour)
		t.check(script.choose_music_track(true, hour) == &"music_night", "asleep hour %d" % hour)
	for row: Array in [[4, 59, 59, 900, 1000], [5, 0, 0, 0, 46800000], [17, 58, 59, 750, 60250],
			[18, 0, 0, 0, 39600000], [23, 58, 0, 0, 18120000], [0, 0, 0, 0, 18000000]]:
		var time := {"hour": row[0], "minute": row[1], "second": row[2], "millisecond": row[3]}
		t.check(script.ms_until_next_theme_boundary(time) == row[4], "next music boundary " + str(time))
	var cfg_path := t.directory.path_join("settings.cfg")
	var audio: Node = script.new(cfg_path)
	t.tree.root.add_child(audio)
	var notices: Array[bool] = []
	audio.sound_enabled_changed.connect(func(on: bool) -> void: notices.append(on))
	t.check(audio.is_sound_enabled(), "fresh master toggle defaults on")
	var players: Dictionary = {}
	for node: Node in audio.find_children("*", "AudioStreamPlayer", true, false):
		var player := node as AudioStreamPlayer
		if player.stream: players[player.stream.resource_path.get_file()] = player
	if t.check(players.size() == 6, "music and all four effects warmed before first tap"):
		await _transitions(t, audio, players)
	audio.set_sound_enabled(false)
	audio.set_sound_enabled(false)
	t.check(notices == [false], "master toggle emits only on change")
	var cfg := ConfigFile.new()
	t.check(cfg.load(cfg_path) == OK and cfg.get_value("audio", "sound_enabled", true) == false, "settings saved")
	audio.play_sfx(&"sfx_chest")
	for player: AudioStreamPlayer in players.values():
		t.check(not player.playing, "mute silences every player")
	audio.free()
	var restored: Node = script.new(cfg_path)
	t.tree.root.add_child(restored)
	t.check(not restored.is_sound_enabled(), "mute survives instance restart")
	restored.set_sound_enabled(true)
	var state := t.tree.root.get_node("GameState")
	state.check_in("bed", 630)
	await t.tree.create_timer(0.65).timeout
	t.check(restored.get_node("music_night").playing, "GameState.changed selects night during sleep")
	state.reset()
	restored.free()
	await t.tree.create_timer(0.2).timeout

func _transitions(t: Checks, audio: Node, players: Dictionary) -> void:
	var day: AudioStreamPlayer = players[DAY]
	var night: AudioStreamPlayer = players[NIGHT]
	t.check(day.stream.loop and night.stream.loop, "both themes loop")
	audio.stop_music()
	audio.play_music(&"music_day")
	await t.tree.create_timer(0.36).timeout
	t.check(day.playing and is_equal_approx(db_to_linear(day.volume_db), 0.5), "day fades to half volume")
	audio.play_music(&"music_night")
	await t.tree.create_timer(0.09).timeout
	t.check(day.playing and db_to_linear(day.volume_db) < 0.5, "outgoing day fades instead of cutting")
	audio.play_music(&"music_day")
	audio.play_music(&"music_night")
	await t.tree.create_timer(0.65).timeout
	t.check(not day.playing and night.playing and is_equal_approx(db_to_linear(night.volume_db), 0.5), "rapid switches leave one looping theme")
	audio.play_sfx(&"sfx_chest")
	audio.play_sfx(&"sfx_damage")
	audio.play_sfx(&"sfx_damage")
	t.check(night.stream_paused and players["sfx_damage.wav"].playing, "effect interrupts music")
	audio.play_music(&"music_day")
	await t.tree.create_timer(0.4).timeout
	t.check(not day.playing and night.stream_paused, "shorter effect cannot resume over longer effect")
	await t.tree.create_timer(1.0).timeout
	t.check(day.playing and not day.stream_paused and not night.playing, "last effect resumes latest desired track")
