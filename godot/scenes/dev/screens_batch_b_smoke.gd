extends SceneTree
## Headless smoke test for the Batch B gameplay screens: the weekly loot
## chest, the death sheet and the Soul Tether mini-game.
##
## Run (isolates SaveService/SecureStore in a temp directory, so the real
## user:// save is never touched):
##   ~/.local/bin/godot --headless --path godot \
##     --script res://scenes/dev/screens_batch_b_smoke.gd
##
## With visual proof (needs a real renderer, e.g. Xvfb):
##   DISPLAY=:97 LIBGL_ALWAYS_SOFTWARE=1 ~/.local/bin/godot --path godot \
##     --resolution 360x640 --fixed-fps 60 \
##     --script res://scenes/dev/screens_batch_b_smoke.gd \
##     -- capture /absolute/output/dir
##
## The capture run writes chest closed/reveal, death and resurrection in all
## three locales, and fails if any captured image is blank.

const Types := preload("res://core/types.gd")
const Hero := preload("res://core/hero.gd")

const CHEST_SCENE: String = "res://scenes/chest/Chest.tscn"
const DEATH_SCENE: String = "res://scenes/death/Death.tscn"
const RESURRECTION_SCENE: String = "res://scenes/resurrection/Resurrection.tscn"
const LOCALES: Array[String] = ["en", "ru", "zh-Hans"]
const TRANSITION_TIMEOUT_MS: int = 8000
const ARTEFACTS: Array[String] = [
	"iron_armor", "hourglass", "second_wind", "warm_blanket",
]

const RARITY_KEYS := {"common": "Common", "rare": "Rare", "epic": "Epic"}
const TITLES := {
	"en": "Weekly chest", "ru": "Еженедельный сундук", "zh-Hans": "每周宝箱",
}
const TAKE_LABELS := {
	"en": "Take item", "ru": "Забрать предмет", "zh-Hans": "领取物品",
}
const UTILITIES_CATEGORY := {
	"en": "Artifact – Utilities",
	"ru": "Артефакт — Инструменты",
	"zh-Hans": "神器 - 工具",
}
const CHARM_CATEGORY := {
	"en": "Cosmetic – Charm", "ru": "Косметика — Амулет", "zh-Hans": "外观 - 饰品",
}
const DEATH_TITLE := {
	"en": "YOUR HERO HAS FALLEN",
	"ru": "ВАШ ГЕРОЙ ПАЛ",
	"zh-Hans": "你的英雄倒下了",
}
const DEATH_STATUS := {
	"en": "0 HP — THE WATCH ENDS",
	"ru": "0 HP — ВАХТА ОКОНЧЕНА",
	"zh-Hans": "0 生命 — 守望结束",
}
const SIGN_TITLE := {"en": "SOUL TETHER", "ru": "ПРИВЯЗЬ ДУШИ", "zh-Hans": "灵魂羁绊"}
const SOUL_HINT := {
	"en": "TAP IN THE GOLD ZONE",
	"ru": "ЖМИТЕ В ЗОЛОТОЙ ЗОНЕ",
	"zh-Hans": "在金色区域内点击",
}
const SOUL_PLATE := {"en": "Tap now!", "ru": "Жмите!", "zh-Hans": "快点击！"}
const SOUL_ROUND := {"en": "Round 1 / 3", "ru": "Раунд 1 / 3", "zh-Hans": "回合 1 / 3"}

var _checks: int = 0
var _failures: Array[String] = []
var _sandbox: String = ""
var _capture_dir: String = ""
var _router: Node = null
var _state: Node = null
var _save: Node = null
var _locale: Node = null


func _init() -> void:
	_sandbox = OS.get_cache_dir().path_join(
		"opencode-scratch/screens-batch-b/run-%d-%d" % [
			OS.get_process_id(), Time.get_ticks_usec(),
		]
	)
	if DirAccess.make_dir_recursive_absolute(_sandbox.path_join("autoloads")) != OK:
		printerr("screens_batch_b_smoke: cannot create sandbox ", _sandbox)
		quit(1)
		return
	get_root().child_entered_tree.connect(_isolate_autoloads)
	_run.call_deferred()


func _isolate_autoloads(node: Node) -> void:
	if node.name == &"SaveService" or node.name == &"SecureStore":
		node.set("base_path", _sandbox.path_join("autoloads"))


func _run() -> void:
	await process_frame
	get_root().size = Vector2i(360, 640)
	_read_capture_arg()

	_router = get_root().get_node_or_null("SceneRouter")
	_state = get_root().get_node_or_null("GameState")
	_save = get_root().get_node_or_null("SaveService")
	_locale = get_root().get_node_or_null("Locale")
	_check(_router != null, "SceneRouter autoload present")
	_check(_state != null, "GameState autoload present")
	_check(_save != null, "SaveService autoload present")
	_check(
		String(_save.get("base_path")).begins_with(_sandbox),
		"SaveService is isolated in the sandbox"
	)
	if _router == null or _state == null or _save == null:
		_finish()
		return

	await _test_chest_closed_stage()
	await _test_chest_lucky_stage()
	await _test_open_chest_grants()
	await _test_chest_reveal_locales()
	await _test_take_item_navigation()
	await _test_death_fallback()
	await _test_death_phoenix_feather()
	await _test_death_let_go()
	await _test_death_to_resurrection()
	await _test_resurrection_win()
	await _test_resurrection_loss()
	await _test_resurrection_locales()
	await _test_death_status_localization()
	await _capture_screens()

	_remove_tree(_sandbox)
	_finish()


func _finish() -> void:
	print("screens_batch_b_smoke: %d checks, %d failures" % [_checks, _failures.size()])
	for failure: String in _failures:
		print("  FAIL: " + failure)
	if _failures.is_empty():
		print("screens_batch_b_smoke: PASS")
		quit(0)
	else:
		print("screens_batch_b_smoke: FAILED")
		quit(1)


# --- state helpers -------------------------------------------------------

## Writes a full save document into the sandbox and re-hydrates GameState
## from it, so every scenario starts from a known state.
func _seed(doc: Dictionary) -> void:
	var error: Error = _save.call("save_game", doc)
	_check(error == OK, "seed document accepted by SaveService")
	_state.set("_loaded", false)
	_state.call("hydrate")


func _doc(hp: int, artifacts: Array, pending_chest: bool) -> Dictionary:
	var doc: Dictionary = Types.initial_store()
	doc.game.window = Types.sleep_window(690, 1140)
	doc.game.hero = Hero.fresh_hero(doc.game.window)
	doc.game.hp = hp
	doc.game.artifacts = artifacts
	doc.game.onboardingDone = true
	doc.pendingChest = pending_chest
	return doc


func _doc_no_hero() -> Dictionary:
	var doc: Dictionary = Types.initial_store()
	doc.game.onboardingDone = true
	return doc


func _set_locale(locale: String) -> void:
	TranslationServer.set_locale(locale)
	if _locale != null:
		_locale.emit_signal(&"locale_changed", locale)


func _clear_history() -> void:
	_router.set("_history", [])


# --- generic helpers -----------------------------------------------------

func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		return
	if not _failures.has(message):
		_failures.append(message)
	print("  FAIL: " + message)


func _wait_until(condition: Callable, timeout_ms: int = TRANSITION_TIMEOUT_MS) -> bool:
	var deadline: int = Time.get_ticks_msec() + timeout_ms
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	return condition.call()


func _sleep_ms(milliseconds: int) -> void:
	var deadline: int = Time.get_ticks_msec() + milliseconds
	while Time.get_ticks_msec() < deadline:
		await process_frame


func _await_idle() -> bool:
	return await _wait_until(
		func() -> bool: return not bool(_router.call("is_transitioning"))
	)


func _mount(path: String) -> Node:
	var scene: PackedScene = load(path) as PackedScene
	_check(scene != null, "scene loads: " + path)
	if scene == null:
		return null
	var instance: Node = scene.instantiate()
	get_root().add_child(instance)
	current_scene = instance
	# Keep the router's idea of "where we are" in step with a manually mounted
	# screen, so a later go_to() pushes the right history entry.
	_router.set("_current_path", path)
	_router.set("_current_params", {})
	await process_frame
	await process_frame
	return instance


func _unmount(instance: Variant) -> void:
	if instance == null or not is_instance_valid(instance):
		return
	var node: Node = instance as Node
	if node == null:
		return
	if current_scene == node:
		current_scene = null
		_router.set("_current_path", "")
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.free()
	await process_frame


func _game() -> Dictionary:
	var snapshot: Variant = _state.get("state")
	return (snapshot as Dictionary).get("game", {}) as Dictionary


func _text(node: Node, path: String) -> String:
	var found: Node = node.find_child(path, true, false)
	if found == null:
		return "<missing %s>" % path
	var label := found as Label
	# Labels that keep Godot's auto-translate render
	# TranslationServer.translate(text) even though `text` stays the English
	# msgid; labels that manage tr() themselves already hold the final string.
	if label != null and label.auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED:
		return String(TranslationServer.translate(label.text))
	return String(found.get("text"))


func _press(node: Node, path: String) -> bool:
	var button: Node = node.find_child(path, true, false)
	if button == null or not button.has_signal(&"pressed"):
		_check(false, "button exists: " + path)
		return false
	button.emit_signal(&"pressed")
	return true


# --- chest ---------------------------------------------------------------

func _test_chest_closed_stage() -> void:
	_set_locale("en")
	_seed(_doc(7, [], true))
	var chest: Node = await _mount(CHEST_SCENE)
	if chest == null:
		return
	_check(chest.get_node("ClosedStage").visible, "closed stage shows first")
	_check(not chest.get_node("RevealStage").visible, "reveal stage hidden first")
	var sprite := chest.find_child("Chest", true, false) as TextureRect
	_check(
		sprite != null and sprite != null and sprite.texture != null
		and sprite.texture.resource_path.ends_with("chest_steel.png"),
		"steel chest art (no Lucky Coin)"
	)
	_check(
		_text(chest, "BadgeLabel") == "Tap to open",
		"badge reads the localized Tap to open (%s)" % _text(chest, "BadgeLabel")
	)
	_check(
		_text(chest, "Caption").replace("\n", " ")
		== "One chest every week. One item inside.",
		"caption uses the existing chest msgid (%s)" % _text(chest, "Caption")
	)
	var title := chest.find_child("Title", true, false) as ScreenTitle
	_check(
		title != null and title.translation_key == "Weekly chest",
		"closed stage title is the localized Weekly chest"
	)
	if title != null:
		var title_label := title.get_node("TitleRow/TitleLabel") as Label
		_check(
			title_label != null
			and title_label.get_theme_color(&"font_color") == ScreenTitle.COLOR_TITLE,
			"plain title keeps the kit gold"
		)
	_check(not _sprite_is_baked_title(chest), "no baked English title PNG is rendered")
	await _unmount(chest)


## The closed stage must never draw title_weekly_chest*.png / plaque_ready.png /
## ribbon_lucky.png: those sprites carry English words (PLAN.md forbids
## per-language PNGs).
func _sprite_is_baked_title(chest: Node) -> bool:
	for node: Node in chest.find_children("*", "", true, false):
		var texture_rect := node as TextureRect
		if texture_rect == null or texture_rect.texture == null:
			continue
		var path: String = texture_rect.texture.resource_path
		if path.contains("title_weekly_chest") or path.contains("plaque_ready") \
				or path.contains("ribbon_lucky") or path.contains("button_claim") \
				or path.contains("ribbon_rare"):
			return true
	return false


func _test_chest_lucky_stage() -> void:
	_set_locale("en")
	_seed(_doc(7, ["lucky_coin"], true))
	var chest: Node = await _mount(CHEST_SCENE)
	if chest == null:
		return
	var sprite := chest.find_child("Chest", true, false) as TextureRect
	_check(
		sprite != null and sprite.texture != null
		and sprite.texture.resource_path.ends_with("chest_gold.png"),
		"Lucky Coin swaps in the gold chest art"
	)
	_check(
		_text(chest, "BadgeLabel") == "Lucky Coin",
		"badge reads the Lucky Coin ribbon text (%s)" % _text(chest, "BadgeLabel")
	)
	var title := chest.find_child("Title", true, false) as ScreenTitle
	if title != null:
		var title_label := title.get_node("TitleRow/TitleLabel") as Label
		_check(
			title_label != null
			and title_label.get_theme_color(&"font_color") == Color("ffd970"),
			"Lucky Coin tints the title brighter gold"
		)
	await _unmount(chest)


func _test_open_chest_grants() -> void:
	_set_locale("en")
	_seed(_doc(7, ["lucky_coin"], true))
	# Deterministic roll: 0.0 is always Rare+ while a Lucky Coin is held, and
	# the first weighted artifact in the pool is warm_blanket.
	var loot: Variant = _state.call("open_chest", func() -> float: return 0.0)
	_check(loot is Dictionary, "open_chest() returns loot when a chest is owed")
	if loot is Dictionary:
		var dictionary := loot as Dictionary
		_check(String(dictionary.get("rarity", "")) == "rare", "lucky chest rolls Rare+")
		_check(
			String(dictionary.get("artifactId", "")) == "warm_blanket",
			"deterministic artifact pick (%s)" % str(dictionary.get("artifactId"))
		)
	_check(
		(_game().get("artifacts", []) as Array).has("warm_blanket"),
		"the artifact reached the inventory"
	)
	_check(not bool(_state.get("pending_chest")), "the chest right is spent")
	_check(
		_state.call("open_chest", func() -> float: return 0.0) == null,
		"a second open_chest() grants nothing"
	)


func _test_chest_reveal_locales() -> void:
	_set_locale("en")
	_seed(_doc(7, ["lucky_coin"], true))
	var chest: Node = await _mount(CHEST_SCENE)
	if chest == null:
		return
	var stage := chest.find_child("StageHit", true, false) as Button
	_check(stage != null, "the whole closed stage is one tap target")
	if stage == null:
		await _unmount(chest)
		return
	var opened: Array = []
	chest.connect("opened", func(result: Variant) -> void: opened.append(result))
	stage.pressed.emit()
	var revealed: bool = await _wait_until(
		func() -> bool: return opened.size() > 0, 5000
	)
	_check(revealed, "the shake tween ends in an opened() emission")
	if not revealed:
		_set_locale("en")
		await _unmount(chest)
		return
	await _sleep_ms(450)  # let the reveal pop-in finish
	_check(not chest.get_node("ClosedStage").visible, "closed stage leaves the screen")
	_check(chest.get_node("RevealStage").visible, "reveal stage takes over")
	_check(not bool(_state.get("pending_chest")), "opening spends the chest right")
	var granted: bool = not (_game().get("artifacts", []) as Array).is_empty() \
		or not (_game().get("cosmetics", []) as Array).is_empty()
	_check(granted, "an artifact or cosmetic was granted")

	var loot: Dictionary = opened[0] as Dictionary
	var rarity: String = String(loot.get("rarity", ""))
	_check(rarity in ["common", "rare", "epic"], "loot carries a rarity")
	var is_artifact: bool = loot.get("artifactId") != null
	var id: StringName = StringName(
		str(loot.get("artifactId") if is_artifact else loot.get("cosmeticId"))
	)
	var english_name: String = str(ArtifactsMeta.item_meta(id).get("name", ""))

	for locale: String in LOCALES:
		_set_locale(locale)
		await process_frame
		var title := chest.find_child("Title", true, false) as ScreenTitle
		_check(
			title != null
			and title.get_node("TitleRow/TitleLabel").text == str(TITLES[locale]),
			"%s chest title translated (%s)" % [
				locale, title.get_node("TitleRow/TitleLabel").text if title != null else "?",
			]
		)
		var ribbon := chest.find_child("RarityLabel", true, false) as Label
		var expected_ribbon: String = tr(str(RARITY_KEYS[rarity])).to_upper()
		_check(
			ribbon != null and ribbon.text == expected_ribbon,
			"%s rarity ribbon localized uppercase (%s)" % [
				locale, ribbon.text if ribbon != null else "?",
			]
		)
		var name_label := chest.find_child("ItemName", true, false) as Label
		_check(
			name_label != null and not _text(chest, "ItemName").is_empty(),
			"%s item name rendered" % locale
		)
		if locale != "en":
			_check(
				_text(chest, "ItemName") != english_name,
				"%s item name is translated (%s)" % [locale, _text(chest, "ItemName")]
			)
		var category := chest.find_child("ItemCategory", true, false) as Label
		var expected_category: String = (
			str(UTILITIES_CATEGORY[locale]) if is_artifact else str(CHARM_CATEGORY[locale])
		)
		_check(
			category != null and _text(chest, "ItemCategory") == expected_category,
			"%s item category localized (%s)" % [
				locale, _text(chest, "ItemCategory"),
			]
		)
		var flavor := chest.find_child("Flavor", true, false) as Label
		_check(
			flavor != null and not _text(chest, "Flavor").is_empty(),
			"%s flavor text rendered" % locale
		)
		var take := chest.find_child("TakeButton", true, false) as PixelButton
		_check(
			take != null and take.get_node("Label").text == str(TAKE_LABELS[locale]),
			"%s Take item button translated (%s)" % [
				locale, take.get_node("Label").text if take != null else "?",
			]
		)
	_set_locale("en")
	await _unmount(chest)


func _test_take_item_navigation() -> void:
	_set_locale("en")
	_clear_history()
	_seed(_doc(7, [], true))
	var chest: Node = await _mount(CHEST_SCENE)
	if chest == null:
		return
	var first_id: int = chest.get_instance_id()

	# With history: "Take item" goes back to the screen the router left.
	_router.call("go_to", Routes.scene_path(Routes.CHEST))
	var navigated: bool = await _await_idle()
	_check(navigated, "router swaps to a second Chest instance")
	_check(bool(_router.call("can_go_back")), "history exists before back()")
	var current: Node = current_scene
	_check(
		current != null and current.get_instance_id() != first_id,
		"a fresh Chest instance is on top"
	)
	if current != null and current.get_instance_id() != first_id:
		if _press(current, "TakeButton"):
			var reported: String = String(current.get("last_navigation"))
			var back_done: bool = await _await_idle()
			_check(back_done, "Take item with history runs back()")
			_check(
				current_scene != null
				and current_scene.scene_file_path == Routes.scene_path(Routes.CHEST),
				"back() returns to the previous Chest"
			)
			_check(not bool(_router.call("can_go_back")), "back() empties the history")
			_check(reported == "back", "the screen reported the back() navigation")

	# Without history: the screen dismisses to the now-available Home route.
	var survivor: Node = current_scene
	if survivor != null and _press(survivor, "TakeButton"):
		var requested: String = String(survivor.get("last_navigation"))
		var home_done: bool = await _await_idle()
		_check(home_done, "Take item completes the Home transition")
		_check(
			requested == Routes.scene_path(Routes.START_HOME),
			"Take item without history dismisses to Home"
		)
		_check(
			current_scene != null
			and current_scene.scene_file_path == Routes.scene_path(Routes.START_HOME),
			"Take item lands on Home"
		)
	await _unmount(survivor)
	_clear_history()


# --- death ---------------------------------------------------------------

func _test_death_fallback() -> void:
	_set_locale("en")
	_clear_history()
	_seed(_doc_no_hero())
	var death: Node = await _mount(DEATH_SCENE)
	if death == null:
		return
	var fallback: Node = death.find_child("Fallback", true, false)
	_check(fallback != null, "no hero shows the fallback panel")
	_check(death.find_child("Sheet", true, false) == null, "no sheet without a hero")
	if fallback != null:
		_check(
			_text(fallback, "Hint") == str(DEATH_TITLE["en"]),
			"fallback hint uses the localized msgid (%s)" % _text(fallback, "Hint")
		)
		if _press(fallback, "BackButton"):
			var requested: String = String(death.get("last_navigation"))
			var arrived: bool = await _await_idle()
			_check(arrived, "Back completes its Home transition")
			_check(
				requested == Routes.scene_path(Routes.START_HOME),
				"Back dismisses to Home"
			)
	await _unmount(death)


func _test_death_phoenix_feather() -> void:
	_set_locale("en")
	_clear_history()
	_seed(_doc(0, ["phoenix_feather"], false))
	var death: Node = await _mount(DEATH_SCENE)
	if death == null:
		return
	_check(death.find_child("Sheet", true, false) != null, "death sheet builds with a hero")
	var tether: Button = death.find_child("TetherButton", true, false) as Button
	_check(tether != null, "gold plate hotspot exists")
	if tether != null:
		_check(
			tether.text == "USE PHOENIX FEATHER",
			"gold plate offers the feather (%s)" % tether.text
		)
		_check(
			_text(death, "SheetTitle") == str(DEATH_TITLE["en"]),
			"title repainted with the localized msgid (%s)" % _text(death, "SheetTitle")
		)
		_check(
			_text(death, "StatusLine") == str(DEATH_STATUS["en"]),
			"status line rebuilt from the localized parts (%s)" % _text(death, "StatusLine")
		)
		tether.pressed.emit()
		var requested: String = String(death.get("last_navigation"))
		var arrived: bool = await _await_idle()
		_check(arrived, "phoenix revive completes its Home transition")
		_check(int(_state.get("hp")) == 3, "the feather resurrects at RESURRECT_HP")
		_check(
			not (_game().get("artifacts", []) as Array).has("phoenix_feather"),
			"the feather is consumed"
		)
		_check(
			requested == Routes.scene_path(Routes.START_HOME),
			"phoenix revive dismisses to Home"
		)
	await _unmount(death)


func _test_death_let_go() -> void:
	_set_locale("en")
	_clear_history()
	_seed(_doc(0, ARTEFACTS, false))
	var death: Node = await _mount(DEATH_SCENE)
	if death == null:
		return
	var let_go: Button = death.find_child("LetGoButton", true, false) as Button
	_check(let_go != null, "wood plate hotspot exists")
	if let_go != null:
		_check(let_go.text == "LET GO", "wood plate reads LET GO (%s)" % let_go.text)
		let_go.pressed.emit()
		var requested: String = String(death.get("last_navigation"))
		var arrived: bool = await _await_idle()
		_check(arrived, "Let go completes its new-hero transition")
		_check(_state.get("hero") != null, "Let go summons a new hero")
		_check(int(_state.get("hp")) == 7, "the new hero starts at full HP")
		var hero: Dictionary = _game().get("hero", {}) as Dictionary
		_check(int(hero.get("level", 99)) == 1, "the new hero starts at level 1")
		_check(
			(_game().get("artifacts", []) as Array).size() == 2,
			"death penalty keeps half of the artifacts (%d left)" % (
				(_game().get("artifacts", []) as Array).size()
			)
		)
		var ceremony: String = Routes.scene_path(Routes.HERO_CEREMONY)
		_check(ResourceLoader.exists(ceremony), "HeroCeremony is available")
		_check(
			requested == ceremony
			and current_scene != null
			and current_scene.scene_file_path == ceremony,
			"Let go dismisses to HeroCeremony"
		)
	await _unmount(death)


func _test_death_to_resurrection() -> void:
	_set_locale("en")
	_clear_history()
	_seed(_doc(0, [], false))
	var death: Node = await _mount(DEATH_SCENE)
	if death == null:
		return
	var tether: Button = death.find_child("TetherButton", true, false) as Button
	_check(
		tether != null and tether.text == "SOUL TETHER",
		"without a feather the gold plate offers Soul Tether"
	)
	if tether != null:
		tether.pressed.emit()
		# The screen is freed by the swap, so read its request before waiting.
		var requested: String = String(death.get("last_navigation"))
		var arrived: bool = await _await_idle()
		_check(arrived, "Soul Tether starts a transition")
		_check(
			current_scene != null
			and current_scene.scene_file_path == Routes.scene_path(Routes.RESURRECTION),
			"the router lands on Resurrection.tscn"
		)
		_check(
			requested == Routes.scene_path(Routes.RESURRECTION),
			"the death screen reported the tether route"
		)
	await _unmount(current_scene)
	_clear_history()


# --- soul tether ---------------------------------------------------------

func _ready_for_tap(screen: Node) -> bool:
	return bool(screen.call("is_ready_for_tap"))


func _tap_round(screen: Node, cursor: float) -> void:
	screen.call(
		"force_zone_and_cursor_for_test",
		{"startPct": 40.0, "widthPct": 25.0},
		cursor
	)
	screen.call("trigger_tap_for_test")


func _test_resurrection_win() -> void:
	_set_locale("en")
	_clear_history()
	_seed(_doc(0, [], false))
	var screen: Node = await _mount(RESURRECTION_SCENE)
	if screen == null:
		return
	_check(
		await _wait_until(func() -> bool: return _ready_for_tap(screen)),
		"round 1 starts sweeping immediately"
	)

	# Two hits and one miss = 2/3, the win threshold.
	_tap_round(screen, 0.5)
	_check(
		await _wait_until(
			func() -> bool: return (
				int(screen.get("round_index")) == 1 and _ready_for_tap(screen)
			)
		),
		"round 2 begins after the 0.4 s pause"
	)
	_tap_round(screen, 0.5)
	_check(
		await _wait_until(
			func() -> bool: return (
				int(screen.get("round_index")) == 2 and _ready_for_tap(screen)
			)
		),
		"round 3 begins after the 0.4 s pause"
	)
	_tap_round(screen, 0.95)
	var decided: bool = await _wait_until(
		func() -> bool: return String(screen.get("phase")) == "won"
	)
	_check(decided, "2 hits out of 3 wins the tether")
	_check(int(_state.get("hp")) == 3, "a win resurrects the hero at 3 HP")
	_check(
		_game().get("lastResurrectionAt", null) != null,
		"a win stamps lastResurrectionAt"
	)
	_check(
		_text(screen, "HintLabel") == "The tether holds. The hero returns.",
		"parchment shows the success verdict (%s)" % _text(screen, "HintLabel")
	)
	_check(
		_text(screen, "PlateLabel") == "Continue",
		"gold plate shows Continue (%s)" % _text(screen, "PlateLabel")
	)
	screen.call("finish_for_tap")
	var requested: String = String(screen.get("last_navigation"))
	var arrived: bool = await _await_idle()
	_check(arrived, "the win verdict completes its Home transition")
	_check(
		requested == Routes.scene_path(Routes.START_HOME),
		"the win verdict dismisses to Home"
	)
	await _unmount(screen)


func _test_resurrection_loss() -> void:
	_set_locale("en")
	_clear_history()
	_seed(_doc(0, ARTEFACTS, false))
	var screen: Node = await _mount(RESURRECTION_SCENE)
	if screen == null:
		return
	_check(
		await _wait_until(func() -> bool: return _ready_for_tap(screen)),
		"the losing run starts too"
	)

	# Three misses break the tether; the screen must NOT replace the hero on
	# its own (RN only shows the verdict until the player picks New hero).
	for index: int in range(3):
		if index > 0:
			var ready: bool = await _wait_until(
				func() -> bool: return (
					int(screen.get("round_index")) == index and _ready_for_tap(screen)
				)
			)
			_check(ready, "round %d begins after the pause" % (index + 1))
		_tap_round(screen, 0.999)
	var decided: bool = await _wait_until(
		func() -> bool: return String(screen.get("phase")) == "lost"
	)
	_check(decided, "0 hits out of 3 breaks the tether")
	_check(
		_text(screen, "HintLabel") == "The tether breaks.",
		"parchment shows the failure verdict (%s)" % _text(screen, "HintLabel")
	)
	_check(
		_text(screen, "PlateLabel") == "Summon a new hero",
		"gold plate offers a new hero (%s)" % _text(screen, "PlateLabel")
	)
	_check(_state.get("hero") != null, "the loss alone does not replace the hero")
	_check(int(_state.get("hp")) == 0, "the loss alone does not resurrect")

	screen.call("finish_for_tap")
	var requested: String = String(screen.get("last_navigation"))
	var arrived: bool = await _await_idle()
	_check(arrived, "the loss verdict completes its new-hero transition")
	_check(_state.get("hero") != null, "the verdict summons a new hero")
	_check(int(_state.get("hp")) == 7, "the new hero starts at full HP")
	_check(
		(_game().get("artifacts", []) as Array).size() == 2,
		"the new hero inherits the 50% artifact penalty"
	)
	var ceremony: String = Routes.scene_path(Routes.HERO_CEREMONY)
	_check(
		requested == ceremony
		and current_scene != null
		and current_scene.scene_file_path == ceremony,
		"the loss verdict dismisses to HeroCeremony"
	)
	await _unmount(screen)


func _test_resurrection_locales() -> void:
	_clear_history()
	_seed(_doc(0, [], false))
	var screen: Node = await _mount(RESURRECTION_SCENE)
	if screen == null:
		return
	await _wait_until(func() -> bool: return _ready_for_tap(screen))

	for locale: String in LOCALES:
		_set_locale(locale)
		await process_frame
		_check(
			_text(screen, "SignLabel") == str(SIGN_TITLE[locale]),
			"%s sign title localized (%s)" % [locale, _text(screen, "SignLabel")]
		)
		_check(
			_text(screen, "HintLabel") == str(SOUL_HINT[locale]),
			"%s hint localized (%s)" % [locale, _text(screen, "HintLabel")]
		)
		_check(
			_text(screen, "PlateLabel") == str(SOUL_PLATE[locale]),
			"%s plate label localized (%s)" % [locale, _text(screen, "PlateLabel")]
		)
		_check(
			_text(screen, "RoundLabel") == str(SOUL_ROUND[locale]),
			"%s round text localized (%s)" % [locale, _text(screen, "RoundLabel")]
		)
	_set_locale("en")
	await _unmount(screen)


func _test_death_status_localization() -> void:
	# The status line and the sheet title are composed, so they get their own
	# three-locale pass on a live sheet.
	_clear_history()
	_seed(_doc(0, [], false))
	var death: Node = await _mount(DEATH_SCENE)
	if death == null:
		return
	for locale: String in LOCALES:
		_set_locale(locale)
		await process_frame
		_check(
			_text(death, "SheetTitle") == str(DEATH_TITLE[locale]),
			"%s death title localized (%s)" % [locale, _text(death, "SheetTitle")]
		)
		_check(
			_text(death, "StatusLine") == str(DEATH_STATUS[locale]),
			"%s death status localized (%s)" % [locale, _text(death, "StatusLine")]
		)
		var tether: Button = death.find_child("TetherButton", true, false) as Button
		_check(
			tether != null and tether.text == tr("SOUL TETHER"),
			"%s gold plate label localized (%s)" % [
				locale, tether.text if tether != null else "?",
			]
		)
	_set_locale("en")
	await _unmount(death)


# --- visual proof --------------------------------------------------------

func _read_capture_arg() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	if arguments.is_empty() or arguments[0] != "capture":
		return
	if arguments.size() > 1:
		_capture_dir = arguments[1]
	else:
		_capture_dir = OS.get_environment("HOME").path_join(
			".cache/opencode-scratch/screens_batch_b_preview"
		)
	var error: Error = DirAccess.make_dir_recursive_absolute(_capture_dir)
	_check(error == OK, "capture directory can be created")


func _capture_screens() -> void:
	if _capture_dir.is_empty():
		return
	_clear_history()
	for locale: String in LOCALES:
		_set_locale(locale)
		_seed(_doc(7, [], true))
		var chest: Node = await _mount(CHEST_SCENE)
		await process_frame
		await _capture("chest_closed_" + _locale_file_tag(locale))
		await _unmount(chest)

	for locale: String in LOCALES:
		_set_locale(locale)
		_seed(_doc(7, ["lucky_coin"], true))
		var chest: Node = await _mount(CHEST_SCENE)
		var loot: Variant = _state.call(
			"open_chest", func() -> float: return 0.0
		)
		chest.set("loot", loot)
		chest.call("_show_reveal")
		await _sleep_ms(450)
		await _capture("chest_reveal_" + _locale_file_tag(locale))
		await _unmount(chest)

	for locale: String in LOCALES:
		_set_locale(locale)
		_seed(_doc(0, [], false))
		var death: Node = await _mount(DEATH_SCENE)
		await process_frame
		await _capture("death_" + _locale_file_tag(locale))
		await _unmount(death)

	for locale: String in LOCALES:
		_set_locale(locale)
		_seed(_doc(0, [], false))
		var tether: Node = await _mount(RESURRECTION_SCENE)
		await _wait_until(func() -> bool: return _ready_for_tap(tether))
		tether.call(
			"force_zone_and_cursor_for_test", {"startPct": 40.0, "widthPct": 25.0}, 0.5
		)
		await process_frame
		await _capture("resurrection_" + _locale_file_tag(locale))
		await _unmount(tether)
	_set_locale("en")


func _locale_file_tag(locale: String) -> String:
	return locale.replace("-", "_")


func _capture(file_stem: String) -> void:
	await RenderingServer.frame_post_draw
	var names: Array[String] = []
	for child: Node in get_root().get_children():
		names.append(String(child.name) + ("*" if child == current_scene else ""))
	print("screens_batch_b_smoke: root children at %s: %s" % [file_stem, names])
	var control := current_scene as Control
	if control != null:
		print(
			"screens_batch_b_smoke: %s scene size=%s" % [file_stem, control.size]
		)
		_debug_children(control, 2)
	var image: Image = get_root().get_texture().get_image()
	_check(image != null, "captured a frame for " + file_stem)
	if image == null:
		return
	var path: String = _capture_dir.path_join(file_stem + ".png")
	var error: Error = image.save_png(path)
	_check(error == OK, "saved " + file_stem + ".png")
	_check(_image_has_content(image), file_stem + ".png is not blank")
	print(
		"screens_batch_b_smoke: %s %dx%d" % [path, image.get_width(), image.get_height()]
	)


func _debug_children(node: Node, depth: int, indent: String = "    ") -> void:
	if depth <= 0:
		return
	for child: Node in node.get_children():
		var child_control := child as Control
		if child_control == null or not child_control.visible:
			continue
		print(
			"%s%s pos=%s size=%s" % [
				indent, child_control.name, child_control.position, child_control.size,
			]
		)
		_debug_children(child_control, depth - 1, indent + "  ")


func _image_has_content(image: Image) -> bool:
	if image.get_width() <= 0 or image.get_height() <= 0:
		return false
	var colors: Dictionary = {}
	for y: int in range(0, image.get_height(), 8):
		for x: int in range(0, image.get_width(), 8):
			colors[image.get_pixel(x, y).to_rgba32()] = true
			if colors.size() >= 12:
				return true
	return false


func _remove_tree(directory: String) -> void:
	for child: String in DirAccess.get_directories_at(directory):
		_remove_tree(directory.path_join(child))
	for file: String in DirAccess.get_files_at(directory):
		DirAccess.remove_absolute(directory.path_join(file))
	DirAccess.remove_absolute(directory)
