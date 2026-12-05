class_name ResurrectionScreen
extends Control
## Soul Tether mini-game — port of src/screens/ResurrectionGameScreen.tsx,
## src/ui/SoulTether.tsx and SoulTetherSheet.tsx.
##
## The sheet (res://assets/backgrounds/tether.png, byte-identical to the RN
## assets/design/gen/tether/sheet.png) ships with every dynamic element wiped:
## only the baked frame, skull crest, wraith scene, bar bezel, parchment and
## gold plate are painted. The one baked English word left is the top
## "SOUL TETHER" sign, so this screen repaints only the sign's flat inner wood
## band (keeping the crest above and the bevels around it) and draws the
## localized title, round text, pips, golden zone, ticks, sparkle cursor,
## hint and plate label on top.

signal round_started(round_index: int)
signal phase_changed(phase: StringName)

const BG_COLOR: Color = Color("150d08")
const SHEET_TEXTURE: String = "res://assets/backgrounds/tether.png"
const STAR_TEXTURE: String = "res://assets/backgrounds/tether_star.png"
const SHEET_SIZE := Vector2(1125.0, 1999.0)

## Baked sign text zone: the flat inner wood band, repainted row by row from
## text-free sample strips so the wood gradient survives.
const SIGN_FILL := Rect2i(130, 116, 890, 184)
const SIGN_SAMPLES: Array[Rect2i] = [
	Rect2i(126, 116, 9, 184), Rect2i(1018, 116, 13, 184),
]
const SIGN_RECT := Rect2(130, 116, 890, 184)
const SIGN_COLOR := Color("e0a838")

## Geometry from SoulTetherSheet.tsx (1125x1999 mockup pixels).
const ROUND_TEXT := Rect2(300, 315, 525, 64)
const PIPS_XS: Array[int] = [427, 562, 694]
const PIPS_Y: float = 441.0
const PIPS_R: float = 36.0
const TRACK := Rect2(91, 1266, 943, 98)
const BASELINE_Y: float = 1360.0
const TICK_TOP: float = 1347.0
const TICK_H: float = 26.0
const TICK_FROM: float = 142.0
const TICK_TO: float = 982.0
const TICK_COUNT: int = 12
const STAR_PX: float = 96.0
const HINT_RECT := Rect2(215, 1503, 695, 100)
const PLATE_RECT := Rect2(330, 1697, 465, 175)

## Cursor speed per round (ms per half-sweep). Round 1 is forgiving so the
## player learns the timing; later rounds stay tense.
const ROUND_MS: Array[float] = [1400.0, 1200.0, 1000.0]
const ROUND_PAUSE_SECONDS: float = 0.4

const HINT_COLOR := Color("241a10")
const HINT_DANGER_COLOR := Color("8c2f1f")
const PLATE_INK := Color("2b1c0e")
const ROUND_TEXT_COLOR := Color("e9d7a8")

const PHASE_PLAYING: StringName = &"playing"
const PHASE_WON: StringName = &"won"
const PHASE_LOST: StringName = &"lost"

## Test seam: the last destination this screen asked SceneRouter for.
var last_navigation: String = ""

var round_index: int = 0
var results: Array[bool] = []
var phase: StringName = PHASE_PLAYING
var zone: Dictionary = {}
var cursor_pct: float = 0.0

var _audio: Node = null
var _sheet: Control = null
var _sign_label: Label = null
var _round_label: Label = null
var _pips: Pips = null
var _track: Track = null
var _star: TextureRect = null
var _hint: Label = null
var _plate: Label = null
var _direction: float = 1.0
var _armed: bool = false
var _frozen: bool = false
var _pause_left: float = 0.0
var _finishing: bool = false
var _locale_node: Node = null


func _ready() -> void:
	KitTheme.apply(self)
	var background := ColorRect.new()
	background.name = "Background"
	background.color = BG_COLOR
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	_audio = get_node_or_null("/root/AudioService")
	_build_sheet()
	_start_round(0, true)

	_locale_node = get_node_or_null("/root/Locale")
	if _locale_node != null and _locale_node.has_signal(&"locale_changed"):
		_locale_node.connect(&"locale_changed", _on_locale_changed)
	resized.connect(_layout)
	_layout()


func _exit_tree() -> void:
	if _locale_node != null and is_instance_valid(_locale_node):
		if _locale_node.is_connected(&"locale_changed", _on_locale_changed):
			_locale_node.disconnect(&"locale_changed", _on_locale_changed)


func _build_sheet() -> void:
	_sheet = Control.new()
	_sheet.name = "Sheet"
	_sheet.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_sheet)

	var image: Image = (load(SHEET_TEXTURE) as Texture2D).get_image()
	_paint_sign(image)
	var texture_rect := TextureRect.new()
	texture_rect.name = "SheetTexture"
	texture_rect.texture = ImageTexture.create_from_image(image)
	texture_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	texture_rect.stretch_mode = TextureRect.STRETCH_SCALE
	texture_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# The sheet children live in art pixels; Sheet.scale maps them to the screen.
	texture_rect.position = Vector2.ZERO
	texture_rect.size = SHEET_SIZE
	_sheet.add_child(texture_rect)

	_sign_label = _label(SIGN_RECT, SIGN_COLOR, 160, "SignLabel")
	_sign_label.text = tr("Soul Tether").to_upper()

	_round_label = _label(ROUND_TEXT, ROUND_TEXT_COLOR, 56, "RoundLabel")
	_round_label.text = _round_text()

	_pips = Pips.new()
	_pips.name = "Pips"
	_pips.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pips.position = Vector2.ZERO
	_pips.size = SHEET_SIZE
	_pips.results = results
	_sheet.add_child(_pips)

	_track = Track.new()
	_track.name = "Track"
	_track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_track.position = Vector2.ZERO
	_track.size = SHEET_SIZE
	_track.zone = zone
	_sheet.add_child(_track)
	_star = TextureRect.new()
	_star.name = "Star"
	_star.texture = load(STAR_TEXTURE) as Texture2D
	_star.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_star.stretch_mode = TextureRect.STRETCH_SCALE
	_star.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_track.add_child(_star)

	_hint = _label(HINT_RECT, HINT_COLOR, 70, "HintLabel")
	_hint.text = tr("TAP IN THE GOLD ZONE")

	_plate = _label(PLATE_RECT, PLATE_INK, 165, "PlateLabel")
	_plate.text = tr("Tap now!")


func _label(rect: Rect2, color: Color, font_size: int, node_name: String) -> Label:
	var label := Label.new()
	label.name = node_name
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


## Repaints only the sign's inner band; the skull crest and wood bevels stay.
func _paint_sign(image: Image) -> void:
	var width: int = image.get_width()
	var height: int = image.get_height()
	for y: int in range(SIGN_FILL.position.y, SIGN_FILL.end.y):
		if y < 0 or y >= height:
			continue
		var reds: Array[int] = []
		var greens: Array[int] = []
		var blues: Array[int] = []
		for sample: Rect2i in SIGN_SAMPLES:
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
		var x0: int = clampi(SIGN_FILL.position.x, 0, width)
		var x1: int = clampi(SIGN_FILL.end.x, 0, width)
		if x1 > x0:
			image.fill_rect(
				Rect2i(x0, y, x1 - x0, 1), Color8(reds[middle], greens[middle], blues[middle])
			)


func _round_text() -> String:
	return "%s %d / %d" % [tr("Round"), round_index + 1, SleepSoulTether.ROUND_COUNT]


func _on_locale_changed(_locale: String) -> void:
	_refresh_texts()
	_layout()


func _refresh_texts() -> void:
	if _sign_label != null:
		_sign_label.text = tr("Soul Tether").to_upper()
	if _round_label != null:
		_round_label.text = _round_text()
	if _hint != null and phase == PHASE_PLAYING:
		_hint.text = _default_hint()
	if _plate != null and phase == PHASE_PLAYING:
		_plate.text = tr("Tap now!")
	_fit_labels()


func _default_hint() -> String:
	return tr("TAP IN THE GOLD ZONE")


# --- game flow -----------------------------------------------------------

func _start_round(index: int, first: bool) -> void:
	round_index = index
	cursor_pct = 0.0
	_direction = 1.0
	_frozen = false
	_set_zone(_make_zone(index))
	_armed = true
	_pause_left = 0.0
	if not first:
		_round_label.text = _round_text()
		_pips.results = results
		_pips.queue_redraw()
	_track.zone = zone
	_track.queue_redraw()
	_track.cursor_pct = cursor_pct
	_update_star()
	round_started.emit(index)


func _make_zone(index: int) -> Dictionary:
	var width: int = int(SleepSoulTether.round_zone_width(index))
	return {"startPct": randf() * (100.0 - float(width)), "widthPct": float(width)}


func _set_zone(value: Dictionary) -> void:
	zone = value.duplicate(true)
	_track.zone = zone
	_track.queue_redraw()


func _process(delta: float) -> void:
	if phase != PHASE_PLAYING:
		return
	if _pause_left > 0.0:
		_pause_left -= delta
		if _pause_left <= 0.0:
			_start_round(round_index + 1, false)
		return
	if not _armed or _frozen:
		return
	var half_seconds: float = ROUND_MS[mini(round_index, ROUND_MS.size() - 1)] / 1000.0
	cursor_pct += _direction * delta / half_seconds
	if cursor_pct >= 1.0:
		cursor_pct = 1.0
		_direction = -1.0
	elif cursor_pct <= 0.0:
		cursor_pct = 0.0
		_direction = 1.0
	_track.cursor_pct = cursor_pct
	_update_star()


func _update_star() -> void:
	# The star rides the tick line; Track sits at the sheet origin, so sheet
	# coordinates and Track-local coordinates are the same space.
	var center_x: float = TRACK.position.x + cursor_pct * TRACK.size.x
	_star.position = Vector2(center_x - STAR_PX * 0.5, BASELINE_Y - STAR_PX * 0.5)
	_star.size = Vector2(STAR_PX, STAR_PX)


## Touch-down input: the hit must register on press, not on release, or the
## cursor visibly leaves the zone before the tap lands.
func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse_button := event as InputEventMouseButton
		if mouse_button.button_index == MOUSE_BUTTON_LEFT and mouse_button.pressed:
			_tap()
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			_tap()


func _tap() -> void:
	if phase != PHASE_PLAYING or not _armed:
		return
	_armed = false
	_frozen = true
	var hit: bool = SleepSoulTether.is_hit(cursor_pct * 100.0, zone)
	results.append(hit)
	_pips.results = results
	_pips.queue_redraw()
	_hint.text = tr("Hit!") if hit else tr("Miss...")
	_hint.add_theme_color_override(
		&"font_color", HINT_DANGER_COLOR if not hit else HINT_COLOR
	)
	if round_index >= SleepSoulTether.ROUND_COUNT - 1:
		_resolve()
		return
	# 0.4 s of feedback on the parchment before the next round starts.
	_pause_left = ROUND_PAUSE_SECONDS
	_round_label.text = _round_text()


func _resolve() -> void:
	var hits: int = 0
	for hit: bool in results:
		if hit:
			hits += 1
	if hits >= SleepSoulTether.ROUNDS_TO_WIN:
		phase = PHASE_WON
		var state: Node = get_node_or_null("/root/GameState")
		if state != null:
			state.call("try_resurrect", true)
		if _audio != null and _audio.has_method("play_sfx"):
			_audio.call("play_sfx", AudioService.SFX_VICTORY)
		_hint.text = tr("The tether holds. The hero returns.")
		_plate.text = tr("Continue")
	else:
		phase = PHASE_LOST
		_hint.text = tr("The tether breaks.")
		_plate.text = tr("Summon a new hero")
	_hint.add_theme_color_override(
		&"font_color", HINT_DANGER_COLOR if phase == PHASE_LOST else HINT_COLOR
	)
	_track.zone = {}
	_track.queue_redraw()
	_fit_labels()
	phase_changed.emit(phase)


## Resolved at runtime (the Screen.gd / DemoPanel convention): a dev script
## that does not boot the full project must still be able to load this scene.
func _router() -> Node:
	return get_node_or_null("/root/SceneRouter")


## Verdict: tapping anywhere proceeds (RN wraps the whole sheet in Pressable).
func finish_for_tap() -> void:
	var router: Node = _router()
	if phase == PHASE_PLAYING or _finishing or router == null:
		return
	_finishing = true
	var state: Node = get_node_or_null("/root/GameState")
	if phase == PHASE_WON:
		last_navigation = Routes.scene_path(Routes.START_HOME)
		router.call("dismiss_to", last_navigation)
		_finishing = bool(router.call("is_transitioning"))
		return
	if state != null:
		state.call("start_new_hero")
	var ceremony: String = Routes.scene_path(Routes.HERO_CEREMONY)
	if not ceremony.is_empty() and ResourceLoader.exists(ceremony):
		last_navigation = ceremony
	else:
		last_navigation = Routes.scene_path(Routes.START_HOME)
	router.call("dismiss_to", last_navigation)
	_finishing = bool(router.call("is_transitioning"))


func _input(event: InputEvent) -> void:
	if phase == PHASE_PLAYING:
		return
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		finish_for_tap()
	elif event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
		finish_for_tap()


# --- test helpers --------------------------------------------------------

## Pins the golden zone and the cursor so a headless test can prove both the
## hit and the miss path without racing the oscillation.
func force_zone_and_cursor_for_test(zone_dict: Dictionary, cursor_norm: float) -> void:
	_set_zone(zone_dict)
	cursor_pct = clampf(cursor_norm, 0.0, 1.0)
	_frozen = true
	_track.cursor_pct = cursor_pct
	_update_star()


## Registers one press-down exactly like a real tap.
func trigger_tap_for_test() -> void:
	_tap()


## True while the cursor is sweeping and a tap would count.
func is_ready_for_tap() -> bool:
	return phase == PHASE_PLAYING and _armed and _pause_left <= 0.0 and not _frozen


# --- layout --------------------------------------------------------------

func _layout() -> void:
	if size.x <= 1.0 or size.y <= 1.0 or _sheet == null:
		return
	# Fit the whole sheet on screen so the gold plate is always visible.
	var sheet_w: float = minf(size.x, size.y * SHEET_SIZE.x / SHEET_SIZE.y)
	var scale_value: float = sheet_w / SHEET_SIZE.x
	_sheet.position = Vector2((size.x - sheet_w) * 0.5, (size.y - SHEET_SIZE.y * scale_value) * 0.5)
	_sheet.size = SHEET_SIZE
	_sheet.scale = Vector2(scale_value, scale_value)
	_fit_labels()
	_update_star()


func _fit_labels() -> void:
	if _sign_label != null:
		_fit_label(_sign_label, SIGN_RECT.size.x, 160, 80, false)
	if _round_label != null:
		_fit_label(_round_label, ROUND_TEXT.size.x, 56, 32, false)
	if _hint != null:
		_fit_label(_hint, HINT_RECT.size.x, 70, 36, false)
	if _plate != null:
		_fit_label(_plate, PLATE_RECT.size.x, 165, 48, true)


func _fit_label(
	label: Label, max_width: float, font_size: int, min_size: int, wrap: bool
) -> void:
	var font: Font = label.get_theme_font("font")
	label.autowrap_mode = (
		TextServer.AUTOWRAP_WORD_SMART if wrap else TextServer.AUTOWRAP_OFF
	)
	while font_size > min_size:
		var widest: float = 0.0
		for line: String in label.text.split("\n"):
			widest = maxf(
				widest,
				font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
			)
		if widest <= max_width - 12.0:
			break
		font_size -= 4
	label.add_theme_font_size_override(&"font_size", font_size)


# --- inner drawing controls ----------------------------------------------

## The three round pips under the ROUND text.
class Pips extends Control:
	var results: Array[bool] = []

	func _draw() -> void:
		for index: int in ResurrectionScreen.PIPS_XS.size():
			var center := Vector2(float(ResurrectionScreen.PIPS_XS[index]), ResurrectionScreen.PIPS_Y)
			var fill: Color = Color("241812")
			var border: Color = Color("3a2a1c")
			if index < results.size():
				if results[index]:
					fill = Color("c98f2c")
					border = Color("f2c14e")
				else:
					fill = Color("8c3020")
					border = Color("c0503a")
			elif index == results.size():
				fill = Color("f2c14e")
				border = Color("ffe9ad")
			draw_circle(center, ResurrectionScreen.PIPS_R, fill)
			draw_arc(
				center, ResurrectionScreen.PIPS_R - 2.5, 0.0, TAU, 40, border, 5.0, true
			)


## Bar interior: golden zone, twelve tick marks and the sparkle cursor.
class Track extends Control:
	var zone: Dictionary = {}
	var cursor_pct: float = 0.0

	func _draw() -> void:
		var track: Rect2 = ResurrectionScreen.TRACK
		if not zone.is_empty():
			var start_pct: float = float(zone.get("startPct", 0.0))
			var width_pct: float = float(zone.get("widthPct", 0.0))
			var x: float = track.position.x + start_pct / 100.0 * track.size.x
			var zone_width: float = width_pct / 100.0 * track.size.x
			var rect := Rect2(x, track.position.y, zone_width, track.size.y)
			draw_rect(rect, Color("e0a838"))
			# Only the left/right edges are bevelled, like the RN style.
			draw_rect(Rect2(rect.position, Vector2(5.0, rect.size.y)), Color("ffefc2"))
			draw_rect(
				Rect2(Vector2(rect.end.x - 5.0, rect.position.y), Vector2(5.0, rect.size.y)),
				Color("ffefc2")
			)
		var step: float = (
			(ResurrectionScreen.TICK_TO - ResurrectionScreen.TICK_FROM)
			/ float(ResurrectionScreen.TICK_COUNT - 1)
		)
		for index: int in ResurrectionScreen.TICK_COUNT:
			var tick_x: float = (
				ResurrectionScreen.TICK_FROM + float(index) * step - 2.0
			)
			draw_rect(
				Rect2(tick_x, ResurrectionScreen.TICK_TOP, 4.0, ResurrectionScreen.TICK_H),
				Color(0.541, 0.416, 0.227, 0.75)
			)
