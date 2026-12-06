extends SceneTree
## UI bounds and touch-scroll smoke test for every major screen.
##
## Headless:
##   ~/.local/bin/godot --headless --path godot --script res://scenes/dev/ui_bounds_smoke.gd
##
## With visual proof (needs a real renderer, e.g. Xvfb):
##   DISPLAY=:97 LIBGL_ALWAYS_SOFTWARE=1 ~/.local/bin/godot --path godot \
##     --resolution 360x640 --script res://scenes/dev/ui_bounds_smoke.gd \
##     -- capture [absolute_output_dir]
## With `-- capture` it also renders the Settings screen with its drawers open
## in en / ru / zh-Hans at 360x640 and 360x800
## (`settings_<state>_<locale>_<W>x<H>.png`) plus the other screens whose
## layout it keeps on the phone, and fails if a frame is blank.
##
## Three things are proven, in `en`, `ru` and `zh-Hans`, at 360x640 and at the
## 360x800 of a 20:9 phone (`stretch/aspect="expand"` keeps the width and grows
## the height):
##
## 1. Bounds. Every visible Control stays inside the screen. Content of a
##    ScrollContainer stays inside the ScrollContainer, so nothing is clipped by
##    its edge, and every Label shows its whole text.
## 2. Scrollbars. Every ScrollContainer is a TouchScroll: no horizontal
##    scrolling, a vertical bar that is never shown, and content no wider than
##    the container.
## 3. Touch scrolling. A finger drag scrolls the Settings list from wherever it
##    starts — on a plank, a button, a drawer, a text field — without clicking
##    what is under the finger, in every event order a device can deliver,
##    while a short tap still toggles, focuses and types.
##
## Two wirings that a bounds audit cannot see are proven against the real
## screens as well:
##
## * the Settings navigation planks (Heroes, Sleep journal, Guide) scroll the
##   list without opening anything, and a tap opens their route through the
##   real SceneRouter, which swaps Settings out and keeps it for Back;
## * the Mosaic SHARE word is typeset straight onto the inpainted wooden
##   plaque — no flat cover rectangle, the whole plaque is the button, a press
##   sinks the word — and a tap shares exactly once.
##
## SaveService, SecureStore, the sound settings and the native coordinator are
## pointed at a throw-away cache folder, so real user:// progress and the
## alarm / notification preferences are never touched.

const Types := preload("res://core/types.gd")
const Hero := preload("res://core/hero.gd")
const Actions := preload("res://core/actions.gd")
const MockBridge := preload("res://scenes/dev/screens_batch_c2_smoke.gd").MockBridge

const LOCALES: Array[String] = ["en", "ru", "zh-Hans"]
const SIZES: Array[Vector2i] = [Vector2i(360, 640), Vector2i(360, 800)]
const DEADZONE: int = TouchScroll.DRAG_DEADZONE

## Controls that are decoration rather than interface, and are meant to sit
## (partly) outside the screen. Each rule is decorative only: none of them
## takes input or carries text.
##   * the painted scenery strip of the Journey carousel, which scrolls behind
##     the HUD on purpose (matched on an ancestor and a name prefix);
##   * soft light halos (the morning glow, the moon glow on the death sheet),
##     which are supposed to fade out past the edge of their painting.
const SCENERY: Array[Dictionary] = [
	{"script": "JourneyCarousel.gd", "name": "Tile_", "ancestor": true},
	{"script": "MorningGlow.gd"},
	{"name": "MoonGlow"},
]

## The event orders one physical gesture can arrive in.
const MOUSE: StringName = &"mouse" # a mouse, with touch emulation switched off
const TOUCH: StringName = &"touch" # a touch screen, with mouse emulation off
const ANDROID: StringName = &"android" # touch: emulated mouse first, raw touch second
const DESKTOP: StringName = &"desktop" # mouse: emulated touch first, mouse second
const FAMILIES: Array[StringName] = [MOUSE, TOUCH, ANDROID, DESKTOP]

const HOME := "res://scenes/home/Home.tscn"
const NO_HERO_HOME := "res://scenes/home/NoHeroHome.tscn"
const INVENTORY_SCENE := "res://scenes/inventory/Inventory.tscn"
const JOURNAL_SCENE := "res://scenes/journal/Journal.tscn"
const MOSAIC_SCENE := "res://scenes/mosaic/Mosaic.tscn"
const ART_GALLERY_SCENE := "res://scenes/art_gallery/ArtGallery.tscn"
const SETTINGS_SCENE := "res://scenes/settings/Settings.tscn"
const SLEEP_PLAN_SCENE := "res://scenes/sleep_plan/SleepPlan.tscn"
const GUIDE_SCENE := "res://scenes/guide/Guide.tscn"
## Screens built around a scrollable area.
const SCROLL_SCREENS: Array[String] = [SETTINGS_SCENE, SLEEP_PLAN_SCENE, GUIDE_SCENE,
	INVENTORY_SCENE, JOURNAL_SCENE, MOSAIC_SCENE, ART_GALLERY_SCENE,
	"res://scenes/oracle/Oracle.tscn", "res://scenes/morning/MorningChat.tscn"]
const BED_MIN := 690
const WAKE_MIN := 1140
const WINDOW := {"bedMin": BED_MIN, "wakeMin": WAKE_MIN}
## The routing planks of `Settings._build_navigation_rows()`: the row, the
## route a tap must open and the script that receives it.
const NAV_ROWS: Array[Array] = [
	["HeroesRow", Routes.HEROES, "Heroes.gd"],
	["JournalRow", Routes.JOURNAL, "Journal.gd"],
	["GuideRow", Routes.GUIDE, "Guide.gd"],
]
## Captions of the first two, which were wired in after the other rows.
const NAV_CAPTIONS: Dictionary = {"HeroesRow": "Heroes", "JournalRow": "Sleep journal"}

var _checks: int = 0
var _failures: int = 0
var _sandbox: String = ""
var _capture_dir: String = ""
var _sync: Node = null
var _original_locale: String = ""
## `-- quick`: one locale at one size, for a fast pass while iterating.
var _quick: bool = false


func _init() -> void:
	_sandbox = OS.get_cache_dir().path_join(
		"opencode-scratch/ui-bounds-smoke/run-%d-%d" % [
			OS.get_process_id(), Time.get_ticks_usec(),
		]
	)
	if DirAccess.make_dir_recursive_absolute(_sandbox) != OK:
		printerr("ui_bounds_smoke: cannot create sandbox ", _sandbox)
		quit(1)
		return
	get_root().child_entered_tree.connect(_isolate_autoloads)
	_run.call_deferred()


func _isolate_autoloads(node: Node) -> void:
	if node.name == &"SaveService" or node.name == &"SecureStore":
		node.set("base_path", _sandbox)
	if node.name == &"AudioService":
		node.set("_settings_path", _sandbox.path_join("settings.cfg"))


func _run() -> void:
	await process_frame
	await process_frame
	_read_capture_arg()
	var locale_node: Node = get_root().get_node("Locale")
	_original_locale = String(locale_node.call("get_locale"))
	_sync = NativeSyncNode.new(MockBridge.new(), _sandbox.path_join("sync.cfg"))
	get_root().add_child(_sync)
	get_root().size = SIZES[0]
	_locale(LOCALES[0])

	await _test_kit()
	for size: Vector2i in (SIZES.slice(0, 1) if _quick else SIZES):
		get_root().size = size
		await process_frame
		for locale: String in (LOCALES.slice(0, 1) if _quick else LOCALES):
			_locale(locale)
			await _test_screens(locale, size)
			await _test_settings_gestures(locale, size)
			await _test_other_scroll_screens(locale, size)
			await _test_settings_nav_rows(locale, size)
	_locale(_original_locale)
	await _capture_proofs()
	await _cleanup()
	if _failures == 0:
		print("ui_bounds_smoke: PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("ui_bounds_smoke: FAILED (%d/%d checks failed)" % [_failures, _checks])
		quit(1)


func _read_capture_arg() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	_quick = arguments.has("quick")
	if arguments.is_empty() or arguments[0] != "capture":
		return
	_capture_dir = arguments[1] if arguments.size() > 1 else OS.get_environment("HOME").path_join(
		".cache/opencode-scratch/verify_settings")
	_check(DirAccess.make_dir_recursive_absolute(_capture_dir) == OK,
		"capture directory can be created")


# ---------------------------------------------------------------------------------
# Fixtures


## Applies a locale the way the running app does, without persisting the choice.
func _locale(tag: String) -> void:
	get_root().get_node("Locale").call("_apply", tag, true)


## Replaces GameState in memory with a known store.
func _seed(game_patch: Dictionary = {}, top_patch: Dictionary = {}) -> void:
	var game_state := get_root().get_node("GameState")
	if not bool(game_state.get("is_hydrated")):
		game_state.call("hydrate")
	var store: Dictionary = Actions.save_fields(Types.initial_store())
	for key: Variant in game_patch:
		store.game[key] = game_patch[key]
	for key: Variant in top_patch:
		store[key] = top_patch[key]
	game_state.set("_state", store)
	game_state.emit_signal(&"changed")


func _hero_game(extra: Dictionary = {}) -> Dictionary:
	var game := {
		"window": Types.sleep_window(BED_MIN, WAKE_MIN),
		"hero": Hero.fresh_hero(Types.sleep_window(BED_MIN, WAKE_MIN)),
		"onboardingDone": true,
	}
	game.merge(extra)
	return game


func _night(date: String, bed: Variant, wake: Variant, score: float,
		outcome: String, hp_delta: int, pixel: String) -> Dictionary:
	return {
		"date": date, "bedTime": bed, "wakeTime": wake, "score": score,
		"outcome": outcome, "hpDelta": hp_delta, "pixel": pixel,
	}


func _evaluation(outcome: String) -> Dictionary:
	return {
		"bedTime": BED_MIN, "wakeTime": WAKE_MIN, "score": 60.0, "outcome": outcome,
		"hpDelta": 0, "xp": 60, "pixel": "GRAY",
	}


func _spawn(path: String) -> Node:
	var instance: Node = (load(path) as PackedScene).instantiate()
	get_root().add_child(instance)
	# Full-rect roots follow the window by themselves; a page that is placed by
	# hand gets the window size once it is in the tree.
	var control := instance as Control
	if control != null and not (control.anchor_left == 0.0 and control.anchor_right == 1.0
			and control.anchor_top == 0.0 and control.anchor_bottom == 1.0):
		control.set_deferred("position", Vector2.ZERO)
		control.set_deferred("size", Vector2(get_root().size))
	return instance


func _despawn(screen: Node) -> void:
	if screen != null and is_instance_valid(screen):
		get_root().remove_child(screen)
		screen.free()
	var router: Node = get_root().get_node_or_null("SceneRouter")
	if router != null:
		# The history is a typed Array[Dictionary]; `set()` silently refuses an
		# untyped [] for it, so the list is cleared in place.
		(router.get("_history") as Array).clear()
		router.set("_current_path", "")
	await process_frame


## Three layout frames; animated screens settle for real time first.
func _settle(seconds: float = 0.0) -> void:
	if seconds > 0.0:
		await create_timer(seconds).timeout
	for index: int in range(3):
		await process_frame


func _frames(count: int) -> void:
	for index: int in range(count):
		await process_frame


func _find(screen: Node, node_name: String) -> Control:
	return screen.find_child(node_name, true, false) as Control


# ---------------------------------------------------------------------------------
# Bounds


func _finish_typewriters(node: Node) -> void:
	if node is TypewriterLabel:
		(node as TypewriterLabel).finish_reveal()
	for child: Node in node.get_children():
		_finish_typewriters(child)


func _walk(node: Node, context: Dictionary, scroll: ScrollContainer, clips: Array[Rect2]) -> void:
	if node is CanvasItem and not (node as CanvasItem).is_visible_in_tree():
		return
	if node is Control:
		var control := node as Control
		if not _is_scenery(control):
			context.visited = int(context.visited) + 1
			_check_control(control, context, scroll, clips)
		if control.clip_contents:
			clips = clips.duplicate()
			clips.append(_rect(control))
		if control is ScrollContainer and scroll == null:
			scroll = control as ScrollContainer
	for child: Node in node.get_children():
		_walk(child, context, scroll, clips)


## The rect a control really covers on screen: its own rect through its full
## transform, so scaled sheets (Death, Resurrection, the tutorial) are measured
## in logical pixels like everything else.
func _rect(control: Control) -> Rect2:
	return control.get_global_transform() * Rect2(Vector2.ZERO, control.size)


func _is_scenery(control: Control) -> bool:
	for rule: Dictionary in SCENERY:
		if rule.has("name") and not String(control.name).begins_with(String(rule.name)):
			continue
		if rule.has("ancestor"):
			var parent: Node = control.get_parent()
			while parent != null:
				if _has_script(parent, String(rule.get("script", ""))):
					return true
				parent = parent.get_parent()
		elif _has_script(control, String(rule.get("script", ""))):
			return true
	return false


func _has_script(node: Node, suffix: String) -> bool:
	if suffix.is_empty():
		return true
	var script: Script = (node as Object).get_script()
	return script != null and script.resource_path.ends_with(suffix)


## Every visible control of `screen` inside the screen; every label readable.
func _audit(what: String, screen: Node) -> void:
	_finish_typewriters(screen)
	# A Label shapes its text lazily; give it a frame before it is measured.
	await _frames(2)
	_check_bounds(what, screen)


func _check_bounds(what: String, screen: Node) -> void:
	_check_scrollbars(what, screen)
	var context: Dictionary = {
		"what": what,
		"viewport": Rect2(Vector2.ZERO, Vector2(get_root().size)),
		"visited": 0,
	}
	_walk(screen, context, null, [] as Array[Rect2])
	_check(int(context.visited) >= 6, "%s: inspected %d visible controls" % [what, context.visited])


func _check_control(control: Control, context: Dictionary, scroll: ScrollContainer,
		clips: Array[Rect2]) -> void:
	var what: String = String(context.what)
	var viewport: Rect2 = context.viewport
	var rect := _rect(control)
	var path := _path(control)
	var left: float = viewport.position.x
	var right: float = viewport.end.x
	var box := "the screen"
	if scroll != null:
		var scroll_rect := _rect(scroll)
		left = scroll_rect.position.x
		right = scroll_rect.end.x
		box = "ScrollContainer %s" % scroll.name
	_check(rect.position.x >= left - 1.0,
		"%s: %s starts inside %s (x %.1f < %.1f)" % [what, path, box, rect.position.x, left])
	_check(rect.end.x <= right + 1.0,
		"%s: %s ends inside %s (right %.1f > %.1f)" % [what, path, box, rect.end.x, right])
	if scroll == null:
		_check(rect.position.y >= viewport.position.y - 1.0,
			"%s: %s starts inside the screen (y %.1f)" % [what, path, rect.position.y])
		_check(rect.end.y <= viewport.end.y + 1.0,
			"%s: %s ends inside the screen (bottom %.1f > %.1f)" % [what, path, rect.end.y, viewport.end.y])
	# The part that is actually visible (after every clipping ancestor) must be
	# on screen, scrolled or not.
	var exposed := rect
	for clip: Rect2 in clips:
		exposed = exposed.intersection(clip)
	_check(not exposed.has_area() or viewport.grow(1.0).encloses(exposed),
		"%s: %s visible part %s stays on screen" % [what, path, exposed])
	if control is Label:
		_check_label(control as Label, what, path)
	elif control is LineEdit:
		_check_line_edit(control as LineEdit, what, path)
	elif control is Button and not (control as Button).text.is_empty():
		_check_button_text(control as Button, what, path)


func _path(control: Control) -> String:
	var names: Array[String] = []
	var node: Node = control
	while node != null and node != get_root():
		names.push_front(String(node.name))
		node = node.get_parent()
	return "/".join(names)


## The text a label shows: auto-translated labels keep the msgid in `text`.
func _shown_text(label: Label) -> String:
	if label.auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED and label.can_auto_translate():
		return label.tr(label.text)
	return label.text


func _text_width(font: Font, text: String, size: int) -> float:
	var widest: float = 0.0
	for line: String in text.split("\n"):
		widest = maxf(widest, font.get_string_size(
			line, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x)
	return ceilf(widest)


func _check_label(label: Label, what: String, path: String) -> void:
	var text := _shown_text(label)
	if text.is_empty():
		return
	var font: Font = label.get_theme_font(&"font")
	var size: int = label.get_theme_font_size(&"font_size")
	var width := _text_width(font, text, size)
	if label.autowrap_mode == TextServer.AUTOWRAP_OFF:
		_check(width <= label.size.x + 0.75,
			"%s: %s shows '%s' whole (%.0f px of text in a %.0f px label, %d px font)" % [
				what, path, text.left(40), width, label.size.x, size])
		var height: float = font.get_multiline_string_size(
			text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).y
		_check(height <= label.size.y + 0.75,
			"%s: %s keeps every line of '%s' (%.0f px of text in a %.0f px label)" % [
				what, path, text.left(40), height, label.size.y])
	else:
		_check(label.get_visible_line_count() == label.get_line_count(),
			"%s: %s shows every wrapped line of '%s' (%d of %d)" % [
				what, path, text.left(40), label.get_visible_line_count(), label.get_line_count()])
		_check(label.get_minimum_size().y <= label.size.y + 0.75,
			"%s: %s wrapped text '%s' fits its height (%.0f px in %.0f px)" % [
				what, path, text.left(40), label.get_minimum_size().y, label.size.y])
		# A single unbreakable run (a Chinese sentence under word wrapping)
		# would be painted straight over its neighbours.
		_check(label.get_line_count() > 1 or width <= label.size.x + 0.75,
			"%s: %s unwrapped run '%s' fits its label (%.0f px of text in %.0f px)" % [
				what, path, text.left(40), width, label.size.x])


func _check_line_edit(field: LineEdit, what: String, path: String) -> void:
	if field.placeholder_text.is_empty() or not field.text.is_empty():
		return
	var style: StyleBox = field.get_theme_stylebox(&"normal")
	var room: float = field.size.x - style.content_margin_left - style.content_margin_right
	var width := _text_width(field.get_theme_font(&"font"), field.placeholder_text,
		field.get_theme_font_size(&"font_size"))
	_check(width <= room + 0.75,
		"%s: %s shows its placeholder '%s' whole (%.0f px of text in %.0f px)" % [
			what, path, field.placeholder_text, width, room])


func _check_button_text(button: Button, what: String, path: String) -> void:
	var text: String = button.tr(button.text) if button.auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED \
		else button.text
	var style: StyleBox = button.get_theme_stylebox(&"normal")
	var room: float = button.size.x - style.content_margin_left - style.content_margin_right
	var width := _text_width(button.get_theme_font(&"font"), text,
		button.get_theme_font_size(&"font_size"))
	_check(width <= room + 0.75,
		"%s: %s shows '%s' whole (%.0f px of text in %.0f px)" % [what, path, text, width, room])


func _check_scrollbars(what: String, screen: Node) -> void:
	var scrolls: Array[ScrollContainer] = []
	_collect_scrolls(screen, scrolls)
	if screen.scene_file_path in SCROLL_SCREENS:
		_check(not scrolls.is_empty(), "%s: has a ScrollContainer" % what)
	for scroll: ScrollContainer in scrolls:
		var path := _path(scroll)
		var bar: VScrollBar = scroll.get_v_scroll_bar()
		_check(scroll is TouchScroll, "%s: %s is a TouchScroll" % [what, path])
		_check(scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED,
			"%s: %s never scrolls sideways" % [what, path])
		_check(scroll.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_SHOW_NEVER,
			"%s: %s never shows its scrollbar" % [what, path])
		_check(not bar.visible and not scroll.get_h_scroll_bar().visible,
			"%s: %s has no visible scrollbar" % [what, path])
		_check(scroll.get_h_scroll_bar().max_value <= scroll.size.x + 1.0,
			"%s: %s content is no wider than the container (%.0f > %.0f)" % [
				what, path, scroll.get_h_scroll_bar().max_value, scroll.size.x])
		for child: Node in scroll.get_children():
			if child is Control and (child as Control).is_visible_in_tree() \
					and child != bar and child != scroll.get_h_scroll_bar():
				var width: float = _rect(child as Control).size.x
				_check(width <= scroll.size.x + 1.0,
					"%s: %s child %s is no wider than the container (%.0f > %.0f)" % [
						what, path, child.name, width, scroll.size.x])


func _collect_scrolls(node: Node, out: Array[ScrollContainer]) -> void:
	for child: Node in node.get_children():
		if child is ScrollContainer:
			out.append(child as ScrollContainer)
		_collect_scrolls(child, out)


# ---------------------------------------------------------------------------------
# Pointers


func _mouse(point: Vector2, pressed: bool, device: int = 0) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.global_position = point
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	event.device = device
	get_root().push_input(event, true)


func _motion(point: Vector2, relative: Vector2, device: int = 0) -> void:
	var event := InputEventMouseMotion.new()
	event.position = point
	event.global_position = point
	event.relative = relative
	event.velocity = relative * 60.0
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	event.device = device
	get_root().push_input(event, true)


func _touch(point: Vector2, pressed: bool, index: int = 0, device: int = 0) -> void:
	var event := InputEventScreenTouch.new()
	event.position = point
	event.pressed = pressed
	event.index = index
	event.device = device
	get_root().push_input(event, true)


func _drag_event(point: Vector2, relative: Vector2, index: int = 0, device: int = 0) -> void:
	var event := InputEventScreenDrag.new()
	event.position = point
	event.relative = relative
	event.velocity = relative * 60.0
	event.index = index
	event.device = device
	get_root().push_input(event, true)


func _down(family: StringName, point: Vector2) -> void:
	match family:
		MOUSE:
			_mouse(point, true)
		TOUCH:
			_touch(point, true)
		ANDROID:
			_mouse(point, true, InputEvent.DEVICE_ID_EMULATION)
			_touch(point, true)
		DESKTOP:
			_touch(point, true, 0, InputEvent.DEVICE_ID_EMULATION)
			_mouse(point, true)


func _move(family: StringName, point: Vector2, relative: Vector2) -> void:
	match family:
		MOUSE:
			_motion(point, relative)
		TOUCH:
			_drag_event(point, relative)
		ANDROID:
			_motion(point, relative, InputEvent.DEVICE_ID_EMULATION)
			_drag_event(point, relative)
		DESKTOP:
			_drag_event(point, relative, 0, InputEvent.DEVICE_ID_EMULATION)
			_motion(point, relative)


func _up(family: StringName, point: Vector2) -> void:
	match family:
		MOUSE:
			_mouse(point, false)
		TOUCH:
			_touch(point, false)
		ANDROID:
			_mouse(point, false, InputEvent.DEVICE_ID_EMULATION)
			_touch(point, false)
		DESKTOP:
			_touch(point, false, 0, InputEvent.DEVICE_ID_EMULATION)
			_mouse(point, false)


## A press and a release at the same point.
func _tap(family: StringName, point: Vector2) -> void:
	_down(family, point)
	await process_frame
	_up(family, point)
	await process_frame


## A deliberate drag: one frame per step, then the finger rests long enough that
## the release is a stop, not a flick. The content moves exactly
## `distance - deadzone` pixels.
func _drag(family: StringName, start: Vector2, distance: Vector2) -> void:
	var steps: int = maxi(int(distance.length() / 10.0), 1)
	var step := distance / float(steps)
	var point := start
	_down(family, point)
	for index: int in range(steps):
		await process_frame
		point += step
		_move(family, point, step)
	await create_timer(0.12).timeout
	_up(family, point)
	await process_frame


## A flick: fast, released while still moving, so the list keeps coasting.
func _flick(family: StringName, start: Vector2, distance: Vector2) -> void:
	var steps: int = maxi(int(distance.length() / 10.0), 1)
	var step := distance / float(steps)
	var point := start
	_down(family, point)
	for index: int in range(steps):
		point += step
		_move(family, point, step)
		OS.delay_msec(3)
	_up(family, point)


func _settle_fling(scroll: TouchScroll) -> void:
	for index: int in range(2000):
		if not scroll.is_flinging():
			return
		await process_frame


## Scrolls a control into view through every ScrollContainer above it.
func _reveal(control: Control) -> void:
	var parent: Node = control.get_parent()
	while parent != null:
		if parent is ScrollContainer:
			(parent as ScrollContainer).ensure_control_visible(control)
		parent = parent.get_parent()
	for index: int in range(3):
		await process_frame


func _center(control: Control) -> Vector2:
	return _rect(control).get_center()


# ---------------------------------------------------------------------------------
# Kit: TouchScroll, PixelButton and SettingsPlank in a synthetic list


func _test_kit() -> void:
	get_root().size = SIZES[0]
	var bare_scroll := TouchScroll.new()
	_check(bare_scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED,
		"kit: TouchScroll disables horizontal scrolling")
	_check(bare_scroll.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_SHOW_NEVER,
		"kit: TouchScroll never shows its scrollbar")
	_check(bare_scroll.scroll_deadzone == TouchScroll.DRAG_DEADZONE, "kit: TouchScroll sets the touch deadzone")
	bare_scroll.free()

	var host := Control.new()
	host.name = "KitHost"
	host.size = Vector2(get_root().size)
	get_root().add_child(host)
	var column := VBoxContainer.new()
	column.size = host.size
	host.add_child(column)
	var scroll := TouchScroll.new()
	scroll.name = "Scroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	var rows := VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_theme_constant_override(&"separation", 6)
	scroll.add_child(rows)

	var pressed := {}
	var buttons: Array[PixelButton] = []
	for index: int in range(30):
		var button := (load("res://ui/common/PixelButton.tscn") as PackedScene).instantiate() as PixelButton
		button.name = "Row%d" % index
		button.label_text = "Row %d" % index
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		rows.add_child(button)
		buttons.append(button)
		pressed[button.name] = 0
		button.pressed.connect(func() -> void: pressed[button.name] = int(pressed[button.name]) + 1)
	var note := Label.new()
	note.name = "Note"
	note.text = "Drag anywhere"
	rows.add_child(note)
	var field := LineEdit.new()
	field.name = "Field"
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.custom_minimum_size = Vector2(0.0, 38.0)
	rows.add_child(field)
	var wheel := (load("res://ui/common/WheelPicker.tscn") as PackedScene).instantiate() as WheelPicker
	wheel.name = "Wheel"
	rows.add_child(wheel)
	var values := PackedInt32Array()
	for index: int in range(960, 1321, 15):
		values.append(index)
	wheel.setup(values, WAKE_MIN)
	var filler := Control.new()
	filler.name = "Filler"
	filler.custom_minimum_size = Vector2(0.0, 520.0)
	filler.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_child(filler)
	await _settle()

	await _audit("kit list", host)
	var limit: int = scroll.get_v_scroll_bar().max_value - scroll.get_v_scroll_bar().page
	_check(limit > 1500, "kit: the synthetic list is longer than the screen")

	for family: StringName in FAMILIES:
		var tag := String(family)
		# A tap on a button presses it.
		scroll.scroll_vertical = 0
		await _frames(2)
		var before: int = int(pressed[buttons[1].name])
		await _tap(family, _center(buttons[1]))
		_check(int(pressed[buttons[1].name]) == before + 1,
			"%s: a tap presses the button under the finger" % tag)
		_check(scroll.scroll_vertical == 0, "%s: a tap does not scroll" % tag)

		# A drag that starts on a button scrolls and never presses it.
		before = int(pressed[buttons[3].name])
		await _drag(family, _center(buttons[3]), Vector2(0, -120))
		_check(scroll.scroll_vertical == 120 - DEADZONE,
			"%s: dragging a button scrolls the list by the finger travel (%d)" % [tag, scroll.scroll_vertical])
		_check(int(pressed[buttons[3].name]) == before, "%s: the dragged button is not pressed" % tag)
		_check(not scroll.is_drag_scrolling() and not scroll.is_flinging(),
			"%s: the drag is over after release" % tag)

		# ... also downward, and from a label, which lets pointer events through.
		await _reveal(buttons[6])
		await _drag(family, _center(buttons[6]), Vector2(0, 60))
		_check(scroll.scroll_vertical == 120 - DEADZONE - (60 - DEADZONE),
			"%s: dragging down scrolls back (%d)" % [tag, scroll.scroll_vertical])
		await _reveal(note)
		var anchored: int = scroll.scroll_vertical
		await _drag(family, _center(note), Vector2(0, -40))
		_check(scroll.scroll_vertical == anchored + 40 - DEADZONE,
			"%s: dragging a label scrolls the list (%d)" % [tag, scroll.scroll_vertical - anchored])

		await _reveal(field)
		anchored = scroll.scroll_vertical
		await _drag(family, _center(field), Vector2(0, -90))
		_check(scroll.scroll_vertical == anchored + 90 - DEADZONE,
			"%s: dragging a text field scrolls the list (%d)" % [tag, scroll.scroll_vertical - anchored])
		_check(field.text.is_empty(), "%s: dragging a text field types nothing" % tag)

		# A jitter shorter than the deadzone is still a tap.
		await _reveal(buttons[5])
		anchored = scroll.scroll_vertical
		var start := _center(buttons[5])
		before = int(pressed[buttons[5].name])
		_down(family, start)
		await process_frame
		_move(family, start + Vector2(2, 5), Vector2(2, 5))
		await process_frame
		_up(family, start + Vector2(2, 5))
		await process_frame
		_check(int(pressed[buttons[5].name]) == before + 1, "%s: a 5 px jitter is still a tap" % tag)
		_check(scroll.scroll_vertical == anchored, "%s: a jitter does not scroll" % tag)

		# The wheel owns its drag: the list stays put.
		await _reveal(wheel)
		anchored = scroll.scroll_vertical
		var wheel_before: int = wheel.get_value()
		await _drag(family, _center(wheel), Vector2(0, -80))
		_check(scroll.scroll_vertical == anchored, "%s: dragging the wheel leaves the list alone" % tag)
		_check(wheel.get_value() == wheel_before + 30,
			"%s: dragging the wheel turns it (%d -> %d)" % [tag, wheel_before, wheel.get_value()])

		# A drag on the bare container area scrolls exactly once.
		scroll.get_v_scroll_bar().value = limit
		await _frames(3)
		anchored = scroll.scroll_vertical
		await _drag(family, Vector2(host.size.x * 0.5, host.size.y - 40.0), Vector2(0, 100))
		_check(scroll.scroll_vertical == anchored - (100 - DEADZONE),
			"%s: dragging bare container area scrolls once (%d from %d)" % [
				tag, scroll.scroll_vertical, anchored])
		_check(scroll.scroll_vertical >= 0 and scroll.scroll_vertical <= limit,
			"%s: the list never leaves its content" % tag)

	# A flick coasts, stays inside the content, and a new touch stops it.
	scroll.scroll_vertical = 0
	await _frames(2)
	await _flick(MOUSE, _center(buttons[2]), Vector2(0, -120))
	_check(scroll.is_flinging(), "kit: a released flick keeps coasting")
	await _settle_fling(scroll)
	_check(scroll.scroll_vertical > 120 - DEADZONE, "kit: the flick travels farther than the finger")
	_check(scroll.scroll_vertical <= limit, "kit: the flick stops at the end of the list")
	scroll.scroll_vertical = 0
	await _frames(2)
	await _flick(MOUSE, _center(buttons[2]), Vector2(0, -120))
	_mouse(Vector2(200.0, 100.0), true)
	_check(not scroll.is_flinging(), "kit: a new press stops a flick")
	_mouse(Vector2(200.0, 100.0), false)
	await _frames(2)

	# A second finger during a drag adds nothing.
	scroll.scroll_vertical = 200
	await _frames(2)
	var second_anchor: int = scroll.scroll_vertical
	var origin := _center(buttons[6])
	_down(MOUSE, origin)
	await process_frame
	_touch(Vector2(60.0, 120.0), true, 1)
	await process_frame
	_move(MOUSE, origin + Vector2(0, -40), Vector2(0, -40))
	_drag_event(Vector2(60.0, 40.0), Vector2(0, -80), 1)
	await create_timer(0.12).timeout
	_up(MOUSE, origin + Vector2(0, -40))
	_touch(Vector2(60.0, 40.0), false, 1)
	await process_frame
	_check(scroll.scroll_vertical == second_anchor + 40 - DEADZONE,
		"kit: a second finger does not add to the drag (%d from %d)" % [
			scroll.scroll_vertical, second_anchor])

	await _audit("kit list after the gestures", host)
	host.free()
	await process_frame
	await _test_kit_buttons()


func _test_kit_buttons() -> void:
	var host := Control.new()
	host.name = "ButtonHost"
	host.size = Vector2(get_root().size)
	get_root().add_child(host)
	var scene := load("res://ui/common/PixelButton.tscn") as PackedScene

	var row := HBoxContainer.new()
	row.position = Vector2(10.0, 10.0)
	row.size = Vector2(340.0, 50.0)
	row.add_theme_constant_override(&"separation", 6)
	host.add_child(row)
	var plain := scene.instantiate() as PixelButton
	plain.name = "Plain"
	plain.label_text = "Plain"
	row.add_child(plain)
	var expand := scene.instantiate() as PixelButton
	expand.name = "Expand"
	expand.label_text = "Expand"
	expand.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(expand)

	var narrow := VBoxContainer.new()
	narrow.name = "Narrow"
	narrow.position = Vector2(10.0, 80.0)
	narrow.size = Vector2(200.0, 150.0)
	host.add_child(narrow)
	var fitted := scene.instantiate() as PixelButton
	fitted.name = "Fitted"
	fitted.label_text = "Much too long for a narrow column"
	fitted.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	narrow.add_child(fitted)
	var natural := scene.instantiate() as PixelButton
	natural.name = "Natural"
	natural.label_text = "Natural"
	narrow.add_child(natural)

	# A caption that cannot fit even at the smallest font is trimmed by design;
	# the host is not audited for readable text, only for its geometry.
	var tiny_host := Control.new()
	tiny_host.name = "TinyHost"
	tiny_host.position = Vector2.ZERO
	tiny_host.size = Vector2(get_root().size)
	get_root().add_child(tiny_host)
	var tiny := VBoxContainer.new()
	tiny.name = "Tiny"
	tiny.position = Vector2(240.0, 80.0)
	tiny.size = Vector2(70.0, 100.0)
	tiny_host.add_child(tiny)
	var squeezed := scene.instantiate() as PixelButton
	squeezed.name = "Squeezed"
	squeezed.label_text = "A caption that can never fit in seventy pixels"
	squeezed.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tiny.add_child(squeezed)

	var grid := GridContainer.new()
	grid.name = "WrapGrid"
	grid.columns = 2
	grid.add_theme_constant_override(&"h_separation", 8)
	grid.position = Vector2(10.0, 250.0)
	grid.size = Vector2(294.0, 160.0)
	host.add_child(grid)
	var wrapped := scene.instantiate() as PixelButton
	wrapped.name = "Wrapped"
	wrapped.compact = true
	wrapped.wrap_label = true
	wrapped.label_text = "sg - Singapore / international"
	wrapped.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(wrapped)
	var wrapped_cjk := scene.instantiate() as PixelButton
	wrapped_cjk.name = "WrappedCjk"
	wrapped_cjk.compact = true
	wrapped_cjk.wrap_label = true
	wrapped_cjk.label_text = "sg - 新加坡 / 国际"
	wrapped_cjk.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(wrapped_cjk)

	var planks := VBoxContainer.new()
	planks.name = "Planks"
	planks.position = Vector2(11.0, 340.0)
	planks.size = Vector2(338.0, 160.0)
	host.add_child(planks)
	var plank := SettingsPlank.new()
	plank.name = "Plank"
	plank.set_label("E-ink device")
	plank.set_value("Не подключено")
	planks.add_child(plank)
	await _settle()

	var fitted_label := fitted.get_node("Label") as Label
	_check(is_equal_approx(plain.size.x, plain.custom_minimum_size.x),
		"kit: a plain button keeps its natural width")
	_check(expand.size.x > 10.0 and expand.custom_minimum_size.x == 0.0,
		"kit: an expand button leaves its width to the row")
	_check(is_equal_approx(fitted.size.x, 200.0), "kit: an expand button is exactly as wide as its column")
	_check(fitted_label.get_theme_font_size(&"font_size") < 16,
		"kit: a long caption steps its font down inside a narrow column")
	_check(TextFit.text_width(fitted_label.get_theme_font(&"font"), fitted_label.text,
		fitted_label.get_theme_font_size(&"font_size")) <= fitted_label.size.x + 0.5,
		"kit: the stepped-down caption is shown whole")
	_check(is_equal_approx(squeezed.size.x, 70.0) and squeezed.custom_minimum_size.x == 0.0,
		"kit: an impossible caption never widens its column")
	var natural_label := natural.get_node("Label") as Label
	_check(is_equal_approx(natural.custom_minimum_size.x,
		TextFit.text_width(natural_label.get_theme_font(&"font"), natural_label.text, 16) + 32.0),
		"kit: a button without the expand flag still asks for the width of its caption (%s)" % [
			natural.custom_minimum_size.x])
	var wrapped_label := wrapped.get_node("Label") as Label
	_check(wrapped_label.get_line_count() >= 2, "kit: wrap_label breaks a long caption onto a second line")
	_check(wrapped.size.y > 29.0, "kit: a wrapped button grows in height")
	_check(wrapped_label.get_visible_line_count() == wrapped_label.get_line_count(),
		"kit: every wrapped line of the caption is visible")
	_check((wrapped_cjk.get_node("Label") as Label).autowrap_mode == TextServer.AUTOWRAP_ARBITRARY,
		"kit: a Chinese caption wraps between glyphs")
	_check(is_equal_approx(plank.size.x, 338.0) and plank.custom_minimum_size.x == 0.0,
		"kit: a plank is as wide as its column and never wider")
	_check(plank.caption_label().get_theme_font_size(&"font_size") == 16,
		"kit: a caption that fits keeps the body font size")
	await _audit("kit buttons", host)
	var squeezed_rect := _rect(squeezed)
	_check(is_equal_approx(squeezed_rect.size.x, 70.0) and squeezed_rect.end.x <= 340.0 + 1.0,
		"kit: a trimmed caption still stays inside its column (%s)" % squeezed_rect)
	host.free()
	tiny_host.free()
	await process_frame


# ---------------------------------------------------------------------------------
# Screens: bounds in every locale at every size


func _test_screens(locale: String, size: Vector2i) -> void:
	var tag := "%s %dx%d" % [locale, size.x, size.y]
	var cases: Array[Array] = [
		["Home awake", _case_home_awake, 0.0],
		["Home asleep", _case_home_asleep, 0.0],
		["Home without a hero", _case_home_no_hero, 0.0],
		["JourneyStage", _case_journey, 0.0],
		["Settings folded", _case_settings_folded, 0.0],
		["Settings language drawer", _case_settings_language, 0.0],
		["Settings alarm drawer", _case_settings_alarm, 0.0],
		["Settings alarm drawer with exact-alarm prompt", _case_settings_alarm_exact, 0.0],
		["Settings Mi Fit idle", _case_settings_mifit_idle, 0.0],
		["Settings Mi Fit form", _case_settings_mifit_form, 0.0],
		["Settings Mi Fit form with an error", _case_settings_mifit_error, 0.0],
		["Settings Mi Fit email code", _case_settings_mifit_email, 0.0],
		["Settings Mi Fit connected", _case_settings_mifit_connected, 0.0],
		["Settings e-ink drawer", _case_settings_eink, 0.0],
		["Settings e-ink drawer linked", _case_settings_eink_linked, 0.0],
		["Settings demo links", _case_settings_demo, 0.0],
		["Settings reset modal", _case_settings_modal, 0.0],
		["Onboarding first run", _case_onboarding_first, 0.0],
		["Onboarding change window", _case_onboarding_change, 0.0],
		["Onboarding adjusted by Luma", _case_onboarding_adjusted, 0.0],
		["HeroCeremony", _case_ceremony, 0.8],
		["HeroCeremony without a hero", _case_ceremony_empty, 0.0],
		["LumaTutorial step 1", func() -> Node: return _case_tutorial(0), 0.6],
		["LumaTutorial step 2", func() -> Node: return _case_tutorial(1), 0.6],
		["LumaTutorial step 3", func() -> Node: return _case_tutorial(2), 0.6],
		["Oracle welcome", func() -> Node: return _case_oracle("welcome"), 0.0],
		["Oracle question", func() -> Node: return _case_oracle("chat"), 0.0],
		["Oracle result", func() -> Node: return _case_oracle("result"), 0.0],
		["Oracle offline", func() -> Node: return _case_oracle("error"), 0.0],
		["Morning PERFECT", func() -> Node: return _case_morning("PERFECT"), 0.0],
		["Morning GOOD", func() -> Node: return _case_morning("GOOD"), 0.0],
		["Morning BAD", func() -> Node: return _case_morning("BAD"), 0.0],
		["Morning TERRIBLE", func() -> Node: return _case_morning("TERRIBLE"), 0.0],
		["Morning MISSED", func() -> Node: return _case_morning("MISSED"), 0.0],
		["MorningChat greeting", func() -> Node: return _case_morning_chat("chat"), 0.0],
		["MorningChat offline", func() -> Node: return _case_morning_chat("error"), 0.0],
		["Chest closed", func() -> Node: return _case_chest("closed"), 0.0],
		["Chest closed with a Lucky Coin", func() -> Node: return _case_chest("lucky"), 0.0],
		["Chest reveal", func() -> Node: return _case_chest("reveal"), 0.6],
		["Chest empty", func() -> Node: return _case_chest("empty"), 0.0],
		["Death sheet", func() -> Node: return _case_death("sheet"), 0.0],
		["Death sheet with a phoenix feather", func() -> Node: return _case_death("feather"), 0.0],
		["Death fallback", func() -> Node: return _case_death("fallback"), 0.0],
		["Resurrection playing", func() -> Node: return await _case_resurrection("playing"), 0.0],
		["Resurrection won", func() -> Node: return await _case_resurrection("won"), 0.0],
		["Resurrection lost", func() -> Node: return await _case_resurrection("lost"), 0.0],
		["Inventory full", _case_inventory, 0.0],
		["Inventory empty", _case_inventory_empty, 0.0],
		["Journal full", _case_journal, 0.0],
		["Journal empty", _case_journal_empty, 0.0],
		["Mosaic", _case_mosaic, 0.0],
		["Heroes", _case_heroes, 0.0],
		["Guide", _case_guide, 0.0],
		["SleepPlan result", func() -> Node: return _case_sleep_plan("result"), 0.0],
		["SleepPlan expanded", func() -> Node: return _case_sleep_plan("expanded"), 0.0],
		["SleepPlan expired", func() -> Node: return _case_sleep_plan("expired"), 0.0],
		["SleepPlan error", func() -> Node: return _case_sleep_plan("error"), 0.0],
		["SleepPlan loading", func() -> Node: return _case_sleep_plan("loading"), 0.0],
		["ArtGallery", _case_art_gallery, 0.0],
	]
	for entry: Array in cases:
		var what: String = "%s: %s" % [tag, entry[0]]
		var screen: Node = await (entry[1] as Callable).call()
		await _settle(float(entry[2]))
		_check(screen != null, "%s: spawned" % what)
		if screen != null:
			await _audit(what, screen)
		await _despawn(screen)
	_sync.call("set_alarm_enabled", false)
	get_root().get_node("MifitState").call("disconnect_meta")
	get_root().get_node("MifitState").call("clear_sleep_plan")
	get_root().get_node("EinkService").call("clear_config")


func _case_home_awake() -> Node:
	_seed(_hero_game())
	return _spawn(HOME)


func _case_home_asleep() -> Node:
	_seed(_hero_game(), {"pendingBedTime": BED_MIN})
	return _spawn(HOME)


func _case_home_no_hero() -> Node:
	_seed()
	return _spawn(NO_HERO_HOME)


func _case_journey() -> Node:
	_seed(_hero_game())
	return _spawn(Routes.scene_path(Routes.JOURNEY))


func _spawn_settings() -> Node:
	var screen: Node = (load(SETTINGS_SCENE) as PackedScene).instantiate()
	screen.call("set_services", _sync, get_root().get_node_or_null("ApiClient"),
		get_root().get_node_or_null("EinkService"))
	get_root().add_child(screen)
	return screen


func _case_settings_folded() -> Node:
	_seed(_hero_game())
	return _spawn_settings()


func _case_settings_language() -> Node:
	var screen := _case_settings_folded()
	screen.call("set_drawer", "language", true)
	return screen


func _case_settings_alarm() -> Node:
	_seed(_hero_game())
	_sync.call("set_alarm_enabled", true)
	return _spawn_settings()


func _case_settings_alarm_exact() -> Node:
	var bridge := _sync.get_bridge() as MockBridge
	bridge.version = "0.2.0"
	bridge.exact_alarms = false
	var screen := _case_settings_alarm()
	bridge.version = ""
	bridge.exact_alarms = true
	return screen


func _case_settings_mifit_idle() -> Node:
	var screen := _case_settings_folded()
	screen.call("set_drawer", "mifit", true)
	return screen


func _case_settings_mifit_form() -> Node:
	var screen := _case_settings_mifit_idle()
	(_find(screen, "MiFitLoginButton") as PixelButton).pressed.emit()
	return screen


func _case_settings_mifit_error() -> Node:
	var screen := _case_settings_mifit_form()
	(_find(screen, "MiFitError") as Label).text = tr("Xiaomi rejected the sign-in. Check the login, the password and the region, then try again.")
	return screen


func _case_settings_mifit_email() -> Node:
	var screen := _case_settings_mifit_form()
	screen.set("_mifit_phase", "email_code")
	screen.call("_render_mifit")
	return screen


func _case_settings_mifit_connected() -> Node:
	get_root().get_node("MifitState").call("set_connected", "sg",
		int(Time.get_unix_time_from_system() * 1000.0))
	return _case_settings_mifit_idle()


func _case_settings_eink() -> Node:
	var screen := _case_settings_folded()
	screen.call("set_drawer", "eink", true)
	return screen


func _case_settings_eink_linked() -> Node:
	var screen := _case_settings_eink()
	get_root().get_node("EinkService").call("set_config", "quote-42", "dot_app_" + "x".repeat(24))
	screen.call("_refresh_values")
	return screen


func _case_settings_demo() -> Node:
	_seed(_hero_game({"demoMode": true}))
	return _spawn_settings()


func _case_settings_modal() -> Node:
	var screen := _case_settings_folded()
	(_find(screen, "ResetRow") as SettingsPlank).pressed.emit()
	return screen


func _case_onboarding(options: Dictionary) -> Node:
	var screen: Node = (load(Routes.scene_path(Routes.ONBOARDING)) as PackedScene).instantiate()
	screen.call("setup", options)
	get_root().add_child(screen)
	return screen


func _case_onboarding_first() -> Node:
	return _case_onboarding({})


func _case_onboarding_change() -> Node:
	return _case_onboarding({"mode": "change"})


func _case_onboarding_adjusted() -> Node:
	return _case_onboarding({"source": "oracle", "bedMin": 615, "wakeMin": 1080})


func _case_ceremony() -> Node:
	_seed(_hero_game())
	return _spawn(Routes.scene_path(Routes.HERO_CEREMONY))


func _case_ceremony_empty() -> Node:
	_seed()
	return _spawn(Routes.scene_path(Routes.HERO_CEREMONY))


func _case_tutorial(step: int) -> Node:
	var screen: Node = _spawn(Routes.scene_path(Routes.LUMA_TUTORIAL))
	for index: int in range(step):
		screen.call("next_pressed")
	return screen


func _case_oracle(phase: String) -> Node:
	_seed()
	var screen: Node = (load(Routes.scene_path(Routes.TAVERN_ORACLE)) as PackedScene).instantiate()
	var reply := func(_turns: Array, _tag: String) -> Dictionary:
		match phase:
			"chat":
				return {"ok": true, "reply": {"message": "When do you finish work?",
					"suggestions": ["In the evening", "Late at night"]}}
			"result":
				return {"ok": true, "reply": {"message": "Rest by eleven.", "suggestions": [],
					"recommendation": WINDOW}}
			_:
				return {"ok": false, "status": 503}
	screen.call("set_transport", reply)
	get_root().add_child(screen)
	if phase != "welcome":
		screen.call("_fetch")
	return screen


func _case_morning(outcome: String) -> Node:
	var missed: bool = outcome == "MISSED"
	var pixel: String = "BLACK"
	if outcome == "PERFECT":
		pixel = "GOLD"
	elif outcome == "GOOD":
		pixel = "GRAY"
	_seed(_hero_game({"hp": 7}), {"lastEvaluation": {
		"bedTime": null if missed else BED_MIN, "wakeTime": null if missed else WAKE_MIN,
		"score": 40.0, "outcome": outcome, "hpDelta": 0, "xp": 0, "pixel": pixel,
	}})
	return _spawn(Routes.scene_path(Routes.MORNING))


func _case_morning_chat(phase: String) -> Node:
	_seed(_hero_game(), {"lastEvaluation": _evaluation("GOOD")})
	var screen: Node = (load(Routes.scene_path(Routes.MORNING_CHAT)) as PackedScene).instantiate()
	screen.call("set_transport", func(_turns: Array, _context: Dictionary, _tag: String) -> Dictionary:
		if phase == "error":
			return {"ok": false, "status": 503}
		return {"ok": true, "reply": {"message": "Good morning! A solid night.",
			"suggestions": ["Thanks"]}})
	get_root().add_child(screen)
	return screen


func _case_chest(stage: String) -> Node:
	var artifacts: Array = ["lucky_coin"] if stage == "lucky" else []
	_seed({
		"window": Types.sleep_window(BED_MIN, WAKE_MIN),
		"hero": Types.hero("knight", "Knight", 2, 40),
		"artifacts": artifacts,
		"onboardingDone": true,
	}, {"pendingChest": stage != "empty"})
	var screen: Node = _spawn(Routes.scene_path(Routes.CHEST))
	if stage == "reveal":
		screen.set("loot", Types.chest_loot("rare", "warm_blanket", null))
		screen.call("_show_reveal")
	elif stage == "empty":
		screen.set("tried_empty", true)
		screen.call("_layout")
	return screen


func _case_death(kind: String) -> Node:
	if kind == "fallback":
		_seed()
	else:
		_seed({
			"window": Types.sleep_window(BED_MIN, WAKE_MIN),
			"hero": Types.hero("knight", "Knight", 2, 40),
			"hp": 0,
			"artifacts": ["phoenix_feather"] if kind == "feather" else [],
			"onboardingDone": true,
		})
	return _spawn(Routes.scene_path(Routes.DEATH))


func _case_resurrection(phase: String) -> Node:
	_seed({
		"window": Types.sleep_window(BED_MIN, WAKE_MIN),
		"hero": Types.hero("knight", "Knight", 2, 40),
		"hp": 0,
		"onboardingDone": true,
	})
	var screen: Node = _spawn(Routes.scene_path(Routes.RESURRECTION))
	if phase != "playing":
		var hits: Array[bool] = []
		hits.assign([true, true, false] if phase == "won" else [false, false, false])
		for hit: bool in hits:
			for index: int in range(600):
				if bool(screen.call("is_ready_for_tap")):
					break
				await process_frame
			var zone: Dictionary = screen.get("zone")
			var center: float = float(zone.startPct) + float(zone.widthPct) / 2.0
			var miss: float = 0.0 if float(zone.startPct) > 0.0 else 1.0
			screen.call("force_zone_and_cursor_for_test", zone,
				center / 100.0 if hit else miss)
			screen.call("trigger_tap_for_test")
	await process_frame
	return screen


func _case_inventory() -> Node:
	_seed({
		"artifacts": [
			"iron_armor", "iron_armor", "coffee_amulet", "hourglass", "lucky_coin",
			"phoenix_feather", "warm_blanket", "night_watch", "second_wind", "alarm_bell",
		],
		"cosmetics": ["cosmetic_hat", "cosmetic_aura", "cosmetic_pet", "cosmetic_ember", "cosmetic_frame"],
		"equipped": {"armor": "iron_armor", "utilities": "coffee_amulet", "charm": "cosmetic_hat"},
		"nights": [_night("2026-12-01", BED_MIN, WAKE_MIN, 40.0, "BAD", -1, "BLACK")],
	})
	return _spawn(INVENTORY_SCENE)


func _case_inventory_empty() -> Node:
	_seed({"artifacts": [], "cosmetics": []})
	return _spawn(INVENTORY_SCENE)


func _case_journal() -> Node:
	var nights: Array = []
	var outcomes: Array[String] = ["PERFECT", "GOOD", "BAD", "TERRIBLE"]
	var pixels: Array[String] = ["GOLD", "GRAY", "BLACK", "BLACK"]
	for index: int in range(14):
		nights.append(_night("2026-11-%02d" % (1 + index), BED_MIN + (index % 4) * 15,
			WAKE_MIN - (index % 3) * 10, 50.0 + float(index % 5) * 10.0,
			outcomes[index % 4], [1, 0, -1, -2][index % 4], pixels[index % 4]))
	_seed({"nights": nights})
	return _spawn(JOURNAL_SCENE)


func _case_journal_empty() -> Node:
	_seed({"nights": []})
	return _spawn(JOURNAL_SCENE)


func _case_mosaic() -> Node:
	var nights: Array = []
	for index: int in range(40):
		nights.append(_night("2026-10-%02d" % (1 + index % 28), BED_MIN, WAKE_MIN, 90.0,
			["PERFECT", "GOOD", "BAD"][index % 3], 0, ["GOLD", "GRAY", "BLACK"][index % 3]))
	_seed(_hero_game({"hero": Types.hero("knight", "Knight", 5, 700),
		"perfectWeekStreak": 4, "nights": nights}))
	var screen := _spawn(MOSAIC_SCENE)
	screen.set("share_dir", _sandbox)
	return screen


func _case_heroes() -> Node:
	_seed(_hero_game({"hero": Types.hero("mage", "Mage", 2, 40)}))
	var screen := _spawn("res://scenes/heroes/Heroes.tscn")
	screen.set("navigation_enabled", false)
	return screen


func _case_guide() -> Node:
	_seed(_hero_game())
	return _spawn(GUIDE_SCENE)


func _case_sleep_plan(phase: String) -> Node:
	var payload := {
		"status": "ok",
		"fetchedAt": "2026-12-01T00:00:00Z",
		"lumaMessage": "Luma reads the stars.",
		"plan": {"bedTime": "23:00", "wakeTime": "07:00", "reason": "Steady morning anchor",
			"ritualSteps": ["Dim the lights", "Read ten pages", "Breathe slowly"]},
		"stats": {"totalNights": 7, "avgDurationMin": 480, "avgBedTime": "23:00",
			"avgWakeTime": "07:00", "avgDeepPct": 20, "consistencyScore": 90},
	}
	var answers := {
		"result": {"ok": true, "cached": false, "plan_data": payload},
		"expanded": {"ok": true, "cached": false, "plan_data": payload},
		"expired": {"ok": false, "session_expired": true, "status": 401, "error": "No session"},
		"error": {"ok": false, "status": 0, "error": "Network request failed"},
	}
	var screen: Node = (load(SLEEP_PLAN_SCENE) as PackedScene).instantiate()
	if phase == "loading":
		screen.call("set_transport", func(_tag: String, _force: bool) -> Dictionary:
			await create_timer(30.0).timeout
			return answers["result"])
	else:
		screen.call("set_transport",
			func(_tag: String, _force: bool) -> Dictionary: return answers[phase])
	get_root().add_child(screen)
	if phase == "expanded":
		screen.call("_toggle_details")
	return screen


func _case_art_gallery() -> Node:
	return _spawn(ART_GALLERY_SCENE)


# ---------------------------------------------------------------------------------
# Settings: touch scrolling against the real screen


func _test_settings_gestures(locale: String, size: Vector2i) -> void:
	var tag := "%s %s %dx%d" % ["Settings gestures", locale, size.x, size.y]
	_seed(_hero_game())
	var mifit: Node = get_root().get_node("MifitState")
	mifit.call("disconnect_meta")
	var screen := _case_settings_mifit_form()
	await _settle()
	var scroll := _find(screen, "Scroll") as TouchScroll
	var plank := _find(screen, "MiFitRow") as SettingsPlank
	_check(scroll != null and plank != null, "%s: list and Mi Fit plank exist" % tag)
	_check(_limit(scroll) > 150, "%s: the open Mi Fit form makes the list scrollable (%d px)" % [
		tag, _limit(scroll)])

	var counted := {}
	for node_name: String in ["MiFitRow", "Regionde", "MiFitConnectButton", "EinkRow",
			"HeroesRow", "JournalRow", "GuideRow"]:
		var control: Node = _find(screen, node_name)
		_check(control != null, "%s: %s exists" % [tag, node_name])
		if control == null:
			continue
		counted[node_name] = 0
		control.connect("pressed", func() -> void: counted[node_name] = int(counted[node_name]) + 1)
	var region: Variant = screen.get("_region")

	for family: StringName in FAMILIES:
		var step := "%s %s" % [tag, family]
		var base := counted.duplicate()

		# (a) a drag that starts on a plank, 120 px along the list
		var drag := await _drag_from(family, scroll, plank, 120.0)
		_check(int(drag.moved) == int(drag.expected) and absi(int(drag.moved)) >= 40,
			"%s: a drag from the Mi Fit plank scrolls by more than 40 px (%d of %d)" % [
				step, drag.moved, drag.expected])
		_check(int(counted["MiFitRow"]) == int(base["MiFitRow"]),
			"%s: the plank under the finger is not toggled" % step)
		_check(bool(screen.call("drawer_open", "mifit")), "%s: the drawer stays open while scrolling" % step)

		# (b) a drag that starts on a button inside the drawer, 90 px
		var button := _find(screen, "Regionde")
		drag = await _drag_from(family, scroll, button, 90.0)
		_check(int(drag.moved) == int(drag.expected) and absi(int(drag.moved)) >= 40,
			"%s: a drag from a region button scrolls (%d of %d)" % [step, drag.moved, drag.expected])
		_check(int(counted["Regionde"]) == int(base["Regionde"]) and screen.get("_region") == region,
			"%s: the region button is not chosen" % step)
		_check(not (button as PixelButton).is_pressed(), "%s: the region button is released after the drag" % step)
		drag = await _drag_from(family, scroll, _find(screen, "MiFitConnectButton"), 90.0)
		_check(int(drag.moved) == int(drag.expected) and absi(int(drag.moved)) >= 40,
			"%s: a drag from the Connect button scrolls (%d of %d)" % [step, drag.moved, drag.expected])
		_check(int(counted["MiFitConnectButton"]) == int(base["MiFitConnectButton"]),
			"%s: Connect is not pressed" % step)

		# (c) from the drawer background and from a text field
		drag = await _drag_from(family, scroll, _find(screen, "MiFitTitle"), 80.0)
		_check(int(drag.moved) == int(drag.expected) and absi(int(drag.moved)) >= 40,
			"%s: a drag from the drawer background scrolls (%d of %d)" % [step, drag.moved, drag.expected])
		var username := _find(screen, "MiFitUsername") as LineEdit
		drag = await _drag_from(family, scroll, username, 80.0)
		_check(int(drag.moved) == int(drag.expected),
			"%s: a drag from the login field scrolls (%d of %d)" % [step, drag.moved, drag.expected])
		_check(username.text.is_empty(), "%s: dragging the login field types nothing" % step)

		# (c) a short tap still toggles the plank
		await _reveal(plank)
		var taps: int = int(counted["MiFitRow"])
		await _tap(family, _center(plank))
		_check(int(counted["MiFitRow"]) == taps + 1, "%s: a tap presses the plank" % step)
		_check(not bool(screen.call("drawer_open", "mifit")), "%s: a tap folds the drawer" % step)
		await _tap(family, _center(plank))
		_check(bool(screen.call("drawer_open", "mifit")), "%s: a second tap unfolds it again" % step)

		# (c) a tap on a toggle knob flips it: the knob itself ignores the
		# pointer, so the plank under it takes the tap.
		var sound := _find(screen, "SoundRow") as SettingsPlank
		await _reveal(sound)
		var knob := sound.accessory()
		var toggle := knob as SettingsToggle
		var was_on: bool = toggle.is_on()
		await _tap(family, _center(knob))
		_check(toggle.is_on() != was_on, "%s: a tap on a toggle knob flips it" % step)
		await _tap(family, _center(knob))
		_check(toggle.is_on() == was_on, "%s: a second tap on the knob flips it back" % step)

		# (c) a short tap focuses a text field and the keyboard reaches it. A
		# LineEdit takes focus from mouse events only: with mouse emulation
		# switched off no raw touch can focus one anywhere in Godot, so this
		# runs for every family that delivers a mouse event. A phone always
		# does; `android` is the order its touch screen delivers.
		if family != TOUCH:
			await _reveal(username)
			await _tap(family, _center(username))
			_check(username.has_focus(), "%s: tapping the login field focuses it" % step)
			await _type("luma")
			_check(username.text == "luma", "%s: typing reaches the login field ('%s')" % [step, username.text])
			var password := _find(screen, "MiFitPassword") as LineEdit
			await _reveal(password)
			await _tap(family, _center(password))
			_check(password.has_focus() and not username.has_focus(),
				"%s: tapping the password field moves the focus there" % step)
			await _type("s3cret")
			_check(password.text == "s3cret" and password.secret and username.text == "luma",
				"%s: typing reaches the password field only ('%s')" % [step, password.text])
			_check(scroll.get_global_rect().grow(1.0).encloses(_rect(password)),
				"%s: the focused password field is scrolled into view" % step)
			password.text = ""
			username.text = ""
			username.release_focus()
			await _frames(2)
		_check(int(counted["MiFitRow"]) == taps + 2
			and int(counted["EinkRow"]) == int(base["EinkRow"])
			and int(counted["HeroesRow"]) == int(base["HeroesRow"])
			and int(counted["JournalRow"]) == int(base["JournalRow"])
			and int(counted["GuideRow"]) == int(base["GuideRow"]),
			"%s: nothing else was pressed meanwhile" % step)

	# (d) the alarm wheel keeps its own drag. The alarm is switched on the way
	# a player does, with a tap on the alarm plank.
	scroll.scroll_vertical = 0
	await _frames(2)
	await _reveal(_find(screen, "AlarmRow"))
	await _tap(ANDROID, _center(_find(screen, "AlarmRow")))
	await _settle()
	_check(bool(_sync.call("alarm_enabled")) and bool(screen.call("drawer_open", "alarm")),
		"%s: a tap on the alarm plank switches the alarm on and opens the wake wheel" % tag)
	var wheel := _find(screen, "WakeWheel") as WheelPicker
	_check(not wheel.get_values().is_empty(), "%s: the wake wheel is filled" % tag)
	await _reveal(wheel)
	var wheel_anchor: int = scroll.scroll_vertical
	var wheel_before: int = wheel.get_value()
	await _drag(ANDROID, _center(wheel), Vector2(0, -80))
	_check(scroll.scroll_vertical == wheel_anchor, "%s: dragging the wake wheel leaves the list alone" % tag)
	_check(wheel.get_value() == wheel_before + 30, "%s: dragging the wake wheel turns it (%d -> %d)" % [
		tag, wheel_before, wheel.get_value()])
	var hint_drag := await _drag_from(ANDROID, scroll, _find(screen, "WakeTimeHint"), 60.0)
	_check(int(hint_drag.moved) == int(hint_drag.expected) and absi(int(hint_drag.moved)) >= 40,
		"%s: a drag from the drawer around the wheel scrolls the list (%d of %d)" % [
			tag, hint_drag.moved, hint_drag.expected])
	scroll.scroll_vertical = 0
	await _frames(2)
	await _reveal(_find(screen, "AlarmRow"))
	await _tap(ANDROID, _center(_find(screen, "AlarmRow")))
	await _settle()
	_check(not bool(_sync.call("alarm_enabled")) and not bool(screen.call("drawer_open", "alarm")),
		"%s: a second tap switches the alarm off again" % tag)
	# Hand the wake minute back to the sleep window for the next pass.
	_sync.call("set_alarm_enabled", false)
	_sync.call("set_alarm_wake_min", -1)

	# (e) no scrollbar, at rest and after all the gestures
	_check(not scroll.get_v_scroll_bar().visible and not scroll.get_h_scroll_bar().visible,
		"%s: no scrollbar is visible" % tag)
	_check(scroll.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_SHOW_NEVER
		and scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED,
		"%s: the scrollbar policy hides both bars" % tag)
	_check(is_equal_approx(scroll.size.x, 360.0 - 22.0)
		and is_equal_approx(_find(screen, "Rows").size.x, scroll.size.x),
		"%s: the rows are exactly as wide as the list (%s in %s)" % [
			tag, _find(screen, "Rows").size, scroll.size])
	await _audit("%s: after the gestures" % tag, screen)

	# A flick coasts to a stop inside the list.
	scroll.scroll_vertical = 0
	await _frames(2)
	await _flick(ANDROID, _center(_find(screen, "WindowRow")), Vector2(0, -120))
	_check(scroll.is_flinging(), "%s: a flick keeps the list coasting" % tag)
	await _settle_fling(scroll)
	_check(scroll.scroll_vertical >= 120 - DEADZONE and scroll.scroll_vertical <= _limit(scroll),
		"%s: the flick stops inside the list (%d of %d)" % [tag, scroll.scroll_vertical, _limit(scroll)])
	mifit.call("disconnect_meta")
	await _despawn(screen)


## How far the content of `scroll` can still travel.
func _limit(scroll: ScrollContainer) -> int:
	return scroll.get_v_scroll_bar().max_value - scroll.get_v_scroll_bar().page


## Brings `control` into view from the top of its list, then drags the finger
## away from it by `distance` px along the way the list can still travel: up
## (the list moves on) while there is content below, down (the list moves
## back) once the control sits near the end. Returns the signed scroll change
## and the change a finger that is followed 1:1 must produce.
func _drag_from(family: StringName, scroll: TouchScroll, control: Control, distance: float) -> Dictionary:
	scroll.scroll_vertical = 0
	await _frames(2)
	await _reveal(control)
	var anchored: int = scroll.scroll_vertical
	var ahead: int = _limit(scroll) - anchored
	var travel: float = minf(distance, floorf(float(maxi(ahead, anchored) + DEADZONE) / 10.0) * 10.0)
	var finger := Vector2(0, -travel) if ahead >= anchored else Vector2(0, travel)
	await _drag(family, _center(control), finger)
	return {
		"moved": scroll.scroll_vertical - anchored,
		"expected": -int(finger.y) - signf(-finger.y) * DEADZONE,
	}


## Types into the focused control the way the keyboard does.
func _type(text: String) -> void:
	for index: int in range(text.length()):
		var character := text[index]
		for down: bool in [true, false]:
			var event := InputEventKey.new()
			event.keycode = OS.find_keycode_from_string(character.to_upper())
			event.unicode = character.unicode_at(0)
			event.pressed = down
			get_root().push_input(event, true)
	await process_frame


# ---------------------------------------------------------------------------------
# Settings: the navigation planks scroll the list, and a tap opens their route


func _test_settings_nav_rows(locale: String, size: Vector2i) -> void:
	var tag := "%s %dx%d" % [locale, size.x, size.y]
	var router := get_root().get_node("SceneRouter") as SceneRouterNode
	_seed(_hero_game({"hero": Types.hero("mage", "Mage", 2, 40),
		 "nights": [_night("2026-12-01", BED_MIN, WAKE_MIN, 90.0, "PERFECT", 0, "GOLD")]}))

	# The planks, their captions and their place in the list, once per pass.
	var screen := _case_settings_folded()
	await _settle()
	var planks: Dictionary = {}
	for entry: Array in NAV_ROWS:
		var found := _find(screen, entry[0]) as SettingsPlank
		_check(found != null, "%s: Settings has a %s plank" % [tag, entry[0]])
		if found != null:
			planks[entry[0]] = found
	if planks.size() == NAV_ROWS.size():
		var heroes := planks["HeroesRow"] as SettingsPlank
		var journal := planks["JournalRow"] as SettingsPlank
		var rows: Node = heroes.get_parent()
		var plain: bool = rows != null and rows.name == &"Rows"
		for entry: Array in NAV_ROWS:
			var plank: SettingsPlank = planks[entry[0]]
			plain = plain and plank.get_parent() == rows and plank.accessory() == null \
				and not plank.value_label().visible
		_check(plain, "%s: Heroes, Sleep journal and Guide are plain links in the Rows list" % tag)
		_check(heroes.get_index() + 1 == journal.get_index()
				and journal.get_index() + 1 == (planks["GuideRow"] as Node).get_index(),
				"%s: Heroes and Sleep journal sit right above the Guide plank" % tag)
		for row_name: String in NAV_CAPTIONS:
			var caption: Label = (planks[row_name] as SettingsPlank).caption_label()
			_check(caption.text == String(NAV_CAPTIONS[row_name])
					and _shown_text(caption) == tr(String(NAV_CAPTIONS[row_name]))
					and not _shown_text(caption).is_empty(),
					"%s: %s reads '%s'" % [tag, row_name, _shown_text(caption)])
	await _despawn(screen)

	# Every plank: a drag scrolls and opens nothing; a tap opens its route.
	for entry: Array in NAV_ROWS:
		var what := "%s: %s" % [tag, entry[0]]
		var path: String = Routes.scene_path(entry[1])
		_check(not path.is_empty() and ResourceLoader.exists(path),
				"%s: route %s has a scene" % [what, path])
		screen = _case_settings_folded()
		await _settle()
		var plank := _find(screen, entry[0]) as SettingsPlank
		var scroll := _find(screen, "Scroll") as TouchScroll
		_check(plank != null and scroll != null, "%s: the plank and the list exist" % what)
		if plank == null or scroll == null:
			await _despawn(screen)
			continue
		var pressed := [0]
		plank.pressed.connect(func() -> void: pressed[0] += 1)

		for family: StringName in FAMILIES:
			var step := "%s drag %s" % [what, family]
			scroll.scroll_vertical = 0
			await _frames(2)
			await _reveal(plank)
			var anchored: int = scroll.scroll_vertical
			var room: int = _limit(scroll) - anchored
			_check(room >= 100, "%s: the list can still scroll from the plank (%d px)" % [step, room])
			var travel: float = minf(120.0, floorf(float(room + DEADZONE) / 10.0) * 10.0)
			await _drag(family, _center(plank), Vector2(0, -travel))
			_check(scroll.scroll_vertical == anchored + int(travel) - DEADZONE,
					"%s: a drag from the plank scrolls (%d of %d)" % [
						step, scroll.scroll_vertical - anchored, int(travel) - DEADZONE])
			_check(pressed[0] == 0, "%s: the plank under the finger is not pressed" % step)
			_check(not router.is_transitioning() and router.current_path().is_empty()
					and current_scene == null,
					"%s: nothing is opened by the drag" % step)

		# A tap opens the route through the real router, which swaps Settings out.
		var changes: Array[Dictionary] = []
		var on_changed := func(target: String, params: Dictionary) -> void:
			changes.append({"path": target, "params": params.duplicate(true)})
		router.scene_changed.connect(on_changed)
		current_scene = screen
		await _reveal(plank)
		await _tap(ANDROID, _center(plank))
		_check(pressed[0] == 1 and router.is_transitioning(),
				"%s: a tap presses the plank and starts a router transition" % what)
		var finished: bool = await _await_router(router)
		var opened: Node = current_scene
		_check(finished and not router.is_transitioning() and router.current_path() == path,
				"%s: a tap opens %s (%s)" % [what, path, router.current_path()])
		_check(opened != null and opened != screen and opened.scene_file_path == path
				and _has_script(opened, String(entry[2])),
				"%s: the route is shown by %s" % [what, entry[2]])
		_check(not is_instance_valid(screen), "%s: Settings was swapped out" % what)
		_check(changes.size() == 1 and String(changes[0].path) == path
				and (changes[0].params as Dictionary).is_empty(),
				"%s: scene_changed reports the route once, without params" % what)
		_check(router.can_go_back(), "%s: Back returns to Settings" % what)
		router.scene_changed.disconnect(on_changed)
		await _despawn(opened)
		_check(current_scene == null and router.current_path().is_empty() and not router.can_go_back(),
				"%s: the router is idle again" % what)


## Waits for a router transition to end; false if it is still running five
## seconds later.
func _await_router(router: SceneRouterNode) -> bool:
	var deadline: int = Time.get_ticks_msec() + 5000
	while router.is_transitioning() and Time.get_ticks_msec() < deadline:
		await process_frame
	await process_frame
	return not router.is_transitioning()


# ---------------------------------------------------------------------------------
# Other scrollable screens: a drag from a row scrolls and does not activate it


func _test_other_scroll_screens(locale: String, size: Vector2i) -> void:
	var tag := "%s %dx%d" % [locale, size.x, size.y]
	var what := "Journal drag %s" % tag
	var screen := _case_journal()
	await _settle()
	var scroll := _find(screen, "Scroll") as TouchScroll
	var card := _find(screen, "NightCard_0") as Control
	var anchored: int = scroll.scroll_vertical
	await _drag(ANDROID, _center(card), Vector2(0, -120))
	_check(scroll.scroll_vertical == anchored + 120 - DEADZONE,
		"%s: a drag from a night card scrolls (%d)" % [what, scroll.scroll_vertical - anchored])
	await _audit("%s: after the drag" % what, screen)
	await _despawn(screen)

	what = "Inventory drag %s" % tag
	screen = _case_inventory()
	await _settle()
	scroll = _find(screen, "Scroll") as TouchScroll
	var item := _find(screen, "Item_iron_armor") as Button
	var presses := [0]
	item.pressed.connect(func() -> void: presses[0] += 1)
	var game_state := get_root().get_node("GameState")
	var equipped: Dictionary = ((game_state.get("state") as Dictionary).game.equipped as Dictionary).duplicate(true)
	anchored = scroll.scroll_vertical
	await _drag(ANDROID, _center(item), Vector2(0, -60))
	_check(scroll.scroll_vertical == anchored + 60 - DEADZONE,
		"%s: a drag from an item row scrolls (%d)" % [what, scroll.scroll_vertical - anchored])
	_check(presses[0] == 0
		and ((game_state.get("state") as Dictionary).game.equipped as Dictionary) == equipped,
		"%s: the item row is neither pressed nor equipped" % what)
	await _reveal(_find(screen, "Item_iron_armor"))
	await _tap(ANDROID, _center(_find(screen, "Item_iron_armor")))
	_check(presses[0] == 1, "%s: a tap on the same row still unequips it" % what)
	await _despawn(screen)

	what = "Guide drag %s" % tag
	screen = _case_guide()
	await _settle()
	scroll = _find(screen, "Scroll") as TouchScroll
	await _drag_within(what, scroll, _find(screen, "ScoringPanel"), 90.0)
	await _despawn(screen)

	what = "SleepPlan drag %s" % tag
	screen = _case_sleep_plan("expanded")
	await _settle()
	scroll = _find(screen, "Scroll") as TouchScroll
	var toggle := _find(screen, "ExpandToggle")
	var toggles := [0]
	toggle.connect("pressed", func() -> void: toggles[0] += 1)
	await _drag_within(what, scroll, toggle, 120.0)
	_check(toggles[0] == 0, "%s: the plan button is not toggled" % what)
	await _despawn(screen)

	what = "ArtGallery drag %s" % tag
	screen = _case_art_gallery()
	await _settle()
	scroll = _find(screen, "Scroll") as TouchScroll
	var backs := [0]
	_find(screen, "BackButton").connect("pressed", func() -> void: backs[0] += 1)
	anchored = scroll.scroll_vertical
	await _drag(ANDROID, Vector2(180.0, size.y * 0.75), Vector2(0, -120))
	_check(scroll.scroll_vertical == anchored + 120 - DEADZONE,
		"%s: a drag over the gallery scrolls (%d)" % [what, scroll.scroll_vertical - anchored])
	_check(backs[0] == 0, "%s: nothing is activated by the drag" % what)
	await _despawn(screen)

	what = "Mosaic drag %s" % tag
	screen = _case_mosaic()
	await _settle()
	scroll = _find(screen, "Scroll") as TouchScroll
	var shares := [0]
	(screen.get_sheet() as MosaicSheet).share_pressed.connect(func() -> void: shares[0] += 1)
	await _drag_within(what, scroll, _find(screen, "ShareButton"), 100.0)
	_check(shares[0] == 0, "%s: the share plate is not pressed" % what)
	await _test_mosaic_share(tag, screen, scroll, shares)
	await _despawn(screen)


## A rect of the 2160 px-wide mosaic sheet, scaled the way MosaicSheet places
## its overlays.
func _sheet_rect(rect: Dictionary, k: float) -> Rect2:
	return Rect2(
		Vector2(roundf(float(rect.x) * k), roundf(float(rect.y) * k)),
		Vector2(roundf(float(rect.w) * k), roundf(float(rect.h) * k))
	)


## The SHARE word is typeset straight onto the inpainted wooden plaque: no flat
## cover rectangle is left over the painting, the whole plaque is the button,
## the word is at rest after the drag above, and a tap sinks it while the
## plaque is held and shares exactly once.
func _test_mosaic_share(tag: String, screen: Node, scroll: TouchScroll, shares: Array) -> void:
	var what := "Mosaic share %s" % tag
	var sheet := screen.get_sheet() as MosaicSheet
	var button := _find(screen, "ShareButton") as Button
	_check(sheet != null and button != null, "%s: the sheet and its ShareButton exist" % what)
	if sheet == null or button == null:
		return
	var k: float = sheet.size.x / MosaicSheet.SRC_W
	var plaque := _sheet_rect(MosaicSheet.SHARE_PLAQUE_RECT, k)
	var type_area := _sheet_rect(MosaicSheet.SHARE_RECT, k)
	_check(button.get_parent() == sheet, "%s: the button lies on the sheet" % what)
	_check(Rect2(button.position, button.size) == plaque,
		"%s: the whole wooden plaque is the button (%s of %s)" % [
			what, Rect2(button.position, button.size), plaque])
	_check(button.flat and button.text.is_empty()
			and button.get_theme_stylebox(&"normal") is StyleBoxEmpty
			and button.get_theme_stylebox(&"pressed") is StyleBoxEmpty,
			"%s: the button paints nothing over the plaque" % what)
	_check(sheet.find_children("*", "ColorRect", true, false).is_empty(),
			"%s: no flat cover rectangle is painted over the sheet" % what)

	var word: Label = null
	for child: Node in sheet.get_children():
		if child is Label and (child as Label).text == sheet.get_share_text():
			word = child
	_check(word != null and not sheet.get_share_text().is_empty(),
			"%s: the SHARE word '%s' is typeset as a label on the sheet" % [what, sheet.get_share_text()])
	if word == null:
		return
	var word_rect := Rect2(word.position, word.size)
	_check(word_rect == type_area, "%s: the word sits in the plaque's safe type area (%s of %s)" % [
		what, word_rect, type_area])
	_check(plaque.grow(-1.0).encloses(word_rect),
			"%s: the word stays inside the plaque, clear of its bevel and rivets" % what)
	_check(word.modulate == Color.WHITE, "%s: the word is at rest after the drag" % what)

	# A tap: the word sinks while the plaque is held, and one share is saved.
	var rest: Vector2 = word.position
	var sink: float = float(maxi(1, roundi(3.0 * k)))
	await _reveal(button)
	var point := _center(button)
	_down(ANDROID, point)
	await process_frame
	_check(shares[0] == 0, "%s: nothing is shared while the plaque is held" % what)
	_check(word.position == rest + Vector2(0.0, sink) and word.modulate != Color.WHITE,
			"%s: the word sinks into the plaque while it is held" % what)
	_up(ANDROID, point)
	await process_frame
	_check(shares[0] == 1, "%s: a tap on the plaque shares exactly once" % what)
	_check(word.position == rest and word.modulate == Color.WHITE,
			"%s: the word rises back after the tap" % what)
	_check(String(screen.get("last_share_status")) == "saved" and bool(screen.call("is_status_visible")),
			"%s: the share sheet was saved and the screen says so" % what)
	_check(FileAccess.file_exists(String(screen.call("get_share_path"))),
			"%s: the share PNG exists in the sandbox" % what)
	await _audit("%s: with the status toast" % what, screen)


## Drags upward from `control` (brought into view from the top of its list),
## by the requested distance or as far as the content allows, and checks that
## the list followed the finger exactly. A screen whose content fits at this
## size has nothing to scroll and says so instead.
func _drag_within(what: String, scroll: TouchScroll, control: Control, distance: float) -> void:
	scroll.scroll_vertical = 0
	await _frames(2)
	await _reveal(control)
	var anchored: int = scroll.scroll_vertical
	var room: int = _limit(scroll) - anchored
	if room <= 40:
		print("ui_bounds_smoke: %s fits the screen (%d px of travel); nothing to scroll" % [what, room])
		return
	var travel: float = minf(distance, floorf(float(room + DEADZONE) / 10.0) * 10.0)
	await _drag(ANDROID, _center(control), Vector2(0, -travel))
	_check(scroll.scroll_vertical == anchored + int(travel) - DEADZONE,
		"%s: a drag from %s scrolls (%d of %d)" % [
			what, control.name, scroll.scroll_vertical - anchored, int(travel) - DEADZONE])


# ---------------------------------------------------------------------------------
# Visual proof


func _capture_proofs() -> void:
	if _capture_dir.is_empty():
		return
	if DisplayServer.get_name() == "headless":
		print("ui_bounds_smoke: capture skipped under headless")
		return
	for size: Vector2i in SIZES:
		get_root().size = size
		await process_frame
		for locale: String in LOCALES:
			_locale(locale)
			var states: Array[Array] = [
				["folded", _case_settings_folded, false],
				["language", _case_settings_language, false],
				["alarm", _case_settings_alarm, false],
				["mifit_form", _case_settings_mifit_form, true],
				["mifit_form_error", _case_settings_mifit_error, true],
				["mifit_email", _case_settings_mifit_email, true],
				["mifit_connected", _case_settings_mifit_connected, true],
				["eink", _case_settings_eink_linked, true],
				["reset_modal", _case_settings_modal, false],
			]
			for state: Array in states:
				var screen: Node = (state[1] as Callable).call()
				await _settle(0.1)
				if bool(state[2]):
					var scroll := _find(screen, "Scroll") as ScrollContainer
					var plank := _find(screen, "MiFitRow") as Control
					scroll.get_v_scroll_bar().value = plank.position.y - 40.0
					await _settle()
				await _capture("settings_%s_%s_%dx%d" % [
					state[0], locale.replace("-", "_"), size.x, size.y])
				await _despawn(screen)
			# The navigation planks (Heroes, Sleep journal, Guide) sit below
			# every drawer, at the depth of the list.
			var navigation := _case_settings_folded()
			await _settle(0.1)
			var heroes := _find(navigation, "HeroesRow") as Control
			if heroes != null:
				(_find(navigation, "Scroll") as ScrollContainer).get_v_scroll_bar().value = \
					heroes.position.y - 120.0
			await _settle()
			await _capture("settings_nav_rows_%s_%dx%d" % [
				locale.replace("-", "_"), size.x, size.y])
			await _despawn(navigation)
			_sync.call("set_alarm_enabled", false)
			get_root().get_node("MifitState").call("disconnect_meta")
			get_root().get_node("EinkService").call("clear_config")
		# The other screens whose layout this suite keeps inside the phone,
		# in the locale with the longest strings.
		_locale("ru")
		var proofs: Array[Array] = [
			["tutorial_ru", func() -> Node: return _case_tutorial(2), 0.6],
			["chest_reveal_ru", func() -> Node: return _case_chest("reveal"), 0.7],
			["death_fallback_ru", func() -> Node: return _case_death("fallback"), 0.0],
			["guide_ru", _case_guide, 0.0],
			["heroes_ru", _case_heroes, 0.0],
			["morning_perfect_ru", func() -> Node: return _case_morning("PERFECT"), 0.0],
		]
		for proof: Array in proofs:
			var screen: Node = await (proof[1] as Callable).call()
			await _settle(float(proof[2]))
			await _capture("%s_%dx%d" % [proof[0], size.x, size.y])
			await _despawn(screen)


func _capture(file_stem: String) -> void:
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	_check(image != null, "captured a frame for %s" % file_stem)
	if image == null:
		return
	_check(image.get_size() == get_root().size,
		"%s is %dx%d" % [file_stem, image.get_width(), image.get_height()])
	var path: String = _capture_dir.path_join(file_stem + ".png")
	_check(image.save_png(path) == OK, "saved %s.png" % file_stem)
	_check(_image_has_content(image), "%s.png is not blank" % file_stem)
	print("ui_bounds_smoke: %s %dx%d" % [path, image.get_width(), image.get_height()])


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


# ---------------------------------------------------------------------------------
# Teardown and assertions


func _cleanup() -> void:
	if _sync != null and is_instance_valid(_sync):
		get_root().remove_child(_sync)
		_sync.free()
	_sync = null
	await process_frame
	if DirAccess.dir_exists_absolute(_sandbox):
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
