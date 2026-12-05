extends SceneTree
## Headless smoke test for `screens-batch-c2`: the NativeSync coordinator plus the
## Settings, Sleep plan and Guide screens.
##
## Nothing here touches a real account, a real Dot device or the user directory:
## `SaveService` / `SecureStore` are re-pointed at a throw-away cache folder, Mi
## Fitness and the sleep plan go through a localhost `Loopback` server with random
## dummy tokens, and the Kotlin plugin is replaced by a recording mock bridge.
##
## Headless:
##   ~/.local/bin/godot --headless --path godot --script res://scenes/dev/screens_batch_c2_smoke.gd
##
## With visual proof (needs a real renderer, e.g. Xvfb):
##   DISPLAY=:97 LIBGL_ALWAYS_SOFTWARE=1 ~/.local/bin/godot --path godot \
##     --resolution 360x640 --fixed-fps 60 --script res://scenes/dev/screens_batch_c2_smoke.gd \
##     -- capture [absolute_output_dir]
## Writes settings_ru.png, settings_mifit_zh_Hans.png, sleep_plan_ru.png and
## guide_ru.png and fails if any frame is blank. The PNGs are throw-away proof and
## are never committed.

const Loopback := preload("res://services/tests/loopback.gd")
const Clock := preload("res://core/time.gd")
const LOGIN := "/api/mifit/login"
const VERIFY := "/api/mifit/verify-email"
const SETTINGS_SCENE := "res://scenes/settings/Settings.tscn"
const SLEEP_PLAN_SCENE := "res://scenes/sleep_plan/SleepPlan.tscn"
const GUIDE_SCENE := "res://scenes/guide/Guide.tscn"
const BED_MIN := 690
const WAKE_MIN := 1140
const LOCALES := ["en", "ru", "zh-Hans"]
const PICKER_INDEX := {"en": 2, "ru": 1, "zh-Hans": 3}

var _checks: int = 0
var _failures: int = 0
var _sandbox: String = ""
var _capture_dir: String = ""
var _deep_links: Array[String] = []


func _init() -> void:
	_sandbox = OS.get_cache_dir().path_join(
		"opencode-scratch/screens-batch-c2-smoke/run-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	)
	if DirAccess.make_dir_recursive_absolute(_sandbox) != OK:
		printerr("screens_batch_c2_smoke: cannot create sandbox ", _sandbox)
		quit(1)
		return
	get_root().child_entered_tree.connect(_isolate)
	_run.call_deferred()


func _isolate(node: Node) -> void:
	if node.name in [&"SaveService", &"SecureStore"]:
		node.set("base_path", _sandbox)
	if node.name == &"AudioService":
		# The sound toggle writes [audio] into user://settings.cfg; without this the
		# suite would leave a real preference behind for the next launch.
		node.set("_settings_path", _sandbox.path_join("settings.cfg"))


func _run() -> void:
	await process_frame
	_read_capture_arg()
	var audio := get_root().get_node_or_null("AudioService") as AudioService
	if audio != null:
		audio.bind_game_state(null)
		audio.stop_music()
	await _test_native_sync()
	await _test_settings()
	await _test_sleep_plan()
	await _test_guide()
	await _capture_screens()
	await _test_app_links()
	_cleanup()
	if _failures == 0:
		print("screens_batch_c2_smoke: PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("screens_batch_c2_smoke: FAILED (%d/%d checks failed)" % [_failures, _checks])
		quit(1)


func _test_app_links() -> void:
	var router := get_root().get_node("SceneRouter")
	_check(ProjectSettings.has_setting("autoload/NativeSync"), "NativeSync is configured as an autoload")
	var sync := get_root().get_node("NativeSync")
	var bridge: Object = sync.get_bridge()
	var mock := MockBridge.new()
	sync.set_bridge(mock)
	var game := get_root().get_node("GameState")
	var before: Dictionary = game.state.duplicate(true)
	var hosts := {"home": Routes.START_HOME, "evening": Routes.START_HOME,
		"morning": Routes.MORNING, "settings": Routes.SETTINGS}
	for source: StringName in [Routes.START_HOME, Routes.SETTINGS]:
		for host: String in hosts:
			router.go_to(Routes.scene_path(source), {}, true)
			while router.is_transitioning():
				await process_frame
			mock.emit_signal(&"deep_link_received", {"uri": "eightbitsleep://" + host})
			while router.is_transitioning():
				await process_frame
			_check(router.current_path() == Routes.scene_path(hosts[host]), "%s link routes from %s" % [host, source])
	mock.pending_deep_link = "eightbitsleep://settings"
	_check(sync.consume_deep_link() == "eightbitsleep://settings", "app consumes cold link")
	_check(sync.consume_deep_link().is_empty(), "app consumes cold link only once")
	while router.is_transitioning():
		await process_frame
	_check(router.current_path() == Routes.scene_path(Routes.SETTINGS), "cold link reaches settings")
	_check(game.state == before, "links leave game state unchanged")
	sync.set_bridge(bridge)


func _read_capture_arg() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	if arguments.is_empty() or arguments[0] != "capture":
		return
	_capture_dir = arguments[1] if arguments.size() > 1 else OS.get_environment("HOME").path_join(
		".cache/opencode-scratch/screens_batch_c2_preview")
	_check(DirAccess.make_dir_recursive_absolute(_capture_dir) == OK, "capture directory can be created")


# ---------------------------------------------------------------------------------
# 1. NativeSync


func _test_native_sync() -> void:
	var mock := MockBridge.new()
	var sync: Node = NativeSyncNode.new(mock, _sandbox.path_join("sync.cfg"))
	get_root().add_child(sync)
	await process_frame
	var game := get_root().get_node("GameState")
	var locale_node := get_root().get_node("Locale")
	sync.deep_link_requested.connect(func(uri: String) -> void: _deep_links.append(uri))
	var stamp: int = int(Time.get_unix_time_from_system() * 1000.0) - 120000

	_check(bool(game.get("is_hydrated")), "GameState hydrated inside the sandbox")
	_check(not sync.alarm_enabled(), "alarm defaults to OFF")
	_check(sync.notifications_enabled(), "notifications default to ON")
	_check(int(sync.effective_alarm_wake_min()) == WAKE_MIN, "alarm follows 07:00 while no window is set")
	var cold_alarm: Dictionary = _json_of(mock, "sync_alarm")
	_check(bool(cold_alarm.get("enabled", true)) == false
		and int(cold_alarm.get("wakeMin", -1)) == WAKE_MIN, "cold sync keeps the native alarm off")
	_check(mock.count("cancel_notifications") == 1 and mock.last_json("sync_notifications").is_empty(),
		"reminders without a window cancel instead of schedule")
	var keys: Array = _json_of(mock, "update_widgets").keys()
	keys.sort()
	_check(keys == ["hasHero", "heroName", "heroType", "hp", "isSleeping", "level", "maxHp",
		"pendingBedTime", "streak"], "widget snapshot carries exactly the README keys")

	_check(game.complete_onboarding({"bedMin": BED_MIN, "wakeMin": WAKE_MIN}), "sleep window accepted")
	var snapshot: Dictionary = _json_of(mock, "update_widgets")
	_check(bool(snapshot.get("hasHero", false)) and snapshot.get("heroType") is String
		and int(snapshot.get("level", 0)) >= 1 and int(snapshot.get("maxHp", 0)) == 7
		and int(snapshot.get("hp", 0)) == 7, "widget snapshot reports the summoned hero")
	_check(not bool(snapshot.get("isSleeping", true)) and snapshot.get("pendingBedTime") == null,
		"widget snapshot says awake before check-in")
	var config: Dictionary = _json_of(mock, "sync_notifications")
	_check(int(config.get("bedMin", -1)) == BED_MIN and int(config.get("wakeMin", -1)) == WAKE_MIN
		and config.get("lastWakeDateUtc") is String, "reminder config mirrors the window")

	_check(game.check_in("bed", BED_MIN, stamp), "hero put to bed")
	snapshot = _json_of(mock, "update_widgets")
	_check(bool(snapshot.get("isSleeping", false)) and int(snapshot.get("pendingBedTime", -1)) == BED_MIN,
		"widget snapshot flips to sleeping with the check-in minute")
	_check(not game.wake_now(stamp + 60000).is_empty(), "night turn evaluated on wake")
	_check(String(NativeSyncNode.last_wake_date(game.history)) != "", "wake date available for the reminder config")

	mock.actions = [_tap("c2-sleep-1", "sleep", 700, stamp + 120000)]
	var drained: Dictionary = sync.drain_widget_actions()
	_check(int(drained.get("peeked", 0)) == 1 and int(drained.get("applied", 0)) == 1
		and bool(drained.get("acked", false)), "widget tap drained through GameState and acknowledged")
	_check(bool(game.get("asleep")), "drained tap marked the bed check-in")
	_check(mock.acked == ["c2-sleep-1"], "only the terminal tap id was acked")
	var replayed: Dictionary = sync.drain_widget_actions()
	_check(int(replayed.get("duplicate", 0)) == 1 and bool(game.get("asleep")),
		"a redelivered tap id is a duplicate, never a second turn")
	mock.actions = []
	game.wake_now(stamp + 180000)

	sync.set_notifications_enabled(false)
	_check(mock.count("cancel_notifications") >= 2, "disabling notifications cancels the pair")
	sync.set_notifications_enabled(true)
	_check(mock.count("sync_notifications") >= 2, "re-enabling reschedules with the window")

	sync.set_alarm_enabled(true)
	_check(sync.alarm_enabled() and bool(_json_of(mock, "sync_alarm").get("enabled", false)),
		"alarm opt-in reaches the plugin")
	_check(sync.set_alarm_wake_min(1200) and int(_json_of(mock, "sync_alarm").get("wakeMin", -1)) == 1200,
		"a custom wake minute is pushed to the alarm")
	_check(not sync.set_alarm_wake_min(-5), "an out-of-range wake minute is rejected")
	DirAccess.copy_absolute(_sandbox.path_join("sync.cfg"), _sandbox.path_join("sync-copy.cfg"))
	var restored: Node = NativeSyncNode.new(MockBridge.new(), _sandbox.path_join("sync-copy.cfg"))
	_check(bool(restored.alarm_enabled()) and int(restored.alarm_wake_min_choice()) == 1200
		and bool(restored.notifications_enabled()), "settings.cfg sections survive a restart")
	restored.free()
	sync.set_alarm_wake_min(-1)
	_check(int(sync.effective_alarm_wake_min()) == WAKE_MIN, "-1 hands the wake minute back to the window")
	_check(not sync.needs_exact_alarm_prompt(), "no exact-alarm prompt without the real plugin")
	sync.set_alarm_enabled(false)

	mock.pending_deep_link = "eightbitsleep://morning"
	_deep_links.clear()
	_check(sync.consume_deep_link() == "eightbitsleep://morning"
		and _deep_links == ["eightbitsleep://morning"], "cold-start deep link is consumed once")
	var sleeping: bool = bool(game.get("asleep"))
	mock.pending_deep_link = "eightbitsleep://settings"
	sync.consume_deep_link()
	_check(_deep_links.size() == 2 and bool(game.get("asleep")) == sleeping,
		"opening a deep link never marks a check-in")
	mock.pending_deep_link = "eightbitsleep://../../etc"
	_check(sync.consume_deep_link() == "" and _deep_links.size() == 2,
		"an unlisted deep link is dropped, not routed")
	mock.emit_signal(&"deep_link_received", {"uri": "eightbitsleep://evening"})
	_check(_deep_links.size() == 3, "a warm deep link arrives through the bridge signal")

	var original: int = int(locale_node.get_language())
	mock.calls.clear()
	locale_node.call("set_language", PICKER_INDEX["ru"])
	_check(String(locale_node.get_locale()) == "ru", "Locale applies Russian")
	_check(mock.last_argument("set_locale") == "ru", "locale change is forwarded to Android")
	locale_node.call("set_language", original)
	sync.free()
	_check(get_root().get_node_or_null("NativeSync") == NativeSyncNode.ensure_instance(), "the autoload is the shared coordinator")


# ---------------------------------------------------------------------------------
# 2. Settings


func _test_settings() -> void:
	var mock := MockBridge.new()
	var sync: Node = NativeSyncNode.new(mock, _sandbox.path_join("settings-screen.cfg"))
	get_root().add_child(sync)
	var game := get_root().get_node("GameState")
	var mifit := get_root().get_node("MifitState")
	var locale_node := get_root().get_node("Locale")
	var original: int = int(locale_node.get_language())
	var server := Loopback.new()
	get_root().add_child(server)
	_check(server.start(), "loopback API server listening")
	var api: Node = load("res://services/api_client.gd").new(_sandbox.path_join("api.cfg"))
	api.set_origin(server.origin)
	get_root().add_child(api)
	var eink: Node = get_root().get_node_or_null("EinkService")

	var screen: Node = (load(SETTINGS_SCENE) as PackedScene).instantiate()
	screen.set_services(sync, api, eink)
	get_root().add_child(screen)
	await process_frame
	_check(screen.get_child_count() >= 3, "Settings builds its chrome")
	for node_name: String in ["WindowRow", "LanguageRow", "SoundRow", "NotificationsRow", "AlarmRow",
		"MiFitRow", "EinkRow", "GuideRow", "ChangeRow", "ResetRow", "VersionFooter", "ResetModal"]:
		_check(screen.find_child(node_name, true, false) != null, "Settings node present: " + node_name)
	_check(_child(screen, "WindowRow").value_label().text == "23:30 - 07:00", "sleep window row prints the clock")

	# --- live language switching, no scene reload ---
	for tag: String in ["en", "ru", "zh-Hans"]:
		await _choose_language(screen, PICKER_INDEX[tag])
		_check(String(locale_node.get_locale()) == tag, "%s applied live" % tag)
		_check(String(mock.last_argument("set_locale")) == tag, "%s forwarded to Android widgets" % tag)
		# The knob position and its caption size are both locale-dependent, and both
		# were wrong on the batch C2 screenshots (knob stuck left, "ВЫКЛ" overflowing).
		var sound_state := get_root().get_node_or_null("AudioService") as AudioService
		await _check_toggle(screen, "SoundToggle", sound_state != null and sound_state.is_sound_enabled(), tag)
		await _check_toggle(screen, "NotificationsToggle", bool(sync.notifications_enabled()), tag)
		await _check_toggle(screen, "AlarmToggle", bool(sync.alarm_enabled()), tag)
	_check(_child(screen, "EinkRow").value_label().text == "未关联", "e-ink badge localized in zh-Hans")
	await _choose_language(screen, PICKER_INDEX["ru"])
	_check(_child(screen, "EinkRow").value_label().text == "Не привязано", "e-ink badge localized in ru")
	_check("Окно сна" == TranslationServer.translate("Sleep window"),
		"plank caption follows the locale without a rebuild")
	_check("Как это работает" == TranslationServer.translate("How it works"),
		"guide row caption translated")
	await _choose_language(screen, PICKER_INDEX["en"])
	_check(_child(screen, "EinkDrawer", SettingsDrawer).visible == false, "drawers stay folded")

	# --- sound and notifications ---
	var audio := get_root().get_node_or_null("AudioService") as AudioService
	var sound := _child(screen, "SoundToggle", SettingsToggle)
	var enabled_before: bool = audio.is_sound_enabled()
	sound.flip()
	await process_frame
	_check(audio.is_sound_enabled() != enabled_before, "sound toggle drives AudioService")
	var expected_sound: String = tr("OFF") if enabled_before else tr("ON")
	_check(String(_child(screen, "SoundToggle").get_node("Knob/Caption").text) == expected_sound,
		"sound knob caption follows the toggle")
	_check(not _child(screen, "SoundRow").value_label().visible,
		"the toggle caption replaces a duplicated row value")
	await _check_toggle(screen, "SoundToggle", not enabled_before, "en")
	sound.flip()
	await process_frame
	await _check_toggle(screen, "SoundToggle", enabled_before, "en")

	var notifications := _child(screen, "NotificationsToggle", SettingsToggle)
	notifications.set_on(true)
	notifications.flip()
	await process_frame
	_check(not bool(sync.notifications_enabled()), "notifications toggle reaches NativeSync")
	await _check_toggle(screen, "NotificationsToggle", false, "en")
	_check(mock.count("sync_notifications") >= 1 and mock.count("cancel_notifications") >= 1,
		"the toggle both schedules and cancels reminders")
	notifications.flip()
	await process_frame
	_check(bool(sync.notifications_enabled()), "notifications re-enabled")
	await _check_toggle(screen, "NotificationsToggle", true, "en")

	# --- alarm row, wheel and exact-alarm gate ---
	var alarm := _child(screen, "AlarmToggle", SettingsToggle)
	_check(not alarm.is_on(), "alarm row starts off")
	_check(not screen.drawer_open("alarm"), "alarm drawer folded while off")
	alarm.flip()
	await process_frame
	_check(bool(sync.alarm_enabled()) and screen.drawer_open("alarm"), "alarm opt-in opens the wake wheel")
	var wheel := _child(screen, "WakeWheel", WheelPicker)
	_check(int(wheel.get_value()) == WAKE_MIN, "wake wheel preselects the window wake minute")
	wheel.value_changed.emit(1200)
	await process_frame
	_check(int(sync.alarm_wake_min_choice()) == 1200, "wheel choice persists as the explicit override")
	_check(_child(screen, "AlarmRow").value_label().text == "08:00", "alarm row prints the chosen wake time")
	_check(_child(screen, "AlarmNextHint", Label).text == tr("Rings at {time}").format({"time": "08:00"}),
		"alarm hint names the scheduled ring")
	_check(not _child(screen, "ExactAlarmButton", PixelButton).visible,
		"exact-alarm prompt stays hidden without the plugin")
	mock.version = "0.2.0"
	mock.exact_alarms = false
	screen.call("_refresh_values")
	await process_frame
	_check(_child(screen, "ExactAlarmButton", PixelButton).visible,
		"Android 12+ without exact-alarm access shows the system shortcut")
	mock.calls.clear()
	_child(screen, "ExactAlarmButton", PixelButton).emit_signal(&"pressed")
	_check(mock.count("open_exact_alarm_settings") == 1, "the shortcut opens the system screen")
	mock.exact_alarms = true
	mock.version = ""
	alarm.flip()
	await process_frame
	_check(not bool(sync.alarm_enabled()) and int(sync.alarm_wake_min_choice()) == 1200,
		"switching the alarm off keeps the chosen wake minute")
	sync.set_alarm_wake_min(-1)
	_check(int(sync.effective_alarm_wake_min()) == WAKE_MIN, "the override can be handed back to the window")

	# --- Mi Fit login state machine ---
	var session := {"security": Crypto.new().generate_random_bytes(16).hex_encode(),
		"cookies": Crypto.new().generate_random_bytes(12).hex_encode()}
	var password := Crypto.new().generate_random_bytes(12).hex_encode()
	var code := "417203"
	server.answer(LOGIN, {"status": "email_verification_required", "region": "de", "challengeId": "fixture"})
	_child(screen, "MiFitLoginButton", PixelButton).emit_signal(&"pressed")
	await process_frame
	_check(String(screen.mifit_phase()) == "form", "login opens the credential form")
	_check(screen.find_child("Regionde", true, false) != null
		and screen.find_child("Regionus", true, false) != null, "Mi Fitness regions offered")
	_child(screen, "Regionde", PixelButton).emit_signal(&"pressed")
	_type(screen, "MiFitUsername", "local-fixture")
	var password_edit := _child(screen, "MiFitPassword", LineEdit)
	_type(screen, "MiFitPassword", password)
	_check(not _child(screen, "MiFitConnectButton", PixelButton).disabled, "connect enables once the form is filled")
	_child(screen, "MiFitConnectButton", PixelButton).emit_signal(&"pressed")
	await _until(func() -> bool: return String(screen.mifit_phase()) == "email_code" and not bool(screen.get("_busy")))
	_check(String(screen.mifit_phase()) == "email_code", "login moves to the email code step")
	_check(password_edit.text.is_empty(), "password is cleared from memory right after the call")
	_check(not _file_holds(_sandbox.path_join("mifit.json"), password), "no password in public metadata")
	_check(String(server.calls.back().body.get("password")) == password, "login posts the credentials once")
	server.answer(VERIFY, {"status": "connected", "region": "de", "session": session})
	_child(screen, "MiFitCode", LineEdit).text = code
	_child(screen, "MiFitVerifyButton", PixelButton).emit_signal(&"pressed")
	await _until(func() -> bool: return bool(mifit.connected) and not bool(screen.get("_busy")))
	_check(bool(mifit.connected) and String(mifit.region) == "de", "verified session marks Mi Fit connected")
	_check(_child(screen, "MiFitConnected", VBoxContainer).visible, "connected block rendered")
	_check(_child(screen, "MiFitRegion", Label).text == tr("Region: {region}").format({"region": "de"}),
		"connected block names the region")
	_check(_child(screen, "MiFitRow").value_label().text == tr("Connected"), "row badge shows Connected")
	_check(api.load_mifit_session() != null, "session stored through SecureStore")
	_check(_child(screen, "SleepPlanButton", PixelButton) != null, "connected block links the sleep plan")
	_child(screen, "MiFitDisconnectButton", PixelButton).emit_signal(&"pressed")
	await _until(func() -> bool: return not bool(mifit.connected))
	_check(api.load_mifit_session() == null and not bool(mifit.connected),
		"disconnect clears the session and the metadata")
	_check(_child(screen, "MiFitUsername", LineEdit).text.is_empty(), "disconnect clears the form")

	server.answer(LOGIN, {"error": "Unavailable"}, 500)
	_child(screen, "MiFitLoginButton", PixelButton).emit_signal(&"pressed")
	_child(screen, "Regionru", PixelButton).emit_signal(&"pressed")
	_type(screen, "MiFitUsername", "local-fixture")
	_type(screen, "MiFitPassword", password)
	_child(screen, "MiFitConnectButton", PixelButton).emit_signal(&"pressed")
	await _until(func() -> bool:
		return String(screen.mifit_phase()) == "form" and not bool(screen.get("_busy")) 			and not _child(screen, "MiFitError", Label).text.is_empty())
	_check(String(screen.mifit_phase()) == "form" and not _child(screen, "MiFitError", Label).text.is_empty(),
		"a failed login reports an error and stays on the form")
	_check(mifit.last_error is String, "error recorded in MifitState")
	_check(String(screen.mifit_phase()) == "form", "form remains reachable after the failure")

	# --- Dot e-ink drawer ---
	_child(screen, "EinkDrawer", SettingsDrawer).visible = true
	mock.calls.clear()
	_child(screen, "ScanNfcButton", PixelButton).emit_signal(&"pressed")
	await process_frame
	_check(mock.count("start_nfc_scan") == 1, "scan button starts the native NFC reader")
	_check(String(_child(screen, "ScanNfcButton", PixelButton).translation_key) == "Hold phone to Quote...",
		"scan button reports the scanning caption")
	_child(screen, "EinkApiKey", LineEdit).text = "dot_app_" + Crypto.new().generate_random_bytes(8).hex_encode()
	mock.emit_signal(&"plugin_event", "nfc_error", {"reason": "unsupported"})
	await process_frame
	_check(not bool(_child(screen, "ScanNfcButton", PixelButton).disabled), "an NFC error ends the scan")
	_child(screen, "ScanNfcButton", PixelButton).emit_signal(&"pressed")
	mock.emit_signal(&"nfc_scanned", {"raw": "https://dot.mindreset.tech/api/authV2/open/device/quote-42"})
	await process_frame
	_check(String(_child(screen, "EinkDeviceId", LineEdit).text) == "quote-42", "NFC payload parsed to the device id")
	_check(_child(screen, "EinkApiKey", LineEdit).secret, "API key field is a secret field")
	_child(screen, "EinkCustomizeButton", PixelButton).emit_signal(&"pressed")
	await _until(func() -> bool: return bool(eink.has_config()) and not bool(screen.get("_busy")))
	_check(bool(eink.has_config()) and String(eink.get_config().deviceId) == "quote-42",
		"Dot config saved through SecureStore")
	_check(_child(screen, "EinkRow").value_label().text == tr("Linked"), "e-ink row badge flips to Linked")
	_check(_child(screen, "EinkApiKey", LineEdit).text.is_empty(), "the Dot key is cleared from the field")
	eink.clear_config()
	_check(not bool(eink.has_config()), "test clears the Dot config it wrote")

	# --- hidden demo mode ---
	var version := _child(screen, "VersionFooter", PixelButton)
	for tap: int in range(4):
		version.emit_signal(&"pressed")
	await process_frame
	_check(not bool(game.state.game.demoMode), "four taps are not enough to unlock demo mode")
	for tap: int in range(5):
		version.emit_signal(&"pressed")
	await process_frame
	_check(bool(game.state.game.demoMode), "five taps inside 1500 ms toggle demo mode")
	_check(_child(screen, "DemoLinks", HBoxContainer).visible, "demo mode reveals the quick links")
	_check(String(version.translation_key) == "DEMO MODE ACTIVE", "version footer switches caption")
	_check(screen.find_child("ArtGalleryLink", true, false) != null
		and screen.find_child("PluginDevLink", true, false) != null, "demo quick links exist")
	game.call("toggle_demo_mode")
	await process_frame
	_check(not _child(screen, "DemoLinks", HBoxContainer).visible, "demo links hide with demo mode")

	# --- reset confirmation ---
	_check(bool(game.window != null), "window present before the reset test")
	_child(screen, "ResetRow").emit_signal(&"pressed")
	await process_frame
	_check(bool(screen.modal_open()), "reset opens the in-scene confirmation")
	_check(not String(_child(screen, "Question", Label).text).is_empty(), "modal carries the question")
	_child(screen, "CancelButton", PixelButton).emit_signal(&"pressed")
	_check(not bool(screen.modal_open()), "cancel closes the modal")
	_check(game.window != null, "cancel leaves the window intact")
	_child(screen, "ResetRow").emit_signal(&"pressed")
	_child(screen, "ConfirmButton", PixelButton).emit_signal(&"pressed")
	await process_frame
	_check(game.window == null and game.hero == null, "confirm resets all progress")
	_check(int(game.state.game.hp) == 7, "reset returns to full hearts")
	_check(not bool(game.get("asleep")), "reset clears the pending night")
	# Batch A landed Oracle, so the reset now really replaces the screen instead of
	# only warning; the router frees the Settings instance during that swap.
	var router := get_root().get_node("SceneRouter")
	await _until(func() -> bool: return not bool(router.call("is_transitioning")), 300)
	_check(String(router.call("current_path")) == Routes.scene_path(Routes.TAVERN_ORACLE),
		"reset replaces the screen with the tavern")
	_check(not is_instance_valid(screen) or not bool(screen.modal_open()),
		"the modal never survives the swap")

	if is_instance_valid(screen):
		screen.queue_free()
	api.queue_free()
	server.queue_free()
	sync.queue_free()
	await process_frame
	await process_frame
	locale_node.call("set_language", original)


func _choose_language(screen: Node, index: int) -> void:
	var option := _child(screen, "LanguageOption%d" % index, PixelButton)
	option.emit_signal(&"pressed")
	await process_frame


# ---------------------------------------------------------------------------------
# 3. Sleep plan


func _test_sleep_plan() -> void:
	var mifit := get_root().get_node("MifitState")
	var locale_node := get_root().get_node("Locale")
	var original: int = int(locale_node.get_language())
	for tag: String in LOCALES:
		var screen: Node = (load(SLEEP_PLAN_SCENE) as PackedScene).instantiate()
		locale_node.call("set_language", PICKER_INDEX[tag])
		mifit.clear_sleep_plan()
		_check(bool(mifit.set_sleep_plan(_plan_payload(tag), tag)), "plan cache accepts %s" % tag)
		get_root().add_child(screen)
		await process_frame
		_check(String(screen.phase()) == "result", "%s: cached plan renders without a request" % tag)
		_check(String(_child(screen, "LumaMessage", Label).text) == "Luma speaks in %s" % tag,
			"%s: cached Luma message rendered" % tag)
		_check(String(_child(screen, "PlanTimes", Label).text) == "23:00 → 07:00", "%s: plan times rendered" % tag)
		_check(String(_child(screen, "TopLabel", Label).text) == tr("Sleep plan").to_upper(),
			"%s: top caption localized" % tag)
		_check(not bool(screen.get("_expanded")), "%s: details folded by default" % tag)
		_check(not _child(screen, "StatsCard", Node).visible, "%s: stats folded by default" % tag)
		_child(screen, "ExpandToggle", PixelButton).emit_signal(&"pressed")
		await process_frame
		_check(_child(screen, "RitualSteps", VBoxContainer).visible
			and _child(screen, "ReasonBlock", VBoxContainer).visible
			and _child(screen, "StatChips", VBoxContainer).get_child_count() == 3
			and _child(screen, "StatsCard", Node).visible,
			"%s: expand reveals ritual, reason and three chips" % tag)
		_check(String(_child(screen, "Stat0", Node).get_node("Row/ValueLabel").text) == "7", "%s: nights chip" % tag)
		_check(String(_child(screen, "Stat1", Node).get_node("Row/ValueLabel").text)
			== tr("{hours}h {minutes}m").format({"hours": 8, "minutes": 0}), "%s: duration chip" % tag)
		_check(String(_child(screen, "Stat2", Node).get_node("Row/ValueLabel").text) == "90%",
			"%s: consistency chip" % tag)
		_check(screen.find_child("RefreshButton", true, false) != null
			and screen.find_child("DoneButton", true, false) != null, "%s: refresh and done offered" % tag)
		screen.free()
		mifit.clear_sleep_plan()

	for case: Array in [
		["fresh", {"ok": true, "cached": false, "plan_data": _plan_payload("ru")}, "result"],
		["expired", {"ok": false, "session_expired": true, "status": 401, "error": "No session"}, "expired"],
		["network", {"ok": false, "status": 0, "error": "Network request failed"}, "error"],
	]:
		var screen: Node = (load(SLEEP_PLAN_SCENE) as PackedScene).instantiate()
		var payload: Dictionary = case[1]
		screen.set_transport(func(_tag: String, _force: bool) -> Dictionary: return payload)
		get_root().add_child(screen)
		await process_frame
		await _until(func() -> bool: return String(screen.phase()) != "loading")
		_check(String(screen.phase()) == String(case[2]), "%s plan fetch renders %s" % [case[0], case[2]])
		if String(case[2]) == "expired":
			_check(_child(screen, "Expired", VBoxContainer).visible
				and screen.find_child("ReconnectButton", true, false) != null,
				"expired offers the Mi Fit reconnect")
		if String(case[2]) == "error":
			_check(_child(screen, "Error", VBoxContainer).visible
				and screen.find_child("RetryButton", true, false) != null, "error offers a retry")
		if String(case[2]) == "result":
			_check(_child(screen, "Result", VBoxContainer).visible, "fresh fetch shows the plan card")
		screen.free()

	var screen: Node = (load(SLEEP_PLAN_SCENE) as PackedScene).instantiate()
	var asked: Array = []
	screen.set_transport(func(tag: String, force: bool) -> Dictionary:
		asked.append([tag, force])
		return {"ok": false, "session_expired": true, "error": "none"})
	get_root().add_child(screen)
	await _until(func() -> bool: return asked.size() > 0)
	_check(bool(asked[0][1]) == false and String(asked[0][0]) == String(locale_node.get_locale()),
		"the plan request carries the active locale and no force flag")
	locale_node.call("set_language", original)
	screen.free()


# ---------------------------------------------------------------------------------
# 4. Guide


func _test_guide() -> void:
	var game := get_root().get_node("GameState")
	var locale_node := get_root().get_node("Locale")
	var original: int = int(locale_node.get_language())
	_check(bool(game.complete_onboarding({"bedMin": BED_MIN, "wakeMin": WAKE_MIN})), "window set for the guide")
	locale_node.call("set_language", PICKER_INDEX["ru"])
	var screen: Node = (load(GUIDE_SCENE) as PackedScene).instantiate()
	get_root().add_child(screen)
	await process_frame
	var value := String(_child(screen, "WindowValue", Label).text)
	_check(value.contains("23:30") and value.contains("07:00") and value.contains("7h 30m"),
		"guide prints window math: %s" % value)
	for node_name: String in ["WindowPanel", "ScoringPanel", "RemindersPanel", "DoneButton"]:
		_check(screen.find_child(node_name, true, false) != null, "guide renders " + node_name)
	_check("Как это работает" == TranslationServer.translate("How it works"), "guide title translated")
	_check("Оценка ночи" == TranslationServer.translate("Night score"), "guide heading translated")
	_check("Напоминания" == TranslationServer.translate("Reminders"), "guide reminders heading translated")
	locale_node.call("set_language", PICKER_INDEX["zh-Hans"])
	await process_frame
	_check(String(_child(screen, "WindowValue", Label).text) == value,
		"the window line is locale-independent math")
	_check("玩法说明" == TranslationServer.translate("How it works"), "guide title in zh-Hans")
	locale_node.call("set_language", PICKER_INDEX["en"])
	await process_frame
	_check("How it works" == TranslationServer.translate("How it works"), "guide falls back to English")
	locale_node.call("set_language", original)
	screen.free()


# ---------------------------------------------------------------------------------
# Visual proof


func _capture_screens() -> void:
	if _capture_dir.is_empty():
		return
	var game := get_root().get_node("GameState")
	var mifit := get_root().get_node("MifitState")
	var locale_node := get_root().get_node("Locale")
	var original: int = int(locale_node.get_language())
	_check(bool(game.complete_onboarding({"bedMin": BED_MIN, "wakeMin": WAKE_MIN})), "capture window restored")
	var mock := MockBridge.new()
	var sync: Node = NativeSyncNode.new(mock, _sandbox.path_join("capture.cfg"))

	locale_node.call("set_language", PICKER_INDEX["ru"])
	var settings: Node = (load(SETTINGS_SCENE) as PackedScene).instantiate()
	settings.set_services(sync, get_root().get_node_or_null("ApiClient"),
		get_root().get_node_or_null("EinkService"))
	get_root().add_child(settings)
	await process_frame
	await process_frame
	settings.call("set_drawer", "alarm", true)
	await process_frame
	await _capture("settings_ru")

	locale_node.call("set_language", PICKER_INDEX["zh-Hans"])
	mifit.set_connected("ru", int(Time.get_unix_time_from_system() * 1000.0))
	settings.call("set_drawer", "alarm", false)
	settings.call("set_drawer", "mifit", true)
	await process_frame
	await process_frame
	await _capture("settings_mifit_zh_Hans")
	mifit.disconnect_meta()
	settings.free()

	locale_node.call("set_language", PICKER_INDEX["ru"])
	mifit.clear_sleep_plan()
	_check(bool(mifit.set_sleep_plan(_plan_payload("ru"), "ru")), "capture plan cached in ru")
	var plan_screen: Node = (load(SLEEP_PLAN_SCENE) as PackedScene).instantiate()
	get_root().add_child(plan_screen)
	await process_frame
	await process_frame
	plan_screen.call("_toggle_details")
	await process_frame
	await _capture("sleep_plan_ru")
	plan_screen.free()
	mifit.clear_sleep_plan()

	var guide: Node = (load(GUIDE_SCENE) as PackedScene).instantiate()
	get_root().add_child(guide)
	await process_frame
	await process_frame
	await _capture("guide_ru")
	guide.free()
	sync.free()
	locale_node.call("set_language", original)


func _capture(name: String) -> void:
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	_check(image != null, "captured a frame for %s" % name)
	if image == null:
		return
	var path: String = _capture_dir.path_join(name + ".png")
	_check(image.save_png(path) == OK, "saved %s.png" % name)
	_check(_image_has_content(image), "%s screenshot is not blank" % name)
	print("screens_batch_c2_smoke: %s %dx%d" % [path, image.get_width(), image.get_height()])


func _image_has_content(image: Image) -> bool:
	if image.get_width() <= 0 or image.get_height() <= 0:
		return false
	var colors: Dictionary = {}
	for y: int in range(0, image.get_height(), 4):
		for x: int in range(0, image.get_width(), 4):
			colors[image.get_pixel(x, y).to_rgba32()] = true
			if colors.size() >= 24:
				return true
	return false


# ---------------------------------------------------------------------------------
# Helpers


## Asserts a sprite toggle renders its state: the gold knob at the sprite end for ON
## (right) or OFF (left), the matching ink colour, and a localized caption that fits
## inside the knob with whole-pixel padding. The stuck knob and the overflowing
## Cyrillic "ВЫКЛ" were both visible defects on the batch C2 screenshots.
func _check_toggle(screen: Node, name: String, on: bool, tag: String) -> void:
	var toggle := _child(screen, name, SettingsToggle) as SettingsToggle
	if toggle == null:
		return
	var knob := toggle.get_node("Knob") as TextureRect
	var caption := toggle.get_node("Knob/Caption") as Label
	if knob == null or caption == null:
		_check(false, "%s exposes its knob and caption" % name)
		return
	# A tap tweens the knob for ANIM_SECONDS; wait for it to land before judging.
	var edge: float = SettingsToggle.TRACK_SIZE.x - SettingsToggle.KNOB_SIZE.x \
		- SettingsToggle.KNOB_INSET if on else SettingsToggle.KNOB_INSET
	for frame: int in range(20):
		if is_equal_approx(knob.position.x, edge):
			break
		await process_frame
	var placed := false
	if on:
		placed = knob.position.x > SettingsToggle.TRACK_SIZE.x * 0.4
	else:
		placed = knob.position.x < SettingsToggle.TRACK_SIZE.x * 0.2
	_check(placed, "%s knob is %s in %s (x=%.1f)" % [
		name, "right when ON" if on else "left when OFF", tag, knob.position.x])
	var ink: Color = SettingsToggle.CAPTION_INK_ON if on else SettingsToggle.CAPTION_INK_OFF
	_check(caption.get_theme_color(&"font_color") == ink,
		"%s caption ink follows the state in %s" % [name, tag])
	var font: Font = caption.get_theme_default_font()
	var size: int = caption.get_theme_font_size(&"font_size")
	var width: float = font.get_string_size(caption.text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	_check(width + SettingsToggle.CAPTION_PADDING * 2.0 <= SettingsToggle.KNOB_SIZE.x,
		"'%s' fits the %d px knob at %d px in %s (width %.1f)" % [
			caption.text, int(SettingsToggle.KNOB_SIZE.x), size, tag, width])


## Types into a LineEdit the way the player does: assigning `.text` alone never
## emits `text_changed`, so the screen's validation would not re-run.
func _type(screen: Node, name: String, value: String) -> void:
	var field := _child(screen, name, LineEdit)
	field.text = value
	field.emit_signal(&"text_changed", value)


## Finds a node by name and asserts its type. `type` is a native class (`Label`,
## `LineEdit`) or a script class (`PixelButton`); pass null to skip the check.
func _child(node: Node, name: String, type: Variant = null) -> Node:
	var found := node.find_child(name, true, false)
	if found == null:
		_check(false, "node found: " + name)
		return null
	if type != null and not is_instance_of(found, type):
		_check(false, "node typed: " + name)
		return found
	return found


func _tap(unique_id: String, kind: String, at_min: int, stamp: int) -> Dictionary:
	return {"uniqueId": unique_id, "action": kind, "atMin": at_min, "tapTimestamp": stamp}


func _json_of(mock: MockBridge, method: String) -> Dictionary:
	return mock.last_json(method)


func _plan_payload(tag: String) -> Dictionary:
	return {
		"status": "ok",
		"fetchedAt": Clock.iso_stamp(int(Time.get_unix_time_from_system() * 1000.0)),
		"lumaMessage": "Luma speaks in %s" % tag,
		"plan": {"bedTime": "23:00", "wakeTime": "07:00", "reason": "Steady morning anchor",
			"ritualSteps": ["Dim the lights", "Read ten pages", "Breathe slowly"]},
		"stats": {"totalNights": 7, "avgDurationMin": 480, "avgBedTime": "23:00",
			"avgWakeTime": "07:00", "avgDeepPct": 20, "consistencyScore": 90},
	}


func _file_holds(path: String, needle: String) -> bool:
	return FileAccess.file_exists(path) and FileAccess.get_file_as_string(path).contains(needle)


## A screen's continuation runs after its service call resolves, so async waits poll
## the screen's own `_busy` flag too: that frame is when the rendered badge is final.
func _until(predicate: Callable, frames: int = 1200) -> void:
	for index: int in range(frames):
		await process_frame
		if bool(predicate.call()):
			return


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAIL: ", label)
	return ok


func _cleanup() -> void:
	if DirAccess.dir_exists_absolute(_sandbox):
		for file: String in DirAccess.get_files_at(_sandbox):
			DirAccess.remove_absolute(_sandbox.path_join(file))
		DirAccess.remove_absolute(_sandbox)


# ---------------------------------------------------------------------------------
# Mock plugin bridge: records every native call, emits the plugin signals on demand.


class MockBridge extends RefCounted:
	signal locale_changed(payload: Dictionary)
	signal plugin_event(event_name: String, payload: Dictionary)
	signal nfc_scanned(payload: Dictionary)
	signal deep_link_received(payload: Dictionary)

	var calls: Array[Dictionary] = []
	var last: Dictionary = {}
	var actions: Array[Dictionary] = []
	var acked: Array = []
	var pending_deep_link: String = ""
	var notifications_permitted: bool = true
	var exact_alarms: bool = true
	var next_alarm_ms: int = 0
	var version: String = ""

	func record(method: String, argument: Variant = "") -> Variant:
		calls.append({"method": method, "argument": argument})
		last[method] = argument
		return argument

	func count(method: String) -> int:
		var total := 0
		for call: Dictionary in calls:
			if call.method == method:
				total += 1
		return total

	func last_argument(method: String) -> Variant:
		return last.get(method, "")

	func last_json(method: String) -> Dictionary:
		var raw: Variant = last.get(method, "")
		var parsed := JSON.new()
		if raw is String and not raw.is_empty() and parsed.parse(raw) == OK and parsed.data is Dictionary:
			return parsed.data
		return {}

	func get_version() -> String: return String(record("get_version", version))
	func secure_put(key: String, value: String) -> bool: record("secure_put", key); return false
	func secure_get(key: String) -> String: record("secure_get", key); return ""
	func secure_erase(key: String) -> bool: record("secure_erase", key); return false
	func set_locale(locale: String) -> bool:
		record("set_locale", locale)
		return true
	func get_locale() -> String: return String(record("get_locale", "en"))
	func share_text(title: String, text: String) -> bool:
		record("share_text", title)
		return true
	func share_image(path: String, title: String) -> bool:
		record("share_image", path)
		return true
	func peek_pending_widget_actions() -> Array[Dictionary]:
		record("peek_pending_widget_actions")
		return actions
	func get_pending_widget_actions() -> Array[Dictionary]: return peek_pending_widget_actions()
	func ack_widget_actions(ids: Array) -> bool:
		record("ack_widget_actions", ids)
		acked = ids
		return true
	func update_widgets(snapshot_json: String) -> bool:
		record("update_widgets", snapshot_json)
		return true
	func are_notifications_permitted() -> bool:
		record("are_notifications_permitted")
		return notifications_permitted
	func request_notifications_permission() -> bool:
		record("request_notifications_permission")
		return notifications_permitted
	func sync_notifications(config_json: String) -> bool:
		record("sync_notifications", config_json)
		return true
	func cancel_notifications() -> bool:
		record("cancel_notifications")
		return true
	func sync_alarm(config_json: String) -> bool:
		record("sync_alarm", config_json)
		return true
	func cancel_alarm() -> bool:
		record("cancel_alarm")
		return true
	func get_next_alarm_at_ms() -> int:
		record("get_next_alarm_at_ms")
		return next_alarm_ms
	func can_schedule_exact_alarms() -> bool:
		record("can_schedule_exact_alarms")
		return exact_alarms
	func open_exact_alarm_settings() -> bool:
		record("open_exact_alarm_settings")
		return true
	func is_nfc_supported() -> bool:
		record("is_nfc_supported")
		return true
	func is_nfc_enabled() -> bool: return true
	func start_nfc_scan() -> bool:
		record("start_nfc_scan")
		return true
	func stop_nfc_scan() -> bool:
		record("stop_nfc_scan")
		return true
	func consume_pending_deep_link() -> String:
		record("consume_pending_deep_link")
		var uri := pending_deep_link
		pending_deep_link = ""
		return uri
