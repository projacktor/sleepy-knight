extends SceneTree
## Run with -- <ru|en|zh-Hans> [capture]. See README.md for isolation and Xvfb.

const SELF := "res://scenes/dev/full_flow_smoke.gd"
const BOOT := "res://scenes/main.tscn"
const GAME := preload("res://state/game_state.gd")
const LOCALE := preload("res://state/locale.gd")
const MOCK := preload("res://scenes/dev/screens_batch_c2_smoke.gd").MockBridge
const CLOCK := preload("res://core/time.gd")
const LANGUAGES := {"ru": 1, "en": 2, "zh-Hans": 3}
const SCREEN := Rect2(0, 0, 360, 640)
const WINDOW := {"bedMin": 690, "wakeMin": 1140}
const GOOD_BED := 730
const GOOD_WAKE := 1100
const ARTIFACT := "warm_blanket"
const LOOT_SEED := 47

var _game: GAME
var _locale: LOCALE
var _router: SceneRouterNode
var _sync: NativeSyncNode
var _bridge := MOCK.new()
var _sandbox: String
var _tag: String
var _capture: bool
var _resume: bool
var _now: int
var _checks: int
var _failures: int
var _morning_context: Dictionary
var _morning_tag: String
var _visited: Array[String] = []


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or not LANGUAGES.has(args[0]):
		printerr("Usage: -- <ru|en|zh-Hans> [capture]")
		quit(1)
		return
	_tag = args[0]
	_capture = args.has("capture")
	_resume = args.size() >= 5 and args[1] == "resume"
	_sandbox = args[2] if _resume else OS.get_cache_dir().path_join(
		"full-flow-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if _resume:
		_checks = int(args[3])
		_failures = int(args[4])
		_bridge.pending_deep_link = "eightbitsleep://settings"
	if DirAccess.make_dir_recursive_absolute(_sandbox) != OK:
		printerr("Cannot create isolated save directory: ", _sandbox)
		quit(1)
		return
	root.child_entered_tree.connect(_configure_node)
	_run.call_deferred()


func _configure_node(node: Node) -> void:
	match node.name:
		&"SaveService", &"SecureStore":
			node.set("base_path", _sandbox)
		&"NativeSync":
			var sync := node as NativeSyncNode
			sync.settings_path = _sandbox.path_join("settings.cfg")
			sync.set_bridge(_bridge)
		&"AudioService":
			node.set("_settings_path", _sandbox.path_join("settings.cfg"))
	match node.scene_file_path:
		Routes.SCENES[Routes.TAVERN_ORACLE]:
			node.call("set_transport", _oracle_reply)
		Routes.SCENES[Routes.MORNING_CHAT]:
			node.call("set_transport", _morning_reply)
		Routes.SCENES[Routes.MOSAIC]:
			node.set("share_dir", _sandbox)


func _run() -> void:
	root.size = Vector2i(SCREEN.size)
	_game = root.get_node("GameState") as GAME
	_locale = root.get_node("Locale") as LOCALE
	_router = root.get_node("SceneRouter") as SceneRouterNode
	_sync = root.get_node("NativeSync") as NativeSyncNode
	_locale.set_language(LANGUAGES[_tag])
	_game.clock = func() -> int: return _now
	_router.scene_changed.connect(func(path: String, _params: Dictionary) -> void: _visited.append(path))
	create_timer(120.0).timeout.connect(func() -> void:
		_check(false, "overall flow timed out at " + _router.current_path())
		_finish())
	_check(not _sync.alarm_enabled(), "alarm defaults to off")
	if _resume:
		_check(_game.is_hydrated and _game.asleep and _game.pending_bed_time == GOOD_BED
			and _game.pending_wake_time == null and _game.history.is_empty()
			and _game.state.meta.lastCheckInAtMs == _stamp(0, GOOD_BED),
			"new process restores the persisted unfinished night")
		_boot()
		await _after_restart()
		_finish()
		return
	_check(_game.is_hydrated and _game.hero == null and not _game.state.game.onboardingDone,
		"fresh save has no hero")
	_boot()
	if await _new_player():
		_restart()
	else:
		_finish()


func _boot() -> void:
	var main := (load(BOOT) as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main


func _new_player() -> bool:
	if not await _at(Routes.TAVERN_ORACLE): return false
	await _step("01_oracle")
	await _press("Slot1")
	await _press("Slot1")
	await _press("Slot2") # Adjust the suggested window via manual onboarding.
	if not await _at(Routes.ONBOARDING): return false
	_check(_game.hero == null and _game.window == null, "Oracle consultation alone grants no hero")
	await _step("02_onboarding")
	await _press("Confirm")
	if not await _at(Routes.LUMA_TUTORIAL): return false
	_check(_game.state.game.onboardingDone and _game.window == WINDOW
		and _game.hero.type == "rogue", "onboarding persists the selected window and hero")
	for index: int in range(3):
		_check((current_scene as LumaTutorial).current_step() == index, "tutorial page %d" % index)
		await _step("03_tutorial_%d" % (index + 1))
		await _press("NextButton")
	if not await _at(Routes.START_HOME): return false
	_progress(7, 0, 1, 0, false, 0)
	_check(not _router.can_go_back(), "tutorial clears onboarding history")
	await _step("04_home")
	_now = _stamp(0, GOOD_BED)
	await _press("SleepPlaque")
	await create_timer(0.6).timeout
	_check(_game.asleep and _game.pending_bed_time == GOOD_BED, "Home check-in starts the night")
	await _step("05_bedtime")
	return true


func _restart() -> void:
	var args := PackedStringArray(["--path", ProjectSettings.globalize_path("res://"),
		"--max-fps", "90", "--script", SELF, "--", _tag, "resume", _sandbox,
		str(_checks), str(_failures)])
	if _capture:
		args.insert(0, "--audio-driver")
		args.insert(1, "Dummy")
		args.append("capture")
	else:
		args.insert(0, "--headless")
	var output: Array = []
	var status := OS.execute(OS.get_executable_path(), args, output, true)
	print("".join(output).strip_edges())
	if status != 0:
		printerr("full_flow_smoke: cold-start process exited with status ", status)
	_cleanup()
	quit(0 if status == 0 else 1)


func _after_restart() -> void:
	if not await _at(Routes.SETTINGS): return
	_check(_bridge.count("consume_pending_deep_link") == 1
		and _bridge.pending_deep_link.is_empty(), "cold startup consumes Settings link once")
	_check(_visited == [Routes.scene_path(Routes.START_HOME), Routes.scene_path(Routes.SETTINGS)],
		"cold link runs after the main scene selects Home")
	_check(_game.asleep and _game.pending_bed_time == GOOD_BED, "cold link preserves bedtime")
	_progress(7, 0, 1, 0, false, 0)
	await _step("06_cold_settings_link")
	_link("home")
	if not await _at(Routes.START_HOME): return
	var journey := _find("JourneyStage") as JourneyStage
	_check(journey != null and journey.visible and journey.modulate.a == 1.0,
		"cold-start Home mounts the sleeping Journey directly")
	await _step("07_restored_night")
	_now = _stamp(0, GOOD_WAKE)
	await _press("Wake")
	if not await _at(Routes.MORNING): return
	_progress(7, 60, 1, 1, false, 1)
	_check(not _game.asleep and _game.last_evaluation == {
		"bedTime": GOOD_BED, "wakeTime": GOOD_WAKE, "score": 60.0, "outcome": "GOOD",
		"hpDelta": 0, "xp": 60, "pixel": "GRAY"}, "wake evaluates the restored marks")
	await _step("08_good_morning")
	if not await _morning_to_home("09_good_chat", "GOOD", 0, 60): return
	if not await _chest_flow(): return
	if not await _inventory_and_mosaic(): return
	if not await _settings_flow(): return
	if not await _death_flow(): return
	await _native_flow()


func _chest_flow() -> bool:
	# Finish the seven GOOD nights from the Jest 60-point fixture, then earn
	# three PERFECT nights. The final wake crosses 700 XP with a streak of 3.
	for day: int in range(1, 6):
		var evaluation := _night(day, GOOD_BED, GOOD_WAKE)
		_check(evaluation.get("outcome") == "GOOD", "GOOD night %d" % (day + 1))
		_progress(7, 60 * (day + 1), 1, (day + 1) % 7, false, day + 1)
	if not await _player_night(6, GOOD_BED, GOOD_WAKE, Routes.MORNING): return false
	_progress(7, 420, 1, 0, false, 7)
	_check(_game.last_evaluation.outcome == "GOOD", "seventh night is GOOD")
	await _step("09_seventh_good")
	_check(_game.open_chest() == null and _game.inventory.is_empty() and _game.cosmetics.is_empty(),
		"seven GOOD nights leave the chest unclaimable")
	await _press("Continue")
	if not await _at(Routes.MORNING_CHAT): return false
	await _press("Slot1")
	if not await _at(Routes.START_HOME): return false
	for day: int in range(7, 9):
		_night(day, WINDOW.bedMin, WINDOW.wakeMin)
		_progress(7, 420 + 100 * (day - 6), 1, day - 6, false, day + 1)
	if not await _player_night(9, WINDOW.bedMin, WINDOW.wakeMin, Routes.MORNING): return false
	_progress(7, 720, 2, 3, true, 10)
	_check(_game.last_evaluation.outcome == "PERFECT", "level-up came from the evaluated wake")
	await _step("10_level_up")
	await _press("Continue")
	if not await _at(Routes.CHEST): return false
	await _step("11_chest")
	# Chest uses GameState's real two-roll loot path. Seed immediately before
	# opening to grant the same rare, equippable item in every run.
	seed(LOOT_SEED)
	await _press("StageHit")
	if not await _until(func() -> bool: return not _game.pending_chest, "chest claim"): return false
	_check(_game.inventory == [ARTIFACT] and _game.cosmetics.is_empty(), "one rare artifact granted")
	await create_timer(0.37).timeout
	await _step("12_chest_loot")
	await _press("TakeButton")
	if not await _at(Routes.MORNING): return false
	_progress(7, 720, 2, 3, false, 10)
	return await _morning_to_home("13_level_up_chat", "PERFECT", 1, 100)


func _morning_to_home(step: String, outcome: String, hp_delta: int, xp: int) -> bool:
	await _press("Continue")
	if not await _at(Routes.MORNING_CHAT): return false
	_check(_morning_context == {"outcome": outcome, "hpDelta": hp_delta, "xp": xp}
		and _morning_tag == _tag, "morning transport receives evaluation and canonical locale")
	await _step(step)
	var before := _game.state
	await _press("Slot1")
	if not await _at(Routes.START_HOME): return false
	_check(_game.state == before and not _router.can_go_back(), "chat returns home without another turn")
	return true


func _inventory_and_mosaic() -> bool:
	await _press("BagPlaque")
	if not await _at(Routes.INVENTORY): return false
	await _press("Slots/Slot_utilities/SlotFrame/HitArea")
	_check(_game.inventory == [ARTIFACT] and current_scene.call("get_item_row_ids").has(ARTIFACT),
		"the awarded artifact has an inventory row")
	await _press("Item_" + ARTIFACT)
	_check(_game.slots.utilities == ARTIFACT and _game.inventory == [ARTIFACT], "equip preserves ownership")
	await _step("14_inventory")
	await _press("Item_" + ARTIFACT)
	_check(_game.slots.utilities == null and _game.inventory == [ARTIFACT], "unequip preserves ownership")
	await _press("BackButton")
	if not await _at(Routes.START_HOME): return false
	await _press("MosaicPlaque")
	if not await _at(Routes.MOSAIC): return false
	await _step("15_mosaic")
	var before := _game.state
	await _press("ShareButton")
	var path := _sandbox.path_join("mosaic.png")
	var image := Image.load_from_file(path) if FileAccess.file_exists(path) else null
	_check(image != null and image.get_width() > 0 and image.get_height() > 0,
		"share card is written as PNG")
	if _capture and image != null:
		_check(_has_art(image), "share card includes rendered mosaic art")
	_check(_bridge.count("share_image") == 1 and _bridge.last_argument("share_image") == path
		and _game.state == before, "one image share intent reaches the app bridge")
	await _press("BackButton")
	return await _at(Routes.START_HOME)


func _settings_flow() -> bool:
	await _press("SettingsPlaque")
	if not await _at(Routes.SETTINGS): return false
	var audio := root.get_node("AudioService") as AudioService
	var sound_before := audio.is_sound_enabled()
	var notifications_before := _sync.notifications_enabled()
	await _press("SoundRow")
	await _press("NotificationsRow")
	_check(audio.is_sound_enabled() != sound_before
		and _sync.notifications_enabled() != notifications_before, "Settings applies both toggles")
	_check(_bridge.count("cancel_notifications") > 0, "notification toggle reaches the bridge")
	await _press("LanguageRow")
	await _step("16_settings", true)
	await _press("LanguageRow")
	await _press("ChangeRow")
	if not await _at(Routes.ONBOARDING): return false
	await _step("17_change_window")
	var bed := _find("BedWheel") as WheelPicker
	_check(bed.get_value() == WINDOW.bedMin, "window editor loads the saved bedtime")
	bed.set_value(675)
	bed.value_changed.emit(675)
	_now = _stamp(10, 675)
	await _press("Confirm")
	if not await _at(Routes.START_HOME): return false
	_check(_game.window == {"bedMin": 675, "wakeMin": 1140}
		and _game.state.meta.windowChangedAt == CLOCK.iso_stamp(_now),
		"Settings commits a new sleep window")
	_progress(7, 0, 1, 0, false, 10)
	return true


func _death_flow() -> bool:
	if not await _die(11): return false
	await _step("18_death")
	var hero_before: Dictionary = _game.hero
	await _press("TetherButton")
	if not await _at(Routes.RESURRECTION): return false
	await _step("19_soul_tether")
	if not await _play_tether([true, true, false]): return false
	_check(_game.hp == 3 and _game.hero == hero_before
		and _game.state.game.lastResurrectionAt == CLOCK.iso_stamp(_now),
		"two hits revive the same hero at 3 HP")
	await _step("20_tether_won")
	_tap(_find("PlateLabel").get_global_rect().get_center())
	if not await _at(Routes.START_HOME) or not await _die(20): return false
	var before_loss := _game.state
	await _press("TetherButton")
	if not await _at(Routes.RESURRECTION): return false
	if not await _play_tether([true, false, false]): return false
	await _step("21_tether_lost")
	# try_resurrect(false) would clear hero; the result must keep the entire save.
	_check(_game.state == before_loss and _game.hero != null and _game.hp == 0,
		"one hit leaves the dead hero intact on the result screen")
	_tap(_find("PlateLabel").get_global_rect().get_center())
	if not await _at(Routes.HERO_CEREMONY): return false
	_new_hero(before_loss.game.nights.size())
	_check(_game.inventory.is_empty(), "new hero applies the one-artifact death penalty")
	await _step("22_new_hero")
	await _press("Continue")
	if not await _at(Routes.START_HOME) or not await _die(24): return false
	var night_count := _game.history.size()
	await _press("LetGoButton")
	if not await _at(Routes.HERO_CEREMONY): return false
	_new_hero(night_count)
	await _step("23_let_go")
	await _press("Continue")
	return await _at(Routes.START_HOME)


func _die(day: int) -> bool:
	var bed: int = _game.window.bedMin
	while _game.hp > 2:
		var hp := _game.hp
		var evaluation := _night(day, bed, 900)
		if not _check(evaluation.get("outcome") == "TERRIBLE" and _game.hp == hp - 2,
			"TERRIBLE night takes 2 HP"):
			return false
		day += 1
	var before := _game.history.size()
	if not await _player_night(day, bed, 900, Routes.DEATH): return false
	_progress(0, 0, 1, 0, false, before + 1)
	_check(not _game.inventory.has("phoenix_feather") and _game.hero != null,
		"death keeps the hero and has no feather to bypass Soul Tether")
	return true


func _play_tether(hits: Array[bool]) -> bool:
	var tether := current_scene as ResurrectionScreen
	var widths := [25.0, 18.0, 12.0]
	for round_index: int in range(hits.size()):
		if not await _until(tether.is_ready_for_tap, "Soul Tether round %d" % round_index): return false
		_check(tether.round_index == round_index and tether.zone.widthPct == widths[round_index],
			"Soul Tether round width %d" % round_index)
		var center: float = tether.zone.startPct + tether.zone.widthPct / 2.0
		var miss := 0.0 if tether.zone.startPct > 0.0 else 1.0
		tether.force_zone_and_cursor_for_test(tether.zone, center / 100.0 if hits[round_index] else miss)
		_tap(SCREEN.get_center())
	_check(tether.results == hits and tether.phase == (&"won" if hits.count(true) >= 2 else &"lost"),
		"three-tap Soul Tether verdict")
	return true


func _new_hero(nights: int) -> void:
	_progress(7, 0, 1, 0, false, nights)
	_check(_game.hero != null and _game.window == {"bedMin": 675, "wakeMin": 1140},
		"new hero keeps the sleep window")


func _native_flow() -> void:
	var before := _game.state
	for entry: Array in [["morning", Routes.MORNING], ["settings", Routes.SETTINGS],
		["evening", Routes.START_HOME], ["home", Routes.START_HOME]]:
		_link(entry[0])
		if not await _at(entry[1]): return
		_check(_game.state == before and not _game.asleep, "warm link preserves save: " + entry[0])
		await _step("24_warm_" + entry[0])
	_now = _stamp(29, 675)
	await _press("SleepPlaque")
	var tap_time := _stamp(29, 1140)
	_now = tap_time + 2 * CLOCK.DAY_MS
	var tap := {"uniqueId": "wake-29", "action": "wake", "atMin": 1140, "tapTimestamp": tap_time}
	_bridge.actions = [tap]
	var nights := _game.history.size()
	_sync.on_foreground()
	_check(not _game.asleep and _bridge.acked == ["wake-29"]
		and _game.history.size() == nights + 1 and _game.history.back().date == CLOCK.today_date(tap_time)
		and _game.state.meta.lastCheckInAtMs == tap_time, "deferred wake uses tap time as now")
	_progress(7, 100, 1, 1, false, nights + 1)
	var after := _game.state
	# Mock leaves the tap in the queue, as with redelivery after a lost ack.
	_sync.on_foreground()
	_check(_game.state == after and _bridge.count("ack_widget_actions") == 2,
		"redelivery acknowledges the same receipt without a second wake")
	var scheduled := _bridge.calls.any(func(call: Dictionary) -> bool:
		return call.method == "sync_alarm" and JSON.parse_string(call.argument).enabled)
	_check(not _sync.alarm_enabled() and not scheduled and _sync.next_alarm_at_ms() == 0,
		"alarm stays off through the whole flow")
	await create_timer(0.6).timeout
	await _step("25_widget_wake")


func _link(host: String) -> void:
	_bridge.deep_link_received.emit({"uri": "eightbitsleep://" + host})


func _night(day: int, bed: int, wake: int) -> Dictionary:
	_check(_game.check_in("bed", bed, _stamp(day, bed)), "record setup bedtime")
	return _game.wake_now(_stamp(day, wake))


func _player_night(day: int, bed: int, wake: int, route: StringName) -> bool:
	_now = _stamp(day, bed)
	await _press("SleepPlaque")
	_check(_game.pending_bed_time == bed, "Home begins night %d" % day)
	await create_timer(0.6).timeout
	_now = _stamp(day, wake)
	await _press("Wake")
	return await _at(route)


func _stamp(day: int, night_min: int) -> int:
	var offset: int = Time.get_time_zone_from_system().bias
	return (1733184000 + day * 86400 + (720 + night_min - offset) * 60) * 1000


func _progress(hp: int, xp: int, level: int, streak: int, chest: bool, nights: int) -> void:
	_check(_game.hp == hp and _game.xp == xp and _game.level == level
		and _game.state.game.perfectWeekStreak == streak and _game.pending_chest == chest
		and _game.history.size() == nights,
		"HP/XP/level/streak/chest/history = %s (got %s)" % [
			[hp, xp, level, streak, chest, nights],
			[_game.hp, _game.xp, _game.level, _game.state.game.perfectWeekStreak,
				_game.pending_chest, _game.history.size()]])


func _oracle_reply(turns: Array, tag: String) -> Dictionary:
	var message: String = {"ru": "Когда вы заканчиваете работу?", "en": "When do you finish work?",
		"zh-Hans": "几点下班？"}[tag]
	var answer: String = {"ru": "Вечером", "en": "In the evening", "zh-Hans": "晚班"}[tag]
	var reply := {"message": message, "suggestions": [answer]}
	if not turns.is_empty():
		_check(turns.back() == {"role": "user", "text": answer}, "Oracle receives selected reply")
		reply.recommendation = WINDOW
		reply.suggestions = []
	return {"ok": true, "locale": tag, "reply": reply}


func _morning_reply(_turns: Array, context: Dictionary, tag: String) -> Dictionary:
	_morning_context = context.duplicate()
	_morning_tag = tag
	var message: String = {"ru": "Доброе утро!", "en": "Good morning!", "zh-Hans": "早上好！"}[tag]
	return {"ok": true, "locale": tag, "reply": {"message": message, "suggestions": []}}


func _at(route: StringName) -> bool:
	var path := Routes.scene_path(route)
	return await _until(func() -> bool:
		return not _router.is_transitioning() and _router.current_path() == path,
		"arrived at " + String(route))


func _until(condition: Callable, label: String) -> bool:
	var deadline := Time.get_ticks_msec() + 7000
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	await _settle()
	return _check(condition.call(), label + " (current: " + _router.current_path() + ")")


func _settle() -> void:
	for index: int in range(3):
		await process_frame


func _find(id: String) -> Control:
	if id.contains("/"):
		var first := current_scene.find_child(id.get_slice("/", 0), true, false)
		return first.get_node_or_null(id.substr(id.find("/") + 1)) as Control if first != null else null
	return current_scene.find_child(id, true, false) as Control


func _press(id: String) -> void:
	await _settle()
	var button := _find(id)
	if not _check(button != null and button.is_visible_in_tree(), "visible action " + id): return
	var parent := button.get_parent()
	while parent != current_scene:
		if parent is ScrollContainer:
			(parent as ScrollContainer).ensure_control_visible(button)
			await _settle()
		parent = parent.get_parent()
	_tap(button.get_global_rect().get_center())
	await _settle()


func _tap(point: Vector2) -> void:
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		root.push_input(event, true)


func _step(id: String, via_picker: bool = false) -> void:
	var screen := current_scene
	var fingerprints: Dictionary = {}
	for tag: String in ["ru", "en", "zh-Hans", "ru", _tag]:
		if via_picker:
			await _press("LanguageOption%d" % LANGUAGES[tag])
		else:
			_locale.set_language(LANGUAGES[tag])
		for label: Node in screen.find_children("*", "Label", true, false):
			if label is TypewriterLabel and label.is_visible_in_tree():
				label.finish_reveal()
		await _settle()
		_check(current_scene == screen and _locale.get_locale() == tag, id + " stays mounted in " + tag)
		var text: Array[String] = []
		_inspect(screen, id + "/" + tag, text)
		if screen is ResurrectionScreen and screen.phase != ResurrectionScreen.PHASE_PLAYING:
			var msgid := "The tether holds. The hero returns." if screen.phase == ResurrectionScreen.PHASE_WON \
				else "The tether breaks."
			_check((_find("HintLabel") as Label).text == TranslationServer.translate(msgid),
				id + " refreshes the verdict in " + tag)
		if fingerprints.has(tag):
			_check(text == fingerprints[tag], id + " restores visible text in " + tag)
		fingerprints[tag] = text
	_check(fingerprints.ru != fingerprints.en and fingerprints.en != fingerprints["zh-Hans"]
		and fingerprints.ru != fingerprints["zh-Hans"], id + " renders different text in all three locales")
	if _capture:
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		var directory := OS.get_environment("HOME").path_join(
			".cache/opencode-scratch/full_flow_preview").path_join(_tag)
		_check(DirAccess.make_dir_recursive_absolute(directory) == OK, "create preview folder")
		_check(image != null and image.get_size() == Vector2i(SCREEN.size) and _has_art(image)
			and image.save_png(directory.path_join(id + ".png")) == OK, "capture " + id)


func _inspect(node: Node, context: String, text: Array[String]) -> void:
	if node is CanvasItem and not node.is_visible_in_tree(): return
	if node is Control:
		var control := node as Control
		var rect := control.get_global_rect()
		var exposed := rect
		var parent := node.get_parent()
		while parent != root:
			if parent is Control and parent.clip_contents:
				exposed = exposed.intersection(parent.get_global_rect())
			parent = parent.get_parent()
		if exposed.has_area() and control is Label:
			var label := control as Label
			var value := _display_text(label, label.text)
			if not value.is_empty():
				text.append(value)
				var lines := label.get_line_count()
				var visible_lines := label.get_visible_line_count()
				_check(visible_lines == lines,
					"%s %s shows all label lines (%d/%d)" % [
						context, label.name, visible_lines, lines])
				_check_cjk(label.get_theme_font(&"font"), value, context, label.name)
		if exposed.has_area() and control is BaseButton:
			_check(SCREEN.grow(0.5).encloses(exposed),
				"%s %s stays on screen (%s)" % [context, control.name, exposed])
			if control is Button and not control.text.is_empty():
				var value := _display_text(control, control.text)
				text.append(value)
				_check_cjk(control.get_theme_font(&"font"), value, context, control.name)
			parent = control.get_parent()
			while parent != root:
				if parent is Panel or parent is PanelContainer or parent is SettingsDrawer:
					_check(parent.get_global_rect().grow(0.5).encloses(rect),
						"%s %s stays inside %s" % [context, control.name, parent.name])
				parent = parent.get_parent()
	for child: Node in node.get_children():
		_inspect(child, context, text)


func _display_text(control: Control, value: String) -> String:
	return control.tr(value) if control.can_auto_translate() else value


func _check_cjk(font: Font, value: String, context: String, node_name: StringName) -> void:
	var fallback: Font
	for face: Font in font.fallbacks:
		if face.resource_path.ends_with("proportional-zh_hans.ttf"):
			fallback = face
			break
	for index: int in value.length():
		var code := value.unicode_at(index)
		if code >= 0x3400 and code <= 0x9fff:
			_check(fallback != null and fallback.has_char(code) and font.has_char(code),
				"%s %s renders %s with the CJK fallback" % [context, node_name, value[index]])


func _has_art(image: Image) -> bool:
	var colors: Dictionary = {}
	for y: int in range(0, image.get_height(), 8):
		for x: int in range(0, image.get_width(), 8):
			colors[image.get_pixel(x, y).to_rgba32()] = true
			if colors.size() >= 24: return true
	return false


func _check(condition: bool, message: String) -> bool:
	_checks += 1
	if not condition:
		_failures += 1
		printerr("FAIL: ", message)
	return condition


func _cleanup() -> void:
	for file: String in DirAccess.get_files_at(_sandbox):
		DirAccess.remove_absolute(_sandbox.path_join(file))
	DirAccess.remove_absolute(_sandbox)


func _finish() -> void:
	print("full_flow_smoke: %d checks, %d failures" % [_checks, _failures])
	if not _resume: _cleanup()
	quit(0 if _failures == 0 else 1)
