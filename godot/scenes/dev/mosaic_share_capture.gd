extends SceneTree
## Visual proof capture for the mosaic SHARE button rework and the Heroes
## navigation: renders Mosaic.tscn under en / ru / zh-Hans and Heroes.tscn
## under the same locales into a target directory, plus the full share sheet
## export per locale, and exercises the Heroes bottom-nav routes once.
##
## Needs a real renderer (e.g. Xvfb):
##   LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a ~/.local/bin/godot --path godot \
##     --resolution 360x640 --fixed-fps 60 \
##     --script res://scenes/dev/mosaic_share_capture.gd \
##     -- /absolute/output/dir
##
## Like screens_batch_c1_smoke.gd this seeds GameState in memory and points
## SaveService/SecureStore at a throwaway cache directory, so real user://
## progress is never touched.

const Actions := preload("res://core/actions.gd")
const Types := preload("res://core/types.gd")

const VIEWPORT_SIZE := Vector2(360.0, 640.0)
const MOSAIC_PATH := "res://scenes/mosaic/Mosaic.tscn"
const HEROES_PATH := "res://scenes/heroes/Heroes.tscn"

var _out_dir: String = ""
var _sandbox: String = ""
var _screen: Control = null
var _failures: int = 0


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		printerr("mosaic_share_capture: usage: -- /absolute/output/dir")
		quit(1)
		return
	_out_dir = args[0]
	_sandbox = OS.get_cache_dir().path_join(
		"opencode-scratch/mosaic-share-capture/run-%d-%d" % [
			OS.get_process_id(), Time.get_ticks_usec(),
		]
	)
	if DirAccess.make_dir_recursive_absolute(_out_dir) != OK \
			or DirAccess.make_dir_recursive_absolute(_sandbox.path_join("autoloads")) != OK:
		printerr("mosaic_share_capture: cannot create output directories")
		quit(1)
		return
	get_root().child_entered_tree.connect(_isolate_autoloads)
	_run.call_deferred()


func _isolate_autoloads(node: Node) -> void:
	if node.name == &"SaveService" or node.name == &"SecureStore":
		node.set("base_path", _sandbox.path_join("autoloads"))


func _run() -> void:
	await process_frame
	await process_frame
	get_root().size = Vector2i(int(VIEWPORT_SIZE.x), int(VIEWPORT_SIZE.y))
	for locale: String in ["en", "ru", "zh-Hans"]:
		_set_locale(locale)
		await _capture_mosaic(locale)
		await _capture_heroes(locale)
	_set_locale("ru")
	await _capture_settings()
	await _check_heroes_nav()
	if _failures == 0:
		print("mosaic_share_capture: PASS")
		quit(0)
	else:
		print("mosaic_share_capture: FAILED (%d failures)" % _failures)
		quit(1)


func _capture_mosaic(locale: String) -> void:
	var nights: Array = []
	var outcomes := ["PERFECT", "GOOD", "BAD"]
	var pixels := ["GOLD", "GRAY", "BLACK"]
	for index: int in range(24):
		nights.append({
			"date": "2026-11-%02d" % (1 + index % 28),
			"bedTime": 690 + (index % 4) * 15,
			"wakeTime": 1140 - (index % 3) * 10,
			"score": 50.0 + float(index % 5) * 10.0,
			"outcome": outcomes[index % 3],
			"hpDelta": [1, 0, -1][index % 3],
			"pixel": pixels[index % 3],
		})
	_seed({
		"window": Types.sleep_window(690, 1140),
		"hero": Types.hero("knight", "Knight", 7, 120),
		"onboardingDone": true,
		"perfectWeekStreak": 6,
		"nights": nights,
	})
	_screen = _spawn(MOSAIC_PATH)
	await _capture_screen("mosaic_%s_top.png" % locale)
	var scroll := _screen.find_child("Scroll", true, false) as ScrollContainer
	if scroll != null:
		scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
		await _capture_screen("mosaic_%s_share.png" % locale)
	var sheet := (_screen as MosaicScreen).get_sheet()
	if sheet != null and sheet.find_child("ShareButton", true, false) == null:
		_failures += 1
		print("  FAIL - mosaic_%s: ShareButton exists" % locale)
	var mosaic := _screen as MosaicScreen
	mosaic.share_dir = _out_dir.path_join("sheets")
	if mosaic.capture_share() == "saved":
		var sheet_path := ProjectSettings.globalize_path(mosaic.get_share_path())
		var target := _out_dir.path_join("mosaic_%s_sheet.png" % locale)
		DirAccess.copy_absolute(sheet_path, target)
	else:
		_failures += 1
		print("  FAIL - mosaic_%s: share sheet export" % locale)
	_despawn()


func _capture_heroes(locale: String) -> void:
	_seed({
		"window": Types.sleep_window(690, 1140),
		"hero": Types.hero("knight", "Knight", 4, 40),
		"onboardingDone": true,
	})
	_screen = _spawn(HEROES_PATH)
	await _capture_screen("heroes_%s.png" % locale)
	_despawn()


func _capture_settings() -> void:
	_screen = _spawn("res://scenes/settings/Settings.tscn")
	var scroll := _screen.find_child("Scroll", true, false) as ScrollContainer
	if scroll != null:
		await process_frame
		# Frame the new Heroes / Sleep journal rows in the shot.
		var heroes_row := _screen.find_child("HeroesRow", true, false) as Control
		if heroes_row != null:
			scroll.scroll_vertical = int(heroes_row.position.y - 120.0)
	await _capture_screen("settings_ru_nav_rows.png")
	for node_name: String in ["HeroesRow", "JournalRow", "GuideRow"]:
		if _screen.find_child(node_name, true, false) == null:
			_failures += 1
			print("  FAIL - settings row present: " + node_name)
	_despawn()


## Bottom-nav routing on the real SceneRouter: Sleep returns to StartHome,
## Settings opens Settings, and the screen never crashes on the way.
func _check_heroes_nav() -> void:
	_seed({
		"window": Types.sleep_window(690, 1140),
		"hero": Types.hero("mage", "Mage", 2, 0),
		"onboardingDone": true,
	})
	var router := get_root().get_node_or_null("SceneRouter") as SceneRouterNode
	if router == null:
		_failures += 1
		print("  FAIL - SceneRouter autoload exists")
		return
	router.go_to(Routes.scene_path(Routes.HEROES))
	await _wait_for_router(router)
	_screen = current_scene as Control
	var heroes := _screen as HeroesScreen
	if heroes == null:
		_failures += 1
		print("  FAIL - SceneRouter opens Heroes")
		return
	heroes.press_nav("sleep")
	await _wait_for_router(router)
	_check(router.current_path() == Routes.scene_path(Routes.START_HOME),
		"heroes Sleep nav returns to StartHome")
	router.go_to(Routes.scene_path(Routes.HEROES))
	await _wait_for_router(router)
	_screen = current_scene as Control
	(_screen as HeroesScreen).press_nav("settings")
	await _wait_for_router(router)
	_check(router.current_path() == Routes.scene_path(Routes.SETTINGS),
		"heroes Settings nav opens Settings")
	router.back()
	await _wait_for_router(router)


func _check(condition: bool, label: String) -> void:
	if condition:
		print("  ok   - ", label)
	else:
		_failures += 1
		print("  FAIL - ", label)


func _wait_for_router(router: SceneRouterNode) -> void:
	var frames := 0
	while router.is_transitioning() and frames < 600:
		await process_frame
		frames += 1


func _seed(game_patch: Dictionary) -> void:
	var game_state := get_root().get_node_or_null("GameState")
	if game_state == null:
		_failures += 1
		print("  FAIL - GameState autoload exists")
		return
	if not bool(game_state.get("is_hydrated")):
		game_state.call("hydrate")
	var store: Dictionary = Actions.save_fields(Types.initial_store())
	for key: Variant in game_patch:
		store.game[key] = game_patch[key]
	game_state.set("_state", store)
	game_state.emit_signal(&"changed")


func _spawn(scene_path: String) -> Control:
	var packed := load(scene_path) as PackedScene
	_screen = packed.instantiate() as Control
	get_root().add_child(_screen)
	_screen.position = Vector2.ZERO
	_screen.size = VIEWPORT_SIZE
	return _screen


func _despawn() -> void:
	if _screen == null:
		return
	get_root().remove_child(_screen)
	_screen.free()
	_screen = null


func _set_locale(locale: String) -> void:
	TranslationServer.set_locale(locale)
	var locale_node: Node = get_root().get_node_or_null("Locale")
	if locale_node != null:
		locale_node.emit_signal(&"locale_changed", locale)


func _capture_screen(file_name: String) -> void:
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	if image == null or image.is_empty():
		_failures += 1
		print("  FAIL - captured a frame for %s" % file_name)
		return
	var path: String = _out_dir.path_join(file_name)
	var error: Error = image.save_png(path)
	if error != OK:
		_failures += 1
		print("  FAIL - saved %s" % file_name)
		return
	print("  saved %s (%dx%d)" % [path, image.get_width(), image.get_height()])
