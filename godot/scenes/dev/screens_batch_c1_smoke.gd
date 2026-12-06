extends SceneTree
## Smoke test for gameplay screens batch C1: Inventory, Journal, Mosaic,
## Heroes and Art Gallery.
##
## Headless:
##   ~/.local/bin/godot --headless --path godot \
##     --script res://scenes/dev/screens_batch_c1_smoke.gd
##
## With screenshots (needs a real renderer, e.g. Xvfb):
##   LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a ~/.local/bin/godot --path godot \
##     --resolution 360x640 --fixed-fps 60 \
##     --script res://scenes/dev/screens_batch_c1_smoke.gd \
##     -- capture [absolute_output_dir]
##
## The test seeds GameState in memory and points SaveService/SecureStore at a
## throwaway cache directory, so real user:// progress is never touched. It
## drives all five screens through en / ru / zh-Hans, exercises every row
## action and filter, rewrites a BAD night with the hourglass, writes a share
## PNG and asserts the manifest-driven art wall has no missing assets.

const Actions := preload("res://core/actions.gd")
const Types := preload("res://core/types.gd")
const Clock := preload("res://core/time.gd")

const VIEWPORT_SIZE := Vector2(360.0, 640.0)
const INVENTORY_PATH := "res://scenes/inventory/Inventory.tscn"
const JOURNAL_PATH := "res://scenes/journal/Journal.tscn"
const MOSAIC_PATH := "res://scenes/mosaic/Mosaic.tscn"
const HEROES_PATH := "res://scenes/heroes/Heroes.tscn"
const ART_GALLERY_PATH := "res://scenes/art_gallery/ArtGallery.tscn"
const MANIFEST_PATH := "res://assets/manifest.json"
const MANIFEST_SECTIONS: Array[String] = ["sprites", "sprites_1bit", "backgrounds", "icons"]
const HERO_TYPES: Array[String] = [
	"monk", "ranger", "druid", "rogue", "knight",
	"paladin", "ninja", "mage", "warlock",
]

var _checks: int = 0
var _failures: int = 0
var _sandbox: String = ""
var _capture_dir: String = ""
var _original_locale: String = ""
var _screen: Control = null
var _nav_routes: Array[StringName] = []


func _init() -> void:
	_sandbox = OS.get_cache_dir().path_join(
		"opencode-scratch/screens-batch-c1-smoke/run-%d-%d" % [
			OS.get_process_id(), Time.get_ticks_usec(),
		]
	)
	if DirAccess.make_dir_recursive_absolute(_sandbox.path_join("autoloads")) != OK:
		printerr("screens_batch_c1_smoke: cannot create sandbox ", _sandbox)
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
	_original_locale = TranslationServer.get_locale()
	# The Locale autoload applies the persisted user://locale.cfg choice during
	# its own _ready, so the ambient locale here is whatever the last manual run
	# left behind. Screens build their strings from it, so pin English before
	# spawning anything; each test below still switches explicitly.
	_set_locale("en")
	_read_capture_arg()

	await _test_inventory()
	await _test_journal()
	await _test_mosaic()
	await _test_heroes()
	await _test_art_gallery()
	if not _capture_dir.is_empty():
		await _capture_screens()

	_set_locale(_original_locale)
	await process_frame
	await _cleanup()
	if _failures == 0:
		print("screens_batch_c1_smoke: PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("screens_batch_c1_smoke: FAILED (%d/%d checks failed)" % [_failures, _checks])
		quit(1)


func _read_capture_arg() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	if arguments.is_empty() or arguments[0] != "capture":
		return
	if arguments.size() > 1:
		_capture_dir = arguments[1]
	else:
		_capture_dir = OS.get_environment("HOME").path_join(
			".cache/opencode-scratch/screens_batch_c1_preview"
		)
	var error: Error = DirAccess.make_dir_recursive_absolute(_capture_dir)
	_check(error == OK, "capture directory can be created")


# --- fixtures ---------------------------------------------------------------


func _seed(game_patch: Dictionary, meta_patch: Dictionary = {}) -> void:
	var game_state := get_root().get_node_or_null("GameState")
	if game_state == null:
		_check(false, "GameState autoload exists")
		return
	if not bool(game_state.get("is_hydrated")):
		game_state.call("hydrate")
	var store: Dictionary = Actions.save_fields(Types.initial_store())
	for key: Variant in game_patch:
		store.game[key] = game_patch[key]
	for key: Variant in meta_patch:
		store.meta[key] = meta_patch[key]
	game_state.set("_state", store)
	game_state.emit_signal(&"changed")


func _game() -> Dictionary:
	var game_state := get_root().get_node_or_null("GameState")
	if game_state == null:
		return {}
	return game_state.state.game as Dictionary


func _equipped(slot: String) -> String:
	var equipped: Dictionary = _game().get("equipped", {}) as Dictionary
	var value: Variant = equipped.get(slot, null)
	return "" if value == null else String(value)


func _night(
	date: String, bed: Variant, wake: Variant, score: float,
	outcome: String, hp_delta: int, pixel: String
) -> Dictionary:
	return {
		"date": date,
		"bedTime": bed,
		"wakeTime": wake,
		"score": score,
		"outcome": outcome,
		"hpDelta": hp_delta,
		"pixel": pixel,
	}


func _today_utc() -> String:
	return Clock.today_date(floori(Time.get_unix_time_from_system() * 1000.0))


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


func _same_ids(actual: PackedStringArray, expected: Array) -> bool:
	if actual.size() != expected.size():
		return false
	for index: int in range(expected.size()):
		if actual[index] != String(expected[index]):
			return false
	return true


func _row_text(inventory: InventoryScreen, id: String, label_name: String) -> String:
	var row := inventory.find_child("Item_%s" % id, true, false) as Button
	if row == null:
		return ""
	var label := row.find_child(label_name, true, false) as Label
	return label.text if label != null else ""


# --- Inventory --------------------------------------------------------------


func _test_inventory() -> void:
	_seed({
		"artifacts": [
			"iron_armor", "iron_armor", "coffee_amulet", "hourglass",
			"lucky_coin", "phoenix_feather",
		],
		"cosmetics": ["cosmetic_hat", "cosmetic_aura"],
		"nights": [_night(_today_utc(), 690, 1140, 40.0, "BAD", -1, "BLACK")],
	})
	_screen = _spawn(INVENTORY_PATH)
	await process_frame
	await process_frame
	var inventory := _screen as InventoryScreen
	_check(inventory != null, "Inventory scene instantiates")

	_check(
		_same_ids(inventory.get_item_row_ids(), [
			"iron_armor", "coffee_amulet", "hourglass", "lucky_coin",
			"phoenix_feather", "cosmetic_hat", "cosmetic_aura",
		]),
		"all-items view lists five artifacts and two cosmetics"
	)
	_check(inventory.get_ribbon_text() == "ITEMS", "ribbon starts at ITEMS")
	_check(
		_row_text(inventory, "iron_armor", "ItemName") == "IRON ARMOR",
		"item name is uppercased"
	)
	_check(
		_row_text(inventory, "iron_armor", "CountLabel") == "x2",
		"duplicate items show a count"
	)

	inventory.toggle_section("armor")
	_check(inventory.get_section() == "armor", "armor filter selected")
	_check(_same_ids(inventory.get_item_row_ids(), ["iron_armor"]), "armor filter rows")
	_check(inventory.get_ribbon_text() == "ARMOR", "armor ribbon")
	inventory.toggle_section("armor")
	_check(inventory.get_section() == null, "armor filter clears")
	_check(inventory.get_item_row_ids().size() == 7, "clearing filter restores rows")

	inventory.toggle_section("utilities")
	_check(
		_same_ids(inventory.get_item_row_ids(), [
			"coffee_amulet", "hourglass", "lucky_coin", "phoenix_feather",
		]),
		"utilities filter rows"
	)
	_check(inventory.get_ribbon_text() == "UTILITIES", "utilities ribbon")
	inventory.toggle_section("utilities")

	inventory.toggle_section("charm")
	_check(
		_same_ids(inventory.get_item_row_ids(), ["cosmetic_hat", "cosmetic_aura"]),
		"charm filter only cosmetics"
	)
	_check(inventory.get_ribbon_text() == "CHARM", "charm ribbon")
	inventory.toggle_section("charm")

	_check(inventory.press_item("iron_armor"), "armor row press handled")
	_check(_equipped("armor") == "iron_armor", "armor equips")
	_check(inventory.get_slot_text("armor") == "Iron Armor", "slot shows equipped armor")
	_check(
		_row_text(inventory, "iron_armor", "EquippedBadge") == "EQUIPPED",
		"equipped row shows the badge"
	)
	_check(inventory.press_item("iron_armor"), "equipped armor row press handled")
	_check(_equipped("armor") == "", "armor unequips")

	_check(inventory.press_item("coffee_amulet"), "utility row press handled")
	_check(_equipped("utilities") == "coffee_amulet", "utility equips")
	_check(inventory.press_item("coffee_amulet"), "equipped utility row press handled")
	_check(_equipped("utilities") == "", "utility unequips")

	inventory.toggle_section("charm")
	_check(inventory.press_item("cosmetic_hat"), "charm row press handled")
	_check(_equipped("charm") == "cosmetic_hat", "cosmetic equips into charm")
	_check(inventory.press_item("cosmetic_hat"), "equipped charm row press handled")
	_check(_equipped("charm") == "", "cosmetic unequips")
	inventory.toggle_section("charm")

	# Leave a multi-word hat equipped so the slot caption has to wrap with the
	# Russian and Chinese names below (the third slot used to clip both sides).
	_check(inventory.press_item("cosmetic_hat"), "cosmetic re-equips for the wrap check")
	_check(_equipped("charm") == "cosmetic_hat", "charm stays equipped")

	_check(inventory.press_item("hourglass"), "hourglass row press handled")
	_check(inventory.is_toast_visible(), "hourglass toast is visible")
	_check(inventory.get_toast_text() == "Night upgraded to GOOD!", "hourglass toast text")
	var nights: Array = _game().get("nights", []) as Array
	_check(String((nights[0] as Dictionary).outcome) == "GOOD", "hourglass rewrites the night")
	_check(
		not (_game().get("artifacts", []) as Array).has("hourglass"),
		"hourglass is consumed"
	)

	_set_locale("ru")
	await process_frame
	_check(inventory.get_ribbon_text() == "ПРЕДМЕТЫ", "inventory ribbon is Russian")
	var armor_slot := inventory.find_child("SlotLabel", true, false) as Label
	_check(armor_slot != null and armor_slot.text == "БРОНЯ", "armor slot label is Russian")
	_check(
		_row_text(inventory, "iron_armor", "ItemName") == "ЖЕЛЕЗНАЯ БРОНЯ",
		"item name is Russian"
	)
	_check(
		inventory.get_slot_text("charm") == "Шляпа авантюриста",
		"charm slot shows the full Russian name"
	)
	var charm_column := inventory.find_child("Slot_charm", true, false) as Control
	var charm_caption := charm_column.find_child("SlotValue", true, false) as Label
	_check(
		charm_caption != null
		and charm_caption.autowrap_mode == TextServer.AUTOWRAP_WORD_SMART,
		"slot caption wraps words"
	)
	_check(charm_caption != null and not charm_caption.clip_text, "slot caption is not clipped")
	_check(
		charm_caption != null and charm_caption.size.y >= 20.0,
		"slot caption reserves two lines"
	)
	_set_locale("zh-Hans")
	await process_frame
	_check(inventory.get_ribbon_text() == "物品", "inventory ribbon is Chinese")
	_check(armor_slot != null and armor_slot.text == "护甲", "armor slot label is Chinese")
	_check(_row_text(inventory, "iron_armor", "ItemName") == "铁甲", "item name is Chinese")
	_check(
		inventory.get_slot_text("charm") == "冒险家帽子",
		"charm slot shows the full Chinese name"
	)
	_set_locale("en")
	await process_frame
	_check(inventory.get_ribbon_text() == "ITEMS", "inventory ribbon returns to English")

	_seed({"artifacts": [], "cosmetics": []})
	await process_frame
	_check(inventory.get_item_row_ids().is_empty(), "empty bag has no rows")
	var empty := inventory.find_child("EmptyLabel", true, false) as Label
	_check(empty != null and empty.visible, "empty bag shows the empty state")
	_despawn()


# --- Journal ----------------------------------------------------------------


func _test_journal() -> void:
	var showcase: Array = [
		_night("2026-12-01", 690, 1140, 96.0, "PERFECT", 1, "GOLD"),
		_night("2026-12-02", 690, 1140, 42.0, "BAD", -1, "BLACK"),
		_night("2026-12-03", null, null, 0.0, "MISSED", 0, "BLACK"),
	]
	_seed({"nights": showcase})
	_screen = _spawn(JOURNAL_PATH)
	await process_frame
	await process_frame
	var journal := _screen as JournalScreen
	_check(journal != null, "Journal scene instantiates")
	_check(journal.get_card_count() == 3, "journal lists every night")
	_check(not journal.is_empty_state_visible(), "journal hides the empty state")

	_check(journal.get_card_text(0, "DateLabel") == "2026-12-03", "newest night first")
	_check(journal.get_card_text(0, "OutcomeLabel") == "MISSED", "MISSED outcome label")
	_check(
		journal.get_card_text(0, "TimesLabel") == "No check-in recorded",
		"missed night has no clock range"
	)
	_check(journal.get_card_dot_color(0) == Color("231f20"), "missed dot is black")

	_check(journal.get_card_text(1, "DateLabel") == "2026-12-02", "second night is BAD")
	_check(journal.get_card_text(1, "OutcomeLabel") == "BAD", "BAD outcome label")
	_check(journal.get_card_text(1, "ScoreLabel") == "Score: 42", "BAD score")
	_check(journal.get_card_text(1, "HpLabel") == "-1 HP", "negative HP delta")
	_check(journal.get_card_dot_color(1) == Color("231f20"), "BAD dot is black")

	_check(journal.get_card_text(2, "DateLabel") == "2026-12-01", "oldest night last")
	_check(journal.get_card_text(2, "OutcomeLabel") == "PERFECT", "PERFECT outcome label")
	_check(
		journal.get_card_text(2, "TimesLabel") == "23:30 - 07:00 · 7h 30m",
		"clock range and duration"
	)
	_check(journal.get_card_text(2, "ScoreLabel") == "Score: 96", "PERFECT score")
	_check(journal.get_card_text(2, "HpLabel") == "+1 HP", "positive HP delta")
	_check(journal.get_card_dot_color(2) == Color("f2b63d"), "PERFECT dot is gold")

	_seed({"nights": []})
	await process_frame
	_check(journal.get_card_count() == 0, "empty journal has no cards")
	_check(journal.is_empty_state_visible(), "empty journal shows the empty state")
	_check(
		journal.get_empty_text() == "No nights recorded yet. Your story starts tonight!",
		"empty journal text"
	)

	_seed({"nights": showcase})
	await process_frame
	_set_locale("zh-Hans")
	await process_frame
	_check(journal.get_card_text(0, "OutcomeLabel") == "未记录", "journal outcome is Chinese")
	_check(journal.get_card_text(1, "ScoreLabel") == "评分：42", "journal score is Chinese")
	_check(journal.get_empty_text() != "", "empty text stays translated")
	_set_locale("en")
	await process_frame
	_despawn()


# --- Mosaic -----------------------------------------------------------------


func _test_mosaic() -> void:
	_seed({
		"window": Types.sleep_window(690, 1140),
		"hero": Types.hero("knight", "Knight", 5, 0),
		"onboardingDone": true,
		"perfectWeekStreak": 4,
		"nights": [
			_night("2026-11-28", 690, 1140, 92.0, "PERFECT", 1, "GOLD"),
			_night("2026-11-29", 720, 1140, 70.0, "GOOD", 0, "GRAY"),
			_night("2026-11-30", 750, 1140, 35.0, "BAD", -1, "BLACK"),
		],
	})
	_screen = _spawn(MOSAIC_PATH)
	await process_frame
	await process_frame
	var mosaic := _screen as MosaicScreen
	_check(mosaic != null, "Mosaic scene instantiates")
	var sheet := mosaic.get_sheet()
	_check(sheet != null, "mosaic sheet exists")
	_check(sheet.get_tile_count() == 3, "one tile per recorded night")
	_check(sheet.get_title_text() == "YEAR MOSAIC", "mosaic title is localized cover text")
	var plaques := sheet.get_plaque_texts()
	_check(plaques.size() == 3, "three stat plaques")
	_check(plaques[0] == "★ LV 5 ★", "level plaque")
	_check(plaques[1] == "STREAK\n4", "streak plaque")
	_check(plaques[2] == "PERFECT\n33%", "perfect percentage plaque")
	_check(
		_same_ids(sheet.get_legend_texts(), ["PERFECT", "GOOD", "BAD"]),
		"legend words are overlaid"
	)
	_check(sheet.get_share_text() == "SHARE", "share plate is overlaid")

	mosaic.share_dir = _sandbox.path_join("share")
	var share_path := ProjectSettings.globalize_path(mosaic.get_share_path())
	var status := mosaic.capture_share()
	_check(status == "saved", "share capture reports saved")
	_check(FileAccess.file_exists(share_path), "share PNG exists")
	var image := Image.new()
	var image_error := image.load(share_path)
	_check(image_error == OK, "share PNG loads")
	_check(
		image.get_width() > 0 and image.get_height() > image.get_width(),
		"share PNG is a portrait sheet"
	)
	_check(
		mosaic.is_status_visible() and mosaic.get_status_text() == "Mosaic saved for sharing",
		"share status toast"
	)
	_check(not mosaic.last_share_native, "desktop share falls back without the native plugin")
	var share_button := sheet.find_child("ShareButton", true, false) as Button
	_check(share_button != null, "share plate is tappable")
	if share_button != null:
		share_button.pressed.emit()
		_check(mosaic.last_share_status == "saved", "share plate triggers capture")

	_set_locale("ru")
	await process_frame
	plaques = sheet.get_plaque_texts()
	_check(sheet.get_title_text() == "МОЗАИКА ГОДА", "mosaic title is Russian")
	_check(plaques[0] == "★ УР 5 ★", "level plaque is Russian")
	_check(plaques[1] == "СЕРИЯ\n4", "streak plaque is Russian")
	_check(sheet.get_legend_texts()[0] == "ИДЕАЛЬНО", "legend is Russian")
	_check(sheet.get_share_text() == "ПОДЕЛИТЬСЯ", "share plate is Russian")
	_set_locale("zh-Hans")
	await process_frame
	_check(sheet.get_share_text() == "分享", "share plate is Chinese")
	_set_locale("en")
	await process_frame
	_despawn()


# --- Heroes -----------------------------------------------------------------


func _test_heroes() -> void:
	_seed({
		"window": Types.sleep_window(690, 1140),
		"hero": Types.hero("mage", "Mage", 2, 0),
		"onboardingDone": true,
	})
	_screen = _spawn(HEROES_PATH)
	await process_frame
	await process_frame
	var heroes := _screen as HeroesScreen
	_check(heroes != null, "Heroes scene instantiates")
	heroes.navigation_enabled = false
	_nav_routes = []
	heroes.nav_requested.connect(_on_nav_requested)
	_check(heroes.get_card_count() == 9, "nine hero cards")
	for hero_type: String in HERO_TYPES:
		_check(heroes.is_bust_loaded(hero_type), "%s bust is loaded" % hero_type)
	_check(heroes.is_current("mage"), "current hero is highlighted")
	_check(not heroes.is_current("knight"), "only the current hero is highlighted")
	_check(heroes.get_yours_text() == "YOURS", "YOURS tag is shown")

	var knight := heroes.get_card("knight")
	var knight_name := knight.find_child("NameLabel", true, false) as Label
	_check(knight_name != null and knight_name.text == "KNIGHT", "knight name label")
	var ranger := heroes.get_card("ranger")
	var ranger_condition := ranger.find_child("ConditionLabel", true, false) as Label
	_check(
		ranger_condition != null and ranger_condition.text == "8-9 h in bed",
		"duration condition label"
	)

	_check(heroes.get_nav_text("sleep") == "Sleep", "sleep nav label is English")
	_check(heroes.get_nav_text("hero") == "HERO", "hero nav label is English")
	_check(heroes.get_nav_text("settings") == "Settings", "settings nav label is English")
	heroes.press_nav("sleep")
	_check(
		_nav_routes.size() == 1 and _nav_routes[0] == Routes.START_HOME,
		"sleep nav routes home"
	)
	heroes.press_nav("settings")
	_check(
		_nav_routes.size() == 2 and _nav_routes[1] == Routes.SETTINGS,
		"settings nav routes to settings"
	)

	_set_locale("ru")
	await process_frame
	_check(knight_name != null and knight_name.text == "РЫЦАРЬ", "hero name is Russian")
	_check(heroes.get_yours_text() == "ВАШ", "YOURS tag is Russian")
	_check(heroes.get_nav_text("sleep") == "Спать", "sleep nav label is Russian")
	_check(heroes.get_nav_text("hero") == "ГЕРОЙ", "hero nav label is Russian")
	_check(heroes.get_nav_text("settings") == "Настройки", "settings nav label is Russian")
	_check(
		ranger_condition != null and ranger_condition.text == "8–9 ч в постели",
		"duration condition is Russian"
	)
	_set_locale("zh-Hans")
	await process_frame
	_check(knight_name != null and knight_name.text == "骑士", "hero name is Chinese")
	_check(heroes.get_nav_text("sleep") == "睡觉", "sleep nav label is Chinese")
	_check(heroes.get_nav_text("settings") == "设置", "settings nav label is Chinese")
	_set_locale("en")
	await process_frame
	_check(heroes.get_nav_text("sleep") == "Sleep", "sleep nav label returns to English")
	_check(heroes.get_nav_text("settings") == "Settings",
		"settings nav label returns to English")
	_despawn()


func _on_nav_requested(route: StringName) -> void:
	_nav_routes.append(route)


# --- Art Gallery ------------------------------------------------------------


func _test_art_gallery() -> void:
	_screen = _spawn(ART_GALLERY_PATH)
	await process_frame
	await process_frame
	var gallery := _screen as ArtGalleryScreen
	_check(gallery != null, "Art Gallery scene instantiates")
	_check(
		_same_ids(
			gallery.get_section_headings(),
			["Sprites", "Sprites 1-bit (e-ink)", "Scenes / Backgrounds", "Icons"]
		),
		"four manifest sections"
	)
	var manifest := _read_manifest()
	var expected_rows: int = 0
	for key: String in MANIFEST_SECTIONS:
		expected_rows += (manifest.get(key, {}) as Dictionary).size()
	_check(expected_rows > 0, "manifest has assets")
	_check(gallery.get_row_count() == expected_rows, "every manifest asset gets a row")
	_check(gallery.get_error_count() == 0, "no missing manifest textures")

	var audio := gallery.get_audio_rows()
	_check(audio.size() >= 4, "audio catalogue lists streams")
	var has_loop := false
	for line: String in audio:
		_check(line.contains(" · "), "audio row shows duration: %s" % line)
		has_loop = has_loop or line.contains("loop")
	_check(has_loop, "music rows are marked as loops")

	var eink_panel := gallery.find_child("Section_sprites_1bit", true, false) as PixelPanel
	_check(eink_panel != null, "1-bit section panel exists")
	if eink_panel != null:
		var preview := eink_panel.find_child("Preview", true, false) as Control
		_check(
			preview != null and preview.custom_minimum_size.y > 8.0,
			"1-bit preview reserves paper-backed height"
		)

	var body := gallery.find_child("Body", true, false) as Label
	_check(body != null and body.text.begins_with("QA wall"), "art wall intro")
	_set_locale("ru")
	await process_frame
	_check(body != null and body.text.begins_with("QA-стена"), "art wall intro is Russian")
	_set_locale("en")
	await process_frame
	_despawn()


func _read_manifest() -> Dictionary:
	if not FileAccess.file_exists(MANIFEST_PATH):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST_PATH))
	if parsed is Dictionary:
		return parsed as Dictionary
	return {}


# --- screenshots ------------------------------------------------------------


func _capture_screens() -> void:
	if DisplayServer.get_name() == "headless":
		print("screens_batch_c1_smoke: capture skipped under headless")
		return
	await _capture_inventory()
	await _capture_journal()
	await _capture_mosaic()
	await _capture_heroes()


func _capture_inventory() -> void:
	_seed({
		"artifacts": [
			"iron_armor", "coffee_amulet", "hourglass", "lucky_coin",
			"phoenix_feather", "warm_blanket", "night_watch",
		],
		"cosmetics": ["cosmetic_hat", "cosmetic_aura", "cosmetic_pet"],
		"equipped": {
			"armor": "iron_armor", "utilities": "coffee_amulet", "charm": "cosmetic_hat",
		},
	})
	_set_locale("ru")
	await process_frame
	_screen = _spawn(INVENTORY_PATH)
	await _capture_current("inventory_ru.png")
	_despawn()


func _capture_journal() -> void:
	_seed({
		"nights": [
			_night("2026-11-24", 690, 1140, 96.0, "PERFECT", 1, "GOLD"),
			_night("2026-11-25", 720, 1140, 74.0, "GOOD", 0, "GRAY"),
			_night("2026-11-26", 780, 1140, 38.0, "BAD", -1, "BLACK"),
			_night("2026-11-27", null, null, 0.0, "MISSED", 0, "BLACK"),
			_night("2026-11-28", 690, 1110, 91.0, "PERFECT", 1, "GOLD"),
		],
	})
	_set_locale("zh-Hans")
	await process_frame
	_screen = _spawn(JOURNAL_PATH)
	await _capture_current("journal_zh_Hans.png")
	_despawn()


func _capture_mosaic() -> void:
	var nights: Array = []
	var outcomes := ["PERFECT", "GOOD", "BAD"]
	var pixels := ["GOLD", "GRAY", "BLACK"]
	for index: int in range(24):
		nights.append(_night(
			"2026-11-%02d" % (1 + index % 28),
			690 + (index % 4) * 15,
			1140 - (index % 3) * 10,
			50.0 + float(index % 5) * 10.0,
			outcomes[index % 3],
			[1, 0, -1][index % 3],
			pixels[index % 3]
		))
	_seed({
		"window": Types.sleep_window(690, 1140),
		"hero": Types.hero("knight", "Knight", 7, 120),
		"onboardingDone": true,
		"perfectWeekStreak": 6,
		"nights": nights,
	})
	_set_locale("ru")
	await process_frame
	_screen = _spawn(MOSAIC_PATH)
	await _capture_current("mosaic_ru.png")
	_despawn()


func _capture_heroes() -> void:
	_seed({
		"window": Types.sleep_window(690, 1140),
		"hero": Types.hero("knight", "Knight", 4, 40),
		"onboardingDone": true,
	})
	_set_locale("ru")
	await process_frame
	_screen = _spawn(HEROES_PATH)
	await _capture_current("heroes_ru.png")
	_despawn()


func _capture_current(file_name: String) -> void:
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	_check(image != null, "captured a frame for %s" % file_name)
	if image == null:
		return
	var path: String = _capture_dir.path_join(file_name)
	var error: Error = image.save_png(path)
	_check(error == OK, "saved %s" % file_name)
	_check(_image_has_content(image), "%s screenshot is not blank" % file_name)
	print("screens_batch_c1_smoke: %s %dx%d" % [path, image.get_width(), image.get_height()])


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


# --- teardown / assertions --------------------------------------------------


func _cleanup() -> void:
	_despawn()
	_remove_tree(_sandbox)
	await process_frame


func _remove_tree(directory: String) -> void:
	if not DirAccess.dir_exists_absolute(directory):
		return
	for child: String in DirAccess.get_directories_at(directory):
		_remove_tree(directory.path_join(child))
	for file: String in DirAccess.get_files_at(directory):
		DirAccess.remove_absolute(directory.path_join(file))
	DirAccess.remove_absolute(directory)


func _check(condition: bool, what: String) -> void:
	_checks += 1
	if condition:
		return
	_failures += 1
	printerr("FAIL  ", what)
