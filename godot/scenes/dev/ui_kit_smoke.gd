extends SceneTree
## Smoke test for res://ui/common. Builds one showcase with every shared
## control, drives it through en / ru / zh-Hans (live Locale refresh), and
## exercises the interactions that cannot be seen in a still: wheel steps,
## button presses, demo-panel visibility and all 18 hero sprite strips.
##
## Headless:
##   ~/.local/bin/godot --headless --path godot --script res://scenes/dev/ui_kit_smoke.gd
##
## With screenshots (needs a real renderer, e.g. Xvfb):
##   DISPLAY=:97 LIBGL_ALWAYS_SOFTWARE=1 ~/.local/bin/godot --path godot \
##     --resolution 360x640 --fixed-fps 60 --script res://scenes/dev/ui_kit_smoke.gd \
##     -- capture [absolute_output_dir]
## Writes showcase_en.png, showcase_ru.png and showcase_zh_Hans.png and checks
## that each image contains real content (not a blank frame).

const KIT: String = "res://ui/common/"
const LOCALES: Array[String] = ["en", "ru", "zh-Hans"]
const VIEWPORT_SIZE := Vector2(360.0, 640.0)

const EXPECTED := {
	"en": {
		"title": "Iron Armor",
		"back": "Back",
		"item": "Iron Armor",
		"desc": "Absorbs one HP loss, then breaks. Works automatically.",
	},
	"ru": {
		"title": "Железная броня",
		"back": "Назад",
		"item": "Железная броня",
		"desc": "Поглощает одну потерю HP, затем ломается. Работает автоматически.",
	},
	"zh-Hans": {
		"title": "铁甲",
		"back": "返回",
		"item": "铁甲",
		"desc": "吸收一次生命损失后损坏。自动生效。",
	},
}

const PHASE_CASES := [
	[0, "night"], [5, "night"], [6, "morning"], [10, "morning"],
	[11, "day"], [16, "day"], [17, "evening"], [21, "evening"],
	[22, "night"], [23, "night"],
]

var _checks: int = 0
var _failures: int = 0
var _sandbox: String = ""
var _capture_dir: String = ""
var _showcase: Control = null
var _pressed_count: int = 0
var _wheel_events: Array[int] = []
var _pack_manifest: Dictionary = {}
var _demo_enabled: bool = false


func _init() -> void:
	_sandbox = OS.get_cache_dir().path_join(
		"opencode-scratch/ui-kit-smoke/run-%d-%d" % [
			OS.get_process_id(), Time.get_ticks_usec(),
		]
	)
	if DirAccess.make_dir_recursive_absolute(_sandbox.path_join("autoloads")) != OK:
		printerr("ui_kit_smoke: cannot create sandbox ", _sandbox)
		quit(1)
		return
	get_root().child_entered_tree.connect(_isolate_autoloads)
	_run.call_deferred()


func _isolate_autoloads(node: Node) -> void:
	if node.name == &"SaveService" or node.name == &"SecureStore":
		node.set("base_path", _sandbox.path_join("autoloads"))


func _run() -> void:
	await process_frame
	get_root().size = Vector2i(int(VIEWPORT_SIZE.x), int(VIEWPORT_SIZE.y))
	_read_capture_arg()

	_test_phases()
	_test_meta_static()
	_build_showcase()
	await process_frame
	await process_frame
	_test_showcase_structure()
	await _test_demo_panel()
	await _test_locales()
	_test_wheel()
	await _test_buttons()
	await _test_heroes()
	await _test_demo_off()

	await _cleanup()
	if _failures == 0:
		print("ui_kit_smoke: PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("ui_kit_smoke: FAILED (%d/%d checks failed)" % [_failures, _checks])
		quit(1)


func _read_capture_arg() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	if arguments.is_empty() or arguments[0] != "capture":
		return
	if arguments.size() > 1:
		_capture_dir = arguments[1]
	else:
		_capture_dir = OS.get_environment("HOME").path_join(
			".cache/opencode-scratch/ui_kit_preview"
		)
	var error: Error = DirAccess.make_dir_recursive_absolute(_capture_dir)
	_check(error == OK, "capture directory can be created")


func _test_phases() -> void:
	for case: Array in PHASE_CASES:
		var hour: int = int(case[0])
		var expected: StringName = StringName(str(case[1]))
		_check(
			DayNightBackground.get_day_phase(hour) == expected,
			"phase for %02d:00 is %s" % [hour, expected]
		)


func _test_meta_static() -> void:
	_check(ArtifactsMeta.ARTIFACT_IDS.size() == 9, "9 artifact ids")
	_check(ArtifactsMeta.COSMETIC_IDS.size() == 6, "6 cosmetic ids")
	_check(
		ArtifactsMeta.can_equip_in_slot(&"iron_armor", "armor"),
		"iron armor fits armor"
	)
	_check(
		not ArtifactsMeta.can_equip_in_slot(&"iron_armor", "utilities"),
		"iron armor does not fit utilities"
	)
	_check(
		not ArtifactsMeta.can_equip_in_slot(&"hourglass", "armor"),
		"consumables never equip"
	)
	_check(
		not ArtifactsMeta.can_equip_in_slot(&"unknown_thing", "armor"),
		"unknown ids never equip"
	)
	_check(
		ArtifactsMeta.is_in_section(&"warm_blanket", "utilities"),
		"warm blanket is a utility"
	)
	_check(
		ArtifactsMeta.is_in_section(&"cosmetic_hat", "charm"),
		"cosmetics live in the charm section"
	)
	_check(
		not ArtifactsMeta.icon_path(&"iron_armor").is_empty(),
		"iron armor icon exists"
	)
	_check(
		not ArtifactsMeta.icon_path(&"cosmetic_hat").is_empty(),
		"hat icon exists"
	)
	_check(
		ArtifactsMeta.icon_path(&"cosmetic_ember").is_empty(),
		"ember has no generated icon"
	)
	var counts := ArtifactsMeta.count_items(
		["iron_armor", "iron_armor", "hourglass"]
	)
	_check(int(counts.get(&"iron_armor", 0)) == 2, "count_items groups duplicates")
	_check(int(counts.get(&"hourglass", 0)) == 1, "count_items keeps singles")
	_check(
		ArtifactsMeta.count_item(["iron_armor", "hourglass"], &"hourglass") == 1,
		"count_item returns one"
	)


func _build_showcase() -> void:
	_showcase = Control.new()
	_showcase.name = "Showcase"
	_showcase.mouse_filter = Control.MOUSE_FILTER_IGNORE
	get_root().add_child(_showcase)
	_showcase.position = Vector2.ZERO
	_showcase.size = VIEWPORT_SIZE

	var background: DayNightBackground = (
		load(KIT + "DayNightBackground.tscn") as PackedScene
	).instantiate() as DayNightBackground
	background.name = "Background"
	background.phase = "evening"
	_showcase.add_child(background)

	var margin := MarginContainer.new()
	margin.name = "Margin"
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override(&"margin_left", 12)
	margin.add_theme_constant_override(&"margin_top", 12)
	margin.add_theme_constant_override(&"margin_right", 12)
	margin.add_theme_constant_override(&"margin_bottom", 12)
	_showcase.add_child(margin)
	margin.position = Vector2.ZERO
	margin.size = VIEWPORT_SIZE

	var column := VBoxContainer.new()
	column.name = "Column"
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override(&"separation", 8)
	margin.add_child(column)

	var title: ScreenTitle = (
		load(KIT + "ScreenTitle.tscn") as PackedScene
	).instantiate() as ScreenTitle
	title.name = "Title"
	title.translation_key = "Iron Armor"
	title.subtitle_key = "Back"
	column.add_child(title)

	var hearts: HeartRow = (
		load(KIT + "HeartRow.tscn") as PackedScene
	).instantiate() as HeartRow
	hearts.name = "Hearts"
	hearts.max_hp = 7
	hearts.hp = 5
	column.add_child(hearts)

	var stats := HBoxContainer.new()
	stats.name = "Stats"
	stats.alignment = BoxContainer.ALIGNMENT_CENTER
	stats.add_theme_constant_override(&"separation", 8)
	stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(stats)
	_add_chip(stats, "LvChip", "LV", "3", "gold")
	_add_chip(stats, "StreakChip", "STREAK", "7", "leaf")
	_add_chip(stats, "PerfectChip", "PERFECT", "68%", "text")

	var bar: PixelBar = (
		load(KIT + "PixelBar.tscn") as PackedScene
	).instantiate() as PixelBar
	bar.name = "Bar"
	bar.value = 5.0
	bar.max_value = 7.0
	column.add_child(bar)

	var panel: PixelPanel = (
		load(KIT + "PixelPanel.tscn") as PackedScene
	).instantiate() as PixelPanel
	panel.name = "Panel"
	panel.variant = "wood"
	panel.show_rivets = true
	column.add_child(panel)
	var content: VBoxContainer = panel.get_content_box()
	content.add_theme_constant_override(&"separation", 6)

	var row_one := HBoxContainer.new()
	row_one.name = "ButtonsOne"
	row_one.alignment = BoxContainer.ALIGNMENT_CENTER
	row_one.add_theme_constant_override(&"separation", 6)
	content.add_child(row_one)
	_add_button(row_one, "KeyedButton", "", "Iron Armor", "tavern", false, true)
	_add_button(row_one, "BuyButton", "BUY", "", "gold", false, true)

	var row_two := HBoxContainer.new()
	row_two.name = "ButtonsTwo"
	row_two.alignment = BoxContainer.ALIGNMENT_CENTER
	row_two.add_theme_constant_override(&"separation", 6)
	content.add_child(row_two)
	_add_button(row_two, "QuitButton", "QUIT", "", "wood", true, true)
	_add_button(row_two, "RestButton", "REST", "", "wood", false, true)
	var off: PixelButton = _add_button(
		row_two, "OffButton", "OFF", "", "tavern", false, true
	)
	off.disabled = true

	var wheel_row := HBoxContainer.new()
	wheel_row.name = "WheelRow"
	wheel_row.alignment = BoxContainer.ALIGNMENT_CENTER
	wheel_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(wheel_row)
	var wheel: WheelPicker = (
		load(KIT + "WheelPicker.tscn") as PackedScene
	).instantiate() as WheelPicker
	wheel.name = "Wheel"
	wheel.custom_minimum_size = Vector2(200.0, 120.0)
	wheel_row.add_child(wheel)
	wheel.setup(_wheel_values(), 630)

	var hero_row := HBoxContainer.new()
	hero_row.name = "HeroRow"
	hero_row.alignment = BoxContainer.ALIGNMENT_CENTER
	hero_row.add_theme_constant_override(&"separation", 16)
	hero_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(hero_row)
	var knight: HeroSprite = (
		load(KIT + "HeroSprite.tscn") as PackedScene
	).instantiate() as HeroSprite
	knight.name = "KnightIdle"
	knight.hero_type = "knight"
	knight.target_size = 72.0
	hero_row.add_child(knight)
	var mage: HeroSprite = (
		load(KIT + "HeroSprite.tscn") as PackedScene
	).instantiate() as HeroSprite
	mage.name = "MageWalk"
	mage.hero_type = "mage"
	mage.walking = true
	mage.target_size = 72.0
	hero_row.add_child(mage)

	var demo: DemoPanel = (
		load(KIT + "DemoPanel.tscn") as PackedScene
	).instantiate() as DemoPanel
	demo.name = "DemoPanel"
	_showcase.add_child(demo)


func _add_chip(
	parent: HBoxContainer,
	chip_name: String,
	label: String,
	value: String,
	tone: String
) -> StatChip:
	var chip: StatChip = (
		load(KIT + "StatChip.tscn") as PackedScene
	).instantiate() as StatChip
	chip.name = chip_name
	chip.label_text = label
	chip.value_text = value
	chip.tone = tone
	parent.add_child(chip)
	return chip


func _add_button(
	parent: HBoxContainer,
	button_name: String,
	label: String,
	key: String,
	tone: String,
	danger: bool,
	compact: bool
) -> PixelButton:
	var button: PixelButton = (
		load(KIT + "PixelButton.tscn") as PackedScene
	).instantiate() as PixelButton
	button.name = button_name
	button.label_text = label
	button.translation_key = key
	button.tone = tone
	button.danger = danger
	button.compact = compact
	parent.add_child(button)
	return button


func _wheel_values() -> PackedInt32Array:
	var values := PackedInt32Array()
	for index: int in range(11):
		values.append(540 + index * 15)
	return values


func _test_showcase_structure() -> void:
	var background := _showcase.get_node("Background") as DayNightBackground
	_check(background != null, "background exists")
	if background != null:
		_check(background.size == VIEWPORT_SIZE, "background fills the screen")
		_check(background.phase == "evening", "background phase set")
		_check(
			background.mouse_filter == Control.MOUSE_FILTER_IGNORE,
			"background ignores the mouse"
		)
	var title := _showcase.find_child("Title", true, false) as ScreenTitle
	_check(title != null, "title exists")
	if title != null:
		var row := title.get_node("TitleRow") as HBoxContainer
		_check(row.get_child_count() == 3, "title has two ornaments and a label")
	var hearts := _showcase.find_child("Hearts", true, false) as HeartRow
	_check(hearts != null, "heart row exists")
	if hearts != null:
		_check(hearts.get_child_count() == 7, "seven hearts")
		_check(hearts.hp == 5, "five hearts full")
		_check(
			hearts.alignment == BoxContainer.ALIGNMENT_CENTER,
			"hearts centred"
		)
		for index: int in range(hearts.get_child_count()):
			var icon := hearts.get_child(index) as TextureRect
			var expected: String = "heart_full" if index < 5 else "heart_empty"
			_check(
				icon.texture != null and icon.texture.resource_path.contains(expected),
				"heart %d uses %s" % [index, expected]
			)
	var bar := _showcase.find_child("Bar", true, false) as PixelBar
	_check(bar != null and is_equal_approx(bar.get_ratio(), 5.0 / 7.0), "bar ratio")
	var panel := _showcase.find_child("Panel", true, false) as PixelPanel
	_check(panel != null and panel.get_content_box() != null, "panel content box")
	if panel != null:
		_check(panel.variant == "wood", "wood panel variant")
		_check(panel.show_rivets, "panel rivets on")
	var wheel := _showcase.find_child("Wheel", true, false) as WheelPicker
	_check(wheel != null and wheel.get_value() == 630, "wheel starts at 22:30")
	var chips: Array[StatChip] = []
	for chip_name: String in ["LvChip", "StreakChip", "PerfectChip"]:
		var chip := _showcase.find_child(chip_name, true, false) as StatChip
		_check(chip != null, "chip %s exists" % chip_name)
		if chip != null:
			chips.append(chip)
	if chips.size() == 3:
		var value_label := chips[0].get_node("Row/ValueLabel") as Label
		_check(value_label.text == "3", "chip value text")
		_check(
			value_label.get_theme_color(&"font_color") == PixelTheme.COLOR_GOLD,
			"gold chip colour"
		)
		var leaf_label := chips[1].get_node("Row/ValueLabel") as Label
		_check(
			leaf_label.get_theme_color(&"font_color") == PixelTheme.COLOR_LEAF,
			"leaf chip colour"
		)


func _test_locales() -> void:
	var original: String = TranslationServer.get_locale()
	for locale: String in LOCALES:
		_set_locale(locale)
		await process_frame
		var expected: Dictionary = EXPECTED[locale]
		var title := _showcase.find_child("Title", true, false) as ScreenTitle
		if title != null:
			var title_label := title.get_node("TitleRow/TitleLabel") as Label
			var subtitle := title.get_node("SubtitleLabel") as Label
			_check(
				title_label.text == str(expected["title"]),
				"%s title translated" % locale
			)
			_check(
				subtitle.text == str(expected["back"]),
				"%s subtitle translated" % locale
			)
		var keyed := _showcase.find_child("KeyedButton", true, false) as PixelButton
		if keyed != null:
			var keyed_label := keyed.get_node("Label") as Label
			_check(
				keyed_label.text == str(expected["item"]),
				"%s button translation refreshed live" % locale
			)
		_check(
			ArtifactsMeta.display_name(&"iron_armor") == str(expected["item"]),
			"%s ArtifactsMeta.display_name" % locale
		)
		_check(
			ArtifactsMeta.description(&"iron_armor") == str(expected["desc"]),
			"%s ArtifactsMeta.description" % locale
		)
		_check(
			ArtifactsMeta.description(&"cosmetic_hat").is_empty(),
			"%s cosmetics have no description" % locale
		)
		if not _capture_dir.is_empty():
			await _capture(locale)
	_set_locale(original)
	await process_frame


func _set_locale(locale: String) -> void:
	TranslationServer.set_locale(locale)
	var locale_node: Node = get_root().get_node_or_null("Locale")
	if locale_node != null:
		locale_node.emit_signal(&"locale_changed", locale)


func _capture(locale: String) -> void:
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	_check(image != null, "captured a frame for %s" % locale)
	if image == null:
		return
	var file_name: String = "showcase_%s.png" % locale.replace("-", "_")
	var path: String = _capture_dir.path_join(file_name)
	var error: Error = image.save_png(path)
	_check(error == OK, "saved %s" % file_name)
	_check(
		_image_has_content(image),
		"%s screenshot is not blank" % locale
	)
	print("ui_kit_smoke: %s %dx%d" % [path, image.get_width(), image.get_height()])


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


func _test_wheel() -> void:
	var wheel := _showcase.find_child("Wheel", true, false) as WheelPicker
	_check(wheel != null, "wheel exists")
	if wheel == null:
		return
	_check(WheelPicker.format_minutes(540) == "21:00", "21:00 formats")
	_check(WheelPicker.format_minutes(720) == "00:00", "midnight formats")
	_check(WheelPicker.format_minutes(1140) == "07:00", "07:00 formats")
	_check(WheelPicker.format_minutes(690) == "23:30", "23:30 formats")

	_wheel_events.clear()
	wheel.value_changed.connect(_on_wheel_changed)
	wheel.set_value(600)
	_check(wheel.get_value() == 600, "set_value moves without emitting")
	_check(_wheel_events.is_empty(), "set_value is silent")

	var wheel_down := InputEventMouseButton.new()
	wheel_down.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel_down.pressed = true
	wheel._gui_input(wheel_down)
	_check(wheel.get_value() == 615, "wheel down steps +15")

	_click_wheel(wheel, 110.0)
	_check(wheel.get_value() == 630, "clicking the bottom row steps +1")
	_click_wheel(wheel, 10.0)
	_check(wheel.get_value() == 615, "clicking the top row steps -1")

	var drag_press := InputEventMouseButton.new()
	drag_press.button_index = MOUSE_BUTTON_LEFT
	drag_press.pressed = true
	drag_press.position = Vector2(100.0, 60.0)
	wheel._gui_input(drag_press)
	var drag := InputEventMouseMotion.new()
	drag.position = Vector2(100.0, 20.0)
	wheel._gui_input(drag)
	var drag_release := InputEventMouseButton.new()
	drag_release.button_index = MOUSE_BUTTON_LEFT
	drag_release.pressed = false
	drag_release.position = Vector2(100.0, 20.0)
	wheel._gui_input(drag_release)
	_check(wheel.get_value() == 630, "drag snaps to the next row")
	_check(
		not _wheel_events.is_empty() and _wheel_events[-1] == 630,
		"value_changed carries the new value"
	)
	wheel.value_changed.disconnect(_on_wheel_changed)


func _click_wheel(wheel: WheelPicker, y: float) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = Vector2(100.0, y)
	wheel._gui_input(press)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = Vector2(100.0, y)
	wheel._gui_input(release)


func _on_wheel_changed(new_value: int) -> void:
	_wheel_events.append(new_value)


func _test_buttons() -> void:
	var button: PixelButton = (
		load(KIT + "PixelButton.tscn") as PackedScene
	).instantiate() as PixelButton
	button.name = "PressProbe"
	button.label_text = "PRESS"
	button.compact = true
	_showcase.add_child(button)
	await process_frame
	_pressed_count = 0
	button.pressed.connect(_on_probe_pressed)
	var hit := button.get_node("HitArea") as Button
	hit.button_down.emit()
	_check(button.is_pressed(), "button sinks while held")
	hit.button_up.emit()
	_check(not button.is_pressed(), "button rises on release")
	hit.pressed.emit()
	_check(_pressed_count == 1, "button emits pressed")
	button.disabled = true
	hit.pressed.emit()
	_check(_pressed_count == 1, "disabled button is silent")
	button.queue_free()


func _on_probe_pressed() -> void:
	_pressed_count += 1


func _manifest_frames(hero_type: String, walking: bool) -> int:
	if _pack_manifest.is_empty():
		var parsed: Variant = JSON.parse_string(
			FileAccess.get_file_as_string("res://assets/manifest.json")
		)
		if parsed is Dictionary:
			_pack_manifest = parsed
	var section: Variant = _pack_manifest.get("sprites", {})
	if not section is Dictionary:
		return 0
	var entry: Variant = (section as Dictionary).get(
		"hero_%s_walk" % hero_type if walking else "hero_%s" % hero_type, {}
	)
	return int((entry as Dictionary).get("frames", 0)) if entry is Dictionary else 0


func _test_heroes() -> void:
	var scene: PackedScene = load(KIT + "HeroSprite.tscn") as PackedScene
	for hero_type: String in HeroSprite.HERO_TYPES:
		for walking: bool in [false, true]:
			var hero: HeroSprite = scene.instantiate() as HeroSprite
			hero.hero_type = hero_type
			hero.walking = walking
			hero.target_size = 96.0
			get_root().add_child(hero)
			hero.position = Vector2.ZERO
			hero.size = Vector2(96.0, 96.0)
			var sprite: AnimatedSprite2D = hero.get_animated_sprite()
			_check(
				sprite != null and sprite.sprite_frames != null,
				"%s %s frames loaded" % [hero_type, "walk" if walking else "idle"]
			)
			if sprite != null and sprite.sprite_frames != null:
				var frames: int = sprite.sprite_frames.get_frame_count(&"default")
				# The pack's manifest is what the exporter wrote the .tres from, so
				# this catches a strip that shipped without its resource being
				# regenerated — the frame counts differ per hero (the knight rig
				# runs 4 idle / 8 walk, the legacy art 2 / 6).
				var expected: int = _manifest_frames(hero_type, walking)
				_check(
					expected > 0,
					"%s %s declared in assets/manifest.json" % [
						hero_type, "walk" if walking else "idle",
					]
				)
				_check(
					frames == expected,
					"%s %s has %d frames" % [
						hero_type, "walk" if walking else "idle", expected,
					]
				)
				_check(sprite.flip_h == walking, "%s facing is mirrored on walk" % hero_type)
				_check(
					is_equal_approx(sprite.scale.x, 96.0 / 256.0),
					"%s target size scale" % hero_type
				)
				_check(
					is_equal_approx(sprite.position.x, roundf(sprite.position.x))
					and is_equal_approx(sprite.position.y, roundf(sprite.position.y)),
					"%s sprite snapped to whole pixels" % hero_type
				)
			get_root().remove_child(hero)
			hero.free()
	await process_frame


func _test_demo_panel() -> void:
	var demo := _showcase.get_node("DemoPanel") as DemoPanel
	var game_state: Node = get_root().get_node_or_null("GameState")
	_check(demo != null, "demo panel exists")
	_check(game_state != null, "GameState autoload exists")
	if demo == null or game_state == null:
		return
	if not bool(game_state.get("is_hydrated")):
		game_state.call("hydrate")
	await process_frame
	_check(not demo.visible, "demo panel hidden outside demo mode")
	var toggled: bool = bool(game_state.call("toggle_demo_mode"))
	_check(toggled, "demo mode toggled on")
	_demo_enabled = toggled
	await process_frame
	_check(demo.visible, "demo panel visible in demo mode")
	var caption := demo.find_child("Caption", true, false) as Label
	_check(caption != null and caption.text == "DEMO", "demo caption")
	if caption != null:
		_check(
			caption.get_theme_color(&"font_color") == PixelTheme.COLOR_HEART_FULL,
			"demo caption uses the heart colour"
		)
	for button_name: String in ["DemoPerfect", "DemoBad", "DemoDeath", "DemoReset"]:
		_check(
			demo.find_child(button_name, true, false) is PixelButton,
			"%s exists" % button_name
		)


func _test_demo_off() -> void:
	if not _demo_enabled:
		return
	var demo := _showcase.get_node("DemoPanel") as DemoPanel
	var game_state: Node = get_root().get_node_or_null("GameState")
	if game_state == null:
		return
	var toggled: bool = bool(game_state.call("toggle_demo_mode"))
	_check(toggled, "demo mode toggled off")
	_demo_enabled = not toggled
	await process_frame
	if demo != null:
		_check(not demo.visible, "demo panel hides again")


func _cleanup() -> void:
	if _showcase != null:
		get_root().remove_child(_showcase)
		_showcase.free()
		_showcase = null
	_remove_tree(_sandbox)
	await process_frame


func _remove_tree(directory: String) -> void:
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
