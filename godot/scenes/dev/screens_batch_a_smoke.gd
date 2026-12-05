extends SceneTree
## Run with -- capture to save the six 360x640 proof frames using a real renderer.

const SELF := "res://scenes/dev/screens_batch_a_smoke.gd"
const BOOT := "res://scenes/main.tscn"
const WINDOW := {"bedMin": 660, "wakeMin": 1140}
const GAME := preload("res://state/game_state.gd")
const STORAGE := preload("res://state/save_service.gd")
const LOCALE := preload("res://state/locale.gd")

var preview := OS.get_environment("HOME").path_join(".cache/opencode-scratch/screens_batch_a_preview")
var sandbox: String
var resume_run := false
var capture := false
var game: GAME
var router: SceneRouterNode
var locale: LOCALE
var checks := 0
var failures := 0
var oracle_attempts := 0
var morning_attempts := 0
var morning_context: Dictionary
var morning_locale: String
var submitted: Array

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	resume_run = args.size() == 2 and args[0] == "resume"
	capture = args.has("capture")
	sandbox = args[1] if resume_run else preview.path_join("save-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_recursive_absolute(sandbox) != OK:
		printerr("Could not create isolated save directory: ", sandbox)
		quit(1)
		return
	root.child_entered_tree.connect(_on_enter)
	_run.call_deferred()

func _on_enter(node: Node) -> void:
	if node.name in [&"SaveService", &"SecureStore"]:
		node.set("base_path", sandbox)
	if node.name == &"AudioService":
		node.set("_settings_path", sandbox.path_join("settings.cfg"))
	if node.scene_file_path == Routes.scene_path(Routes.MORNING_CHAT):
		node.call("set_transport", _morning_reply)

func _run() -> void:
	await process_frame
	create_timer(70.0).timeout.connect(func() -> void: printerr("Batch A smoke timed out"); quit(1))
	root.size = Vector2i(360, 640)
	game = root.get_node("GameState") as GAME
	router = root.get_node("SceneRouter") as SceneRouterNode
	locale = root.get_node("Locale") as LOCALE
	_check((root.get_node("SaveService") as STORAGE).base_path == sandbox, "isolated autoload before hydration")
	if resume_run:
		_check(game.asleep and game.pending_bed_time == 660, "new process hydrated pendingBedTime")
		router.scene_changed.connect(_inspect_first_asleep_frame, CONNECT_ONE_SHOT)
		_boot()
		await _at(Routes.START_HOME)
		_finish()
		return
	_check(not game.state.game.onboardingDone, "first launch starts without a hero")
	for route: StringName in [Routes.TAVERN_ORACLE, Routes.ONBOARDING, Routes.HERO_CEREMONY, Routes.START_HOME, Routes.MORNING, Routes.MORNING_CHAT]:
		_check(ResourceLoader.exists(Routes.scene_path(route)), "playable scene: " + String(route))
	_boot()
	if not await _at(Routes.TAVERN_ORACLE) or failures:
		_finish()
		return
	await _test_oracle()
	await _test_manual()
	await _test_ceremony_home()
	await _test_night()
	await _test_other_outcomes()
	_finish()

func _test_oracle() -> void:
	_language("zh-Hans")
	_check(_caption("Slot1") == "与露玛同坐", "welcome in Simplified Chinese")
	await _snap("oracle_zh_Hans")
	current_scene.call("set_transport", _oracle_reply)
	_press("Slot1")
	await _frames(3)
	_check(_caption("Slot1") == tr("Try again") and _words().contains(tr("The stars went quiet")), "offline retry and manual escape")
	_press("Slot1")
	await _frames(3)
	_check(_caption("Slot1") == "晚班" and _caption("Slot2") == "早班", "two server suggestions")
	var field := _node("Answer") as LineEdit
	_check(field.max_length == 400 and field.placeholder_text == tr("Speak or type your answer..."), "localized bounded input")
	_press("Slot1")
	await _frames(3)
	_check(submitted == [{"role": "oracle", "text": "几点下班？"}, {"role": "user", "text": "晚班"}], "oracle receives complete transcript")
	_check(_caption("Slot1") == "保留这个时段" and _caption("Slot2") == "调整时间", "localized result actions")
	_check(_caption("WindowStrip").contains("23:00") and _caption("WindowStrip").contains("07:00"), "night-line recommendation formatted")
	_check(game.hero == null, "discussion alone does not summon")
	_press("Slot1")
	await _at(Routes.LUMA_TUTORIAL)
	_check(game.window == WINDOW and game.hero.type == "knight", "explicit acceptance summons the right hero")

func _test_manual() -> void:
	_open(Routes.ONBOARDING)
	await _at(Routes.ONBOARDING)
	var bed := _node("BedWheel") as WheelPicker
	var wake := _node("WakeWheel") as WheelPicker
	var submit := _node("Confirm") as PixelButton
	_check(bed.get_value() == 690 and wake.get_value() == 1140, "manual defaults 23:30 / 07:00")
	_check(bed.get_values() == PackedInt32Array(range(480, 721, 15)) and wake.get_values() == PackedInt32Array(range(960, 1321, 15)), "wheel endpoints and step")
	_language("ru")
	_check(_caption("WakeHeader") == "Подъём", "time-field translation, not wake action")
	await _frames(3)
	var intro := _node("Intro") as Label
	_check(intro.get_visible_line_count() == intro.get_line_count() and intro.get_line_count() >= 3, "all Russian rules fit the wood panel")
	_check(_node("Rules").get_global_rect().end.y < _node("BedPanel").global_position.y, "rules do not overlap the wheels")
	await _snap("onboarding_ru")
	for entry: Array in [[720, 1125, false], [720, 1140, true], [600, 1320, true], [585, 1320, false]]:
		bed.set_value(entry[0]); bed.value_changed.emit(entry[0])
		wake.set_value(entry[1]); wake.value_changed.emit(entry[1])
		_check(submit.disabled != entry[2], "duration gate for %s minutes" % (int(entry[1]) - int(entry[0])))
	_check(_caption("Warning") == tr("Maximum 12 hours"), "too-long explanation")
	_open(Routes.ONBOARDING, {"source": "oracle", "bedMin": 615, "wakeMin": 1080})
	await _at(Routes.ONBOARDING)
	_check((_node("BedWheel") as WheelPicker).get_value() == 615 and (_node("WakeWheel") as WheelPicker).get_value() == 1080 and _node("Back").visible, "oracle-adjust prefill and back")
	_press("Confirm")
	await _at(Routes.LUMA_TUTORIAL)
	_check(game.window == {"bedMin": 615, "wakeMin": 1080}, "manual confirmation persists the adjusted window")
	(current_scene as LumaTutorial).skip_pressed()
	await _at(Routes.START_HOME)
	_check(not router.can_go_back(), "finishing adjusted onboarding cannot reopen a stale setup screen")
	_open(Routes.ONBOARDING, {"mode": "change"})
	await _at(Routes.ONBOARDING)
	bed = _node("BedWheel") as WheelPicker
	wake = _node("WakeWheel") as WheelPicker
	bed.set_value(660); bed.value_changed.emit(660)
	wake.set_value(1140); wake.value_changed.emit(1140)
	_press("Confirm")
	await _at(Routes.START_HOME)
	_check(game.window == WINDOW, "first Settings change saves and routes home")
	_open(Routes.ONBOARDING, {"mode": "change"})
	await _at(Routes.ONBOARDING)
	_check((_node("BedWheel") as WheelPicker).get_value() == 660 and _node("Back").visible, "settings reads the saved window")
	_press("Confirm")
	_check(not router.is_transitioning() and _caption("Warning") == tr("Your window can only change once every 7 days."), "cooldown blocks a second change")

func _test_ceremony_home() -> void:
	_language("en")
	_open(Routes.HERO_CEREMONY)
	await _at(Routes.HERO_CEREMONY)
	await create_timer(0.7).timeout
	_check((_node("Hero") as HeroSprite).hero_type == "knight" and _caption("HeroName").to_lower() == "knight", "ceremony shows assigned class")
	_check(_caption("Loot").contains("+5%") and (_node("Hearts") as HeartRow).hp == 7, "ceremony derives rewards and hearts")
	await _snap("ceremony_en")
	_press("Continue")
	await _at(Routes.START_HOME)
	_check(not router.can_go_back(), "ceremony dismisses history")
	for entry: Array in [["en", "SLEEP"], ["zh-Hans", "睡觉"], ["ru", "СПАТЬ"]]:
		_language(entry[0])
		_check(_caption("SleepLabel") == entry[1], "live book plaques in " + String(entry[0]))
	_check(_node("JourneyStage") == null and not _node("DemoPanel").visible, "awake home does not run the carousel or show dev tools")
	var mifit: Node = root.get_node("MifitState")
	_check(not _node("SleepPlanButton").visible, "no unlinked sleep plan")
	mifit.call("set_connected", "de")
	_check(_node("SleepPlanButton").visible, "sleep plan follows Mi Fitness signal")
	mifit.call("disconnect_meta")
	await _snap("home_awake_ru")
	game.sleep_now()
	await create_timer(0.6).timeout
	game.wake_now() # An external wake changes the state without navigating Home.
	await create_timer(0.65).timeout
	_check(_node("JourneyStage") == null and _node("StartScreen").visible, "external wake completes the reverse fade and frees the carousel")

func _test_night() -> void:
	var initial_records := game.history.size()
	var initial_xp := game.xp
	game.clock = func() -> int: return _at_clock(23, 0)
	_press("SleepPlaque")
	var journey := _node("JourneyStage") as JourneyStage
	_check(game.asleep and journey != null, "sleep mounts Journey in place")
	await create_timer(0.21).timeout
	var book := _node("StartScreen") as Control
	_check(book.modulate.a > 0 and book.modulate.a < 1 and is_equal_approx(journey.modulate.a, 1.0 - book.modulate.a), "book and Journey crossfade together")
	await create_timer(0.46).timeout
	_check(not book.visible and journey.hp == 7 and journey.xp == initial_xp and journey.level == 1 and journey.hero_type == "knight", "settled Journey matches hero")
	var wake_button := _node("Wake") as SpriteButton
	var bag_button := journey.get_node("Dock/Bag") as SpriteButton
	var bag_caption := bag_button.get_node("Overlay") as Label
	var level_label := journey.get_node("TopHud/Level") as Label
	_language("en")
	_check(bag_caption.is_visible_in_tree() and bag_caption.text == "BAG", "sleeping dock names the bag in English")
	_language("zh-Hans")
	_check(wake_button.overlay_text == tr("Wake up", "action").to_upper(), "Journey wake action updates in Chinese while sleeping")
	_check(bag_caption.is_visible_in_tree() and bag_caption.text == "背包", "sleeping dock translates the bag live into Chinese")
	_language("ru")
	_check(wake_button.overlay_text == "ПРОСНУТЬСЯ" and level_label.text == tr("LV") + " 1", "both Journey HUD labels use the selected Russian locale")
	_check(bag_caption.is_visible_in_tree() and bag_caption.text == "СУМКА", "sleeping dock translates the bag live into Russian")
	var released_y := bag_caption.position.y
	var bag_hit := bag_button.get_node("HitArea") as Button
	bag_hit.button_down.emit()
	_check(is_equal_approx(bag_caption.position.y, released_y + 2) and bag_caption.text == "СУМКА", "bag label sinks with pressed wood")
	bag_hit.button_up.emit()
	_check(is_equal_approx(bag_caption.position.y, released_y), "bag label returns to resting position")
	await _snap("home_asleep_ru")
	var output: Array = []
	var code := OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script", SELF, "--", "resume", sandbox], output, true)
	var child_output := "\n".join(output)
	var clean_boot := code == 0 and child_output.contains("screens_batch_a_smoke: PASS") and not child_output.contains("ERROR:")
	_check(clean_boot, "cold boot from saved night" if clean_boot else child_output)
	game.clock = func() -> int: return _at_clock(7, 0, 1)
	journey.wake_pressed.emit(); journey.wake_pressed.emit()
	_check(game.history.size() == initial_records + 1 and game.xp == initial_xp + 100 and not book.visible, "one wake; sleeping layer stays until covered")
	await _at(Routes.MORNING)
	_check(_caption("Outcome") == tr("PERFECT NIGHT") and _caption("XP").contains("100") and _caption("HP").contains("+1"), "perfect sheet shows evaluated rewards")
	var flavor := _node("Flavor") as Label
	_check(flavor.text == "ЗОЛОТОЙ ПИКСЕЛЬ ПОЛУЧЕН" and flavor.get_visible_line_count() == flavor.get_line_count() and flavor.size.y <= 50, "the whole Russian gold-pixel reward fits its board")
	await _snap("morning_perfect_ru")
	_press("Continue")
	await _at(Routes.MORNING_CHAT)
	_check(morning_context == {"outcome": "PERFECT", "hpDelta": 1, "xp": 100} and morning_locale == "ru", "greeting uses evaluated context and locale")
	_check(_caption("Slot1") == tr("Try again"), "morning greeting error has retry")
	_press("Slot1")
	await _frames(3)
	_check(_words() == "Доброе утро!" and (_node("Answer") as LineEdit).placeholder_text == tr("Write your answer..."), "morning reply and inline input")
	(_node("Answer") as LineEdit).text = "  Спасибо  "
	(_node("Answer") as LineEdit).text_submitted.emit("  Спасибо  ")
	await _frames(3)
	_check(submitted.back() == {"role": "user", "text": "Спасибо"}, "morning sends trimmed player answer")
	_press("Slot1")
	await _at(Routes.START_HOME)
	_check(game.history.size() == initial_records + 1 and not router.can_go_back() and _node("JourneyStage") == null, "chat dismisses to idle home without another turn")

func _test_other_outcomes() -> void:
	for entry: Array in [[720, 1140, "GOOD", 60], [780, 1140, "BAD", 25], [840, 1060, "TERRIBLE", 0], [1140, 660, "MISSED", 0]]:
		game.check_in("bed", entry[0]); game.check_in("wake", entry[1]); game.wake_now()
		_open(Routes.MORNING)
		await _at(Routes.MORNING)
		_check(game.last_evaluation.outcome == entry[2] and _caption("Outcome") == tr(String(entry[2]) + " NIGHT"), "localized sheet for " + String(entry[2]))
		if entry[2] != "MISSED":
			_check(_caption("XP").contains(str(entry[3])), "earned XP for " + String(entry[2]))
		var flavor := _node("Flavor") as Label
		var available_height := 44 if entry[2] == "MISSED" else 50
		_check(flavor.get_visible_line_count() == flavor.get_line_count() and flavor.size.y <= available_height, "all flavor lines fit for " + String(entry[2]))
	_press("Continue")
	await _at(Routes.START_HOME)
	for _night in 7:
		if game.pending_chest: break
		game.check_in("bed", 660); game.check_in("wake", 1140); game.wake_now()
	_open(Routes.MORNING)
	await _at(Routes.MORNING)
	_check(game.pending_chest, "level-up earned a real chest")
	_press("Continue")
	if ResourceLoader.exists(Routes.scene_path(Routes.CHEST)):
		await _at(Routes.CHEST)
	else:
		await _at(Routes.MORNING_CHAT)
		_check(game.pending_chest, "missing chest scene leaves the claim intact")
		_press("Skip")
		await _at(Routes.START_HOME)
	_open(Routes.START_HOME)
	await _at(Routes.START_HOME)
	game.reset()
	_check(_node("SetWindow") != null and (_node("Sky") as DayNightBackground).follow_clock, "home reacts to loss of hero with the clock sky")
	_open(Routes.MORNING)
	await _at(Routes.MORNING)
	_press("Continue")
	await _at(Routes.START_HOME)
	_press("SetWindow")
	await _at(Routes.ONBOARDING)
	_open(Routes.HERO_CEREMONY)
	await _at(Routes.HERO_CEREMONY)
	_press("Back")
	await _at(Routes.TAVERN_ORACLE)
	_press("Skip")
	await _at(Routes.ONBOARDING)

func _inspect_first_asleep_frame(_path: String, _params: Dictionary) -> void:
	var journey := _node("JourneyStage") as JourneyStage
	_check(journey != null and journey.modulate.a == 1 and not _node("StartScreen").visible, "restored home has no awake first frame")

func _oracle_reply(turns: Array, tag: String) -> Dictionary:
	oracle_attempts += 1
	submitted = turns.duplicate(true)
	await process_frame
	_check(tag == "zh-Hans", "oracle receives canonical locale")
	if oracle_attempts == 1: return {"ok": false, "status": 503}
	var reply := {"message": "几点下班？", "suggestions": ["晚班", "早班", "第三"], "recommendation": null}
	if not turns.is_empty():
		reply = {"message": "休息吧。", "suggestions": [], "recommendation": WINDOW.merged({"reason": "早上七点起床。"})}
	return {"ok": true, "status": 200, "locale": tag, "reply": reply}

func _morning_reply(turns: Array, context: Dictionary, tag: String) -> Dictionary:
	morning_attempts += 1
	morning_context = context.duplicate(); morning_locale = tag; submitted = turns.duplicate(true)
	await process_frame
	if morning_attempts == 1: return {"ok": false, "status": 503}
	return {"ok": true, "status": 200, "locale": tag, "reply": {"message": "Доброе утро!", "suggestions": []}}

func _node(id: String) -> Control:
	return current_scene.find_child(id, true, false) as Control

func _caption(id: String) -> String:
	var node := _node(id)
	if node is Label: return (node as Label).text
	if node != null:
		var label := node.find_child("Caption", true, false) as Label
		if label != null: return label.text
		if node is Button: return (node as Button).text
	return ""

func _words() -> String:
	return (_node("Speech") as TypewriterLabel).full_text()

func _press(id: String) -> void:
	var node := _node(id)
	_check(node != null and node.is_visible_in_tree(), "visible action " + id)
	if node == null: return
	var point := node.get_global_rect().get_center()
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		root.push_input(event, true)

func _boot() -> void:
	var boot := (load(BOOT) as PackedScene).instantiate()
	root.add_child(boot)
	current_scene = boot

func _open(route: StringName, params: Dictionary = {}) -> void:
	router.go_to(Routes.scene_path(route), params)

func _at(route: StringName) -> bool:
	var until := Time.get_ticks_msec() + 7000
	while router.is_transitioning() and Time.get_ticks_msec() < until:
		await process_frame
	var arrived := current_scene != null and current_scene.scene_file_path == Routes.scene_path(route) and not router.is_transitioning()
	_check(arrived, "navigation to " + String(route))
	return arrived

func _language(tag: String) -> void:
	# Exercise the real service + notification without writing a personal locale.cfg.
	locale._apply(tag, true)

func _frames(count: int) -> void:
	for i in count: await process_frame

func _at_clock(hour: int, minute: int, days: int = 0) -> int:
	return (1733184000 + days * 86400 + hour * 3600 + minute * 60 - int(Time.get_time_zone_from_system().bias) * 60) * 1000

func _snap(id: String) -> void:
	if not capture: return
	await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	_check(img != null and img.get_size() == Vector2i(360, 640), "screenshot size " + id)
	if img == null: return
	_check(img.save_png(preview.path_join(id + ".png")) == OK, "write " + id)
	if id == "morning_perfect_ru":
		# A bare stretch of board, past the reward ink. Genuine wood may vary,
		# but a sharp stripe repeating every four screen pixels is not wood.
		for y: int in [317, 376]:
			var stripes := 0
			for x in range(294, 316):
				var color := img.get_pixel(x, y)
				if color == img.get_pixel(x + 4, y) and absi(color.r8 - img.get_pixel(x + 1, y).r8) > 12:
					stripes += 1
			_check(stripes < 4, "no repeated four-pixel comb across reward row at %d" % y)

func _check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", what)

func _finish() -> void:
	var audio := root.get_node("AudioService") as AudioService
	audio.set_sound_enabled(false)
	# The dummy mixer still drains on wall time, even under --fixed-fps.
	var drained := Time.get_ticks_msec() + 300
	while Time.get_ticks_msec() < drained: await process_frame
	if not resume_run:
		for file: String in DirAccess.get_files_at(sandbox): DirAccess.remove_absolute(sandbox.path_join(file))
		DirAccess.remove_absolute(sandbox)
	print("screens_batch_a_smoke: %s (%d checks, %d failures)" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)
