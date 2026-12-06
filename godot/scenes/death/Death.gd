class_name DeathScreen
extends Control
## Death sheet — port of src/screens/DeathScreen.tsx and DeathSheet.tsx.
##
## The RN sheet (assets/design/gen/death/sheet.png, byte-identical to
## res://assets/backgrounds/death.png, 1080x1920) bakes four English text
## zones into the art: the title, the "0 HP - THE WATCH ENDS" line, the gold
## plate face and the wood plate face. PLAN.md forbids shipping untranslated
## PNGs, so this port repaints ONLY those four inner rects — matching the
## surrounding pixels row by row, leaving the cross banners, the seven empty
## hearts, the gold bevel with its four rivets and the wood bevel with its two
## rivets untouched — and draws crisp localized labels on top.

const BG_COLOR: Color = Color("150d08")
const SHEET_TEXTURE: String = "res://assets/backgrounds/death.png"
const GLOW_TEXTURE: String = "res://assets/backgrounds/glow.png"
const SHEET_SIZE := Vector2(1080.0, 1920.0)

## Moon glow, from MorningGlow's MOON_GLOW spec (2160x3840 sheet coords in RN,
## halved here because the sheet itself is 1080x1920).
const GLOW_CENTER := Vector2(196.0, 486.0)
const GLOW_RADIUS: float = 240.0
const GLOW_TINT := Color("cdd8ec")
const GLOW_PEAK: float = 0.22
const GLOW_FLOOR: float = 0.04
const GLOW_PERIOD_SECONDS: float = 3.4

## Baked text rects and the text-free sample strips beside them (art pixels).
const TITLE_FILL := Rect2i(190, 165, 700, 253)
const TITLE_SAMPLES: Array[Rect2i] = [Rect2i(195, 165, 34, 253), Rect2i(858, 165, 29, 253)]
const STATUS_FILL := Rect2i(235, 1240, 615, 62)
const STATUS_SAMPLES: Array[Rect2i] = [Rect2i(240, 1240, 24, 62), Rect2i(832, 1240, 16, 62)]
const TETHER_FILL := Rect2i(160, 1512, 760, 152)
const TETHER_SAMPLES: Array[Rect2i] = [
	Rect2i(156, 1512, 40, 152), Rect2i(892, 1512, 38, 152),
]
const LET_GO_FILL := Rect2i(270, 1745, 530, 92)
const LET_GO_SAMPLES: Array[Rect2i] = [
	Rect2i(275, 1745, 110, 92), Rect2i(665, 1745, 140, 92),
]

## Sheet-space label geometry (art pixels).
const TITLE_RECT := Rect2(190, 165, 700, 253)
const STATUS_RECT := Rect2(235, 1240, 615, 62)
const TETHER_RECT := Rect2(95, 1495, 890, 180)
const LET_GO_RECT := Rect2(215, 1717, 650, 116)

const TITLE_COLOR := Color("a63725")
const STATUS_COLOR := Color("764e27")
const GOLD_PLATE_INK := Color("150d05")
const WOOD_PLATE_INK := Color("a5713e")

## Test seam: the last destination this screen asked SceneRouter for — "back",
## a scene path, or "" when it never navigated. START_HOME / HERO_CEREMONY may
## not be ported yet, in which case SceneRouter logs and stays put.
var last_navigation: String = ""

var _audio: Node = null
var _sheet: Control = null
var _sheet_texture: TextureRect = null
var _glow: TextureRect = null
var _title_label: Label = null
var _status_label: Label = null
var _tether_button: Button = null
var _let_go_button: Button = null
var _tether_msgid: String = ""
var _let_go_msgid: String = ""
var _fallback: PixelPanel = null
var _glow_time: float = 0.0
var _busy: bool = false
var _locale_node: Node = null


func _ready() -> void:
	KitTheme.apply(self)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var background := ColorRect.new()
	background.name = "Background"
	background.color = BG_COLOR
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	_audio = get_node_or_null("/root/AudioService")
	if _audio != null and _audio.has_method("play_sfx"):
		_audio.call("play_sfx", AudioService.SFX_DEATH)

	var state: Node = get_node_or_null("/root/GameState")
	var hero: Variant = state.get("hero") if state != null else null
	if hero == null:
		_build_fallback()
	else:
		_build_sheet(state)

	_locale_node = get_node_or_null("/root/Locale")
	if _locale_node != null and _locale_node.has_signal(&"locale_changed"):
		_locale_node.connect(&"locale_changed", _on_locale_changed)
	resized.connect(_layout)
	_layout()


func _exit_tree() -> void:
	if _locale_node != null and is_instance_valid(_locale_node):
		if _locale_node.is_connected(&"locale_changed", _on_locale_changed):
			_locale_node.disconnect(&"locale_changed", _on_locale_changed)


## Empty state: no hero to mourn, just a way back (NoHeroScreen in RN).
func _build_fallback() -> void:
	_fallback = (
		load("res://ui/common/PixelPanel.tscn") as PackedScene
	).instantiate() as PixelPanel
	_fallback.name = "Fallback"
	_fallback.variant = "wood"
	_fallback.show_rivets = true
	add_child(_fallback)
	var box: VBoxContainer = _fallback.get_content_box()
	var hint := Label.new()
	hint.name = "Hint"
	hint.theme_type_variation = PixelTheme.BODY_TEXT
	hint.add_theme_color_override(&"font_color", PixelTheme.COLOR_TEXT_DIM)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# Msgid: the Label auto-translates and refreshes with the locale.
	hint.text = "YOUR HERO HAS FALLEN"
	box.add_child(hint)
	var back := (
		load("res://ui/common/PixelButton.tscn") as PackedScene
	).instantiate() as PixelButton
	back.name = "BackButton"
	back.tone = "wood"
	back.translation_key = "Back"
	back.pressed.connect(_on_back_pressed)
	box.add_child(back)


func _build_sheet(state: Node) -> void:
	_sheet = Control.new()
	_sheet.name = "Sheet"
	_sheet.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_sheet)

	var image: Image = (load(SHEET_TEXTURE) as Texture2D).get_image()
	_paint_zones(image)
	_sheet_texture = TextureRect.new()
	_sheet_texture.name = "SheetTexture"
	_sheet_texture.texture = ImageTexture.create_from_image(image)
	_sheet_texture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_sheet_texture.stretch_mode = TextureRect.STRETCH_SCALE
	_sheet_texture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# The sheet children live in art pixels; Sheet.scale maps them to the screen.
	_sheet_texture.position = Vector2.ZERO
	_sheet_texture.size = SHEET_SIZE
	_sheet.add_child(_sheet_texture)

	_glow = TextureRect.new()
	_glow.name = "MoonGlow"
	_glow.texture = load(GLOW_TEXTURE) as Texture2D
	_glow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_glow.stretch_mode = TextureRect.STRETCH_SCALE
	_glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_glow.pivot_offset = Vector2(GLOW_RADIUS, GLOW_RADIUS)
	_sheet.add_child(_glow)

	_title_label = _sheet_label(TITLE_RECT, TITLE_COLOR, 72, "TitleText")
	_title_label.name = "SheetTitle"
	_title_label.text = tr("YOUR HERO HAS FALLEN")
	_title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	_status_label = _sheet_label(STATUS_RECT, STATUS_COLOR, 36, "StatusText")
	_status_label.name = "StatusLine"
	_status_label.text = _status_text()

	var has_feather: bool = _has_phoenix_feather(state)
	_tether_msgid = "USE PHOENIX FEATHER" if has_feather else "SOUL TETHER"
	_tether_button = _plate_button(TETHER_RECT, _tether_msgid, GOLD_PLATE_INK)
	_tether_button.name = "TetherButton"
	_tether_button.pressed.connect(_on_tether_pressed)

	_let_go_msgid = "LET GO"
	_let_go_button = _plate_button(LET_GO_RECT, _let_go_msgid, WOOD_PLATE_INK)
	_let_go_button.name = "LetGoButton"
	_let_go_button.pressed.connect(_on_let_go_pressed)


## Repaints the four baked English text zones with pixel-matched fills: each
## row takes the median colour of its own text-free sample strips, so the
## wood grain gradient survives and only the glyphs disappear.
func _paint_zones(image: Image) -> void:
	_paint_zone(image, TITLE_FILL, TITLE_SAMPLES)
	_paint_zone(image, STATUS_FILL, STATUS_SAMPLES)
	_paint_zone(image, TETHER_FILL, TETHER_SAMPLES)
	_paint_zone(image, LET_GO_FILL, LET_GO_SAMPLES)


func _paint_zone(image: Image, fill: Rect2i, samples: Array[Rect2i]) -> void:
	var width: int = image.get_width()
	var height: int = image.get_height()
	for y: int in range(fill.position.y, fill.end.y):
		if y < 0 or y >= height:
			continue
		var reds: Array[int] = []
		var greens: Array[int] = []
		var blues: Array[int] = []
		for sample: Rect2i in samples:
			if y < sample.position.y or y >= sample.end.y:
				continue
			for x: int in range(maxi(sample.position.x, 0), mini(sample.end.x, width)):
				var pixel: Color = image.get_pixel(x, y)
				reds.append(int(pixel.r * 255.0 + 0.5))
				greens.append(int(pixel.g * 255.0 + 0.5))
				blues.append(int(pixel.b * 255.0 + 0.5))
		if reds.is_empty():
			continue
		reds.sort()
		greens.sort()
		blues.sort()
		var middle: int = reds.size() / 2
		var color := Color8(reds[middle], greens[middle], blues[middle])
		var x0: int = clampi(fill.position.x, 0, width)
		var x1: int = clampi(fill.end.x, 0, width)
		if x1 > x0:
			image.fill_rect(Rect2i(x0, y, x1 - x0, 1), color)


func _sheet_label(rect: Rect2, color: Color, font_size: int, name_text: String) -> Label:
	var label := Label.new()
	label.name = name_text
	label.theme_type_variation = PixelTheme.TITLE_TEXT
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_color_override(&"font_color", color)
	label.add_theme_font_size_override(&"font_size", font_size)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.position = rect.position
	label.size = rect.size
	_sheet.add_child(label)
	return label


## A flat, invisible Button over a baked plate: the plate art stays the only
## chrome, the button only takes the press and carries the localized label.
func _plate_button(rect: Rect2, msgid: String, ink: Color) -> Button:
	var button := Button.new()
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	# tr() + AUTO_TRANSLATE_MODE_DISABLED: the fit loop below must measure the
	# text the player actually sees, not the English msgid.
	button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	button.text = tr(msgid)
	button.alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.add_theme_color_override(&"font_color", ink)
	button.add_theme_color_override(&"font_hover_color", ink)
	button.add_theme_color_override(&"font_pressed_color", ink)
	button.add_theme_color_override(&"font_focus_color", ink)
	button.position = rect.position
	button.size = rect.size
	_fit_button(button, rect.size.x, 64)
	_sheet.add_child(button)
	return button


func _refresh_plate_labels() -> void:
	if _tether_button != null and not _tether_msgid.is_empty():
		_tether_button.text = tr(_tether_msgid)
		_fit_button(_tether_button, TETHER_RECT.size.x, 64)
	if _let_go_button != null and not _let_go_msgid.is_empty():
		_let_go_button.text = tr(_let_go_msgid)
		_fit_button(_let_go_button, LET_GO_RECT.size.x, 64)


func _fit_button(button: Button, max_width: float, font_size: int) -> void:
	var font: Font = button.get_theme_font("font")
	while font_size > 16:
		var width: float = font.get_string_size(
			button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size
		).x
		if width <= max_width - 24.0:
			break
		font_size -= 2
	button.add_theme_font_size_override(&"font_size", font_size)


func _status_text() -> String:
	return "0 %s — %s" % [tr("HP"), tr("The watch ends").to_upper()]


func _on_locale_changed(_locale: String) -> void:
	if _title_label != null:
		_title_label.text = tr("YOUR HERO HAS FALLEN")
	if _status_label != null:
		_status_label.text = _status_text()
	_refresh_plate_labels()
	_layout()


func _has_phoenix_feather(state: Node) -> bool:
	if state == null:
		return false
	var inventory: Variant = state.get("inventory")
	return inventory is Array and (inventory as Array).has("phoenix_feather")


func _process(delta: float) -> void:
	if _glow == null:
		return
	_glow_time += delta
	var phase: float = sin(_glow_time * TAU / GLOW_PERIOD_SECONDS) * 0.5 + 0.5
	_glow.modulate = Color(
		GLOW_TINT.r, GLOW_TINT.g, GLOW_TINT.b, lerpf(GLOW_FLOOR, GLOW_PEAK, phase)
	)
	var scale_value: float = lerpf(1.0, 1.06, phase)
	_glow.scale = Vector2(scale_value, scale_value)


func _layout() -> void:
	if size.x <= 1.0 or size.y <= 1.0:
		return
	if _fallback != null:
		_layout_fallback()
	if _sheet != null:
		_layout_sheet()


func _layout_fallback() -> void:
	var panel_w: float = minf(size.x - 32.0, 300.0)
	_fallback.position = Vector2((size.x - panel_w) * 0.5, size.y * 0.34)
	# Sized one turn after the hint has wrapped at the panel width. A block
	# sized while its label is still unwrapped (one glyph per line at a zero
	# width) keeps that height for good and runs off the bottom of the screen.
	_fallback.set_deferred("size", Vector2(panel_w, 150.0))


func _layout_sheet() -> void:
	# Fit the whole 9:16 sheet on screen so LET GO is always visible.
	var sheet_w: float = minf(size.x, size.y * SHEET_SIZE.x / SHEET_SIZE.y)
	var scale_value: float = sheet_w / SHEET_SIZE.x
	var sheet_h: float = SHEET_SIZE.y * scale_value
	_sheet.position = Vector2((size.x - sheet_w) * 0.5, (size.y - sheet_h) * 0.5)
	_sheet.size = SHEET_SIZE
	_sheet.scale = Vector2(scale_value, scale_value)

	_glow.position = GLOW_CENTER - Vector2(GLOW_RADIUS, GLOW_RADIUS)
	_glow.size = Vector2(GLOW_RADIUS * 2.0, GLOW_RADIUS * 2.0)
	_glow.pivot_offset = _glow.size * 0.5

	_title_label.position = TITLE_RECT.position
	_title_label.size = TITLE_RECT.size
	_fit_label(_title_label, TITLE_RECT.size.x, 72, 44)
	_status_label.position = STATUS_RECT.position
	_status_label.size = STATUS_RECT.size
	_fit_label(_status_label, STATUS_RECT.size.x, 36, 20)


func _fit_label(label: Label, max_width: float, font_size: int, min_size: int) -> void:
	var font: Font = label.get_theme_font("font")
	while font_size > min_size:
		var widest: float = 0.0
		for line: String in label.text.split("\n"):
			widest = maxf(
				widest,
				font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
			)
		if widest <= max_width - 8.0:
			break
		font_size -= 2
	label.add_theme_font_size_override(&"font_size", font_size)


## Resolved at runtime (the Screen.gd / DemoPanel convention): a dev script
## that does not boot the full project must still be able to load this scene.
func _router() -> Node:
	return get_node_or_null("/root/SceneRouter")


## Gold plate: the feather when one is held (and it is consumed here), the
## Soul Tether mini-game otherwise.
func _on_tether_pressed() -> void:
	var router: Node = _router()
	if _busy or router == null:
		return
	_busy = true
	var state: Node = get_node_or_null("/root/GameState")
	if _has_phoenix_feather(state):
		state.call("use_phoenix_feather")
		last_navigation = Routes.scene_path(Routes.START_HOME)
		router.call("dismiss_to", last_navigation)
	else:
		last_navigation = Routes.scene_path(Routes.RESURRECTION)
		router.call("go_to", last_navigation)
	# A destination that is not ported yet (START_HOME before Batch A lands)
	# logs and stays put; do not keep the screen locked in that case.
	_busy = bool(router.call("is_transitioning"))


## Wood plate: a new hero with the death penalty, straight to the ceremony.
func _on_let_go_pressed() -> void:
	var router: Node = _router()
	if _busy or router == null:
		return
	_busy = true
	var state: Node = get_node_or_null("/root/GameState")
	if state != null:
		state.call("start_new_hero")
	var ceremony: String = Routes.scene_path(Routes.HERO_CEREMONY)
	if not ceremony.is_empty() and ResourceLoader.exists(ceremony):
		last_navigation = ceremony
	else:
		last_navigation = Routes.scene_path(Routes.START_HOME)
	router.call("dismiss_to", last_navigation)
	_busy = bool(router.call("is_transitioning"))


func _on_back_pressed() -> void:
	var router: Node = _router()
	if router == null:
		return
	last_navigation = Routes.scene_path(Routes.START_HOME)
	router.call("dismiss_to", last_navigation)
	_busy = bool(router.call("is_transitioning"))
