class_name MosaicSheet
extends Control
## The 2160×3840 Year Mosaic sheet, ported from src/screens/MosaicParts.tsx.
##
## The exported `backgrounds/mosaic.png` bakes the frame, empty plaques and
## the 18×18 socket grid. Every English word that used to be baked into the
## art (title, legend, SHARE) is inpainted away by
## tools/godot_export/export_backgrounds.py, so this control stretches the one
## texture to its rect and overlays the live, localized text in the same
## measured coordinates — no flat cover rectangles, no per-language PNGs:
##
##   * title band (left/right diamond ornaments stay visible),
##   * three plaque values,
##   * one tile per recorded night,
##   * the three legend words,
##   * the SHARE plate word.
##
## Tiles are drawn in `_draw()`; the text overlays are child nodes so they
## paint above the tiles. The SHARE word is typeset straight onto the wooden
## plaque with a pixel drop shadow (the engraved look the baked letters had),
## auto-fitted inside the plaque in every locale, and the whole plaque is the
## button — pressing it sinks the word like a real key.

signal share_pressed

const TEXTURE := preload("res://assets/backgrounds/mosaic.png")
const TILE_TEXTURES := {
	"GOLD": preload("res://assets/ui/mosaic/tile_perfect.png"),
	"GRAY": preload("res://assets/ui/mosaic/tile_good.png"),
	"BLACK": preload("res://assets/ui/mosaic/tile_bad.png"),
}

const SRC_W := 2160.0
const SRC_H := 3840.0
const CAPACITY := 18 * 18

const TITLE_RECT := {"x": 290.0, "y": 165.0, "w": 1580.0, "h": 265.0}
const PLAQUES: Array[Dictionary] = [
	{"x": 145.0, "y": 507.0, "w": 560.0, "h": 250.0},
	{"x": 784.0, "y": 507.0, "w": 574.0, "h": 250.0},
	{"x": 1437.0, "y": 507.0, "w": 580.0, "h": 250.0},
]
const GRID := {"x": 279.0, "y": 1024.0, "pitchX": 90.35, "pitchY": 98.88}
const GRID_COLS := 18
const TILE := {"w": 93.0, "h": 95.0}
## The baked English legend words are gone from the texture (inpainted in the
## exporter); the localized words sit in these measured slots next to their
## swatches.
const LEGEND_Y := 2870.0
const LEGEND_H := 120.0
const LEGENDS: Array[Dictionary] = [
	{"x": 420.0, "w": 370.0, "msgid": "PERFECT"},
	{"x": 1115.0, "w": 255.0, "msgid": "GOOD"},
	{"x": 1680.0, "w": 210.0, "msgid": "BAD"},
]
## The whole wooden SHARE plaque (gold bevel and corner rivets included) is
## the button hitbox, not just the word.
const SHARE_PLAQUE_RECT := {"x": 488.0, "y": 3208.0, "w": 1180.0, "h": 436.0}
## Safe type area inside the plaque's inner wood: clear of the gold border and
## the corner rivets with generous padding in every locale.
const SHARE_RECT := {"x": 620.0, "y": 3290.0, "w": 916.0, "h": 270.0}

const TITLE_INK := Color("e0a838")
const PLAQUE_INK := Color("e8c77f")
const LEGEND_INK := Color("c89947")
const SHARE_INK := Color("e8d5a0")
## Subtle pixel drop shadow, same family as the engraving the baked art had.
const DROP_SHADOW := Color("1a0e04")

var level: int = 0
var streak: int = 0
var perfect_pct: int = 0
var pixel_colors: PackedStringArray = []

var _plaque_texts: PackedStringArray = []
var _title_label: Label = null
var _legend_labels: Array[Label] = []
var _share_label: Label = null
var _share_button: Button = null
var _share_sunk: bool = false


func _ready() -> void:
	theme = KitTheme.get_shared()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(_sync_overlays)
	_sync_overlays()


## Feed the live values and repaint the overlays with the current locale.
func set_data(
	new_level: int, new_streak: int, new_percent: int, colors: PackedStringArray
) -> void:
	level = new_level
	streak = new_streak
	perfect_pct = new_percent
	pixel_colors = colors
	queue_redraw()
	_sync_overlays()


func get_tile_count() -> int:
	return mini(pixel_colors.size(), CAPACITY)


func get_title_text() -> String:
	return _title_label.text if _title_label != null else ""


func get_plaque_texts() -> PackedStringArray:
	return _plaque_texts.duplicate()


func get_legend_texts() -> PackedStringArray:
	var texts := PackedStringArray()
	for label: Label in _legend_labels:
		texts.append(label.text)
	return texts


func get_share_text() -> String:
	return _share_label.text if _share_label != null else ""


func _sync_overlays() -> void:
	if not is_node_ready():
		return
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	_legend_labels.clear()
	_plaque_texts = PackedStringArray()
	_share_sunk = false
	if size.x <= 0.0:
		return
	var k: float = size.x / SRC_W

	_title_label = _add_label(
		TITLE_RECT, tr("Year mosaic").to_upper(), TITLE_INK,
		maxi(9, roundi(58.0 * k)), k
	)

	var values := PackedStringArray([
		"★ %s %d ★" % [tr("LV"), level],
		"%s\n%d" % [tr("Streak").to_upper(), streak],
		"%s\n%d%%" % [tr("Perfect").to_upper(), perfect_pct],
	])
	for index: int in range(PLAQUES.size()):
		_add_label(
			PLAQUES[index], values[index], PLAQUE_INK,
			maxi(8, roundi(50.0 * k)), k
		)
		_plaque_texts.append(values[index])

	for legend: Dictionary in LEGENDS:
		var rect := {
			"x": float(legend.x),
			"y": LEGEND_Y,
			"w": float(legend.w),
			"h": LEGEND_H,
		}
		var label := _add_label(
			rect, tr(String(legend.msgid)).to_upper(), LEGEND_INK,
			maxi(9, roundi(52.0 * k)), k
		)
		_legend_labels.append(label)

	_share_label = _add_label(
		SHARE_RECT, tr("Share").to_upper(), SHARE_INK,
		maxi(10, roundi(86.0 * k)), k
	)
	_share_button = Button.new()
	_share_button.name = "ShareButton"
	_share_button.flat = true
	_share_button.focus_mode = Control.FOCUS_NONE
	_share_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_share_button.add_theme_stylebox_override(&"normal", StyleBoxEmpty.new())
	_share_button.add_theme_stylebox_override(&"hover", StyleBoxEmpty.new())
	_share_button.add_theme_stylebox_override(&"pressed", StyleBoxEmpty.new())
	_share_button.add_theme_stylebox_override(&"focus", StyleBoxEmpty.new())
	_set_scaled_rect(_share_button, SHARE_PLAQUE_RECT, k)
	var sink := maxi(1, roundi(3.0 * k))
	_share_button.button_down.connect(_set_share_pressed.bind(true, sink))
	_share_button.button_up.connect(_set_share_pressed.bind(false, sink))
	_share_button.pressed.connect(func() -> void:
		_set_share_pressed(false, sink)
		share_pressed.emit())
	add_child(_share_button)


## Press feedback: the word sinks into the plaque and dims until release.
func _set_share_pressed(pressed: bool, sink: int) -> void:
	if _share_label == null or _share_sunk == pressed:
		return
	_share_sunk = pressed
	_share_label.position.y += sink if pressed else -sink
	_share_label.modulate = Color(0.78, 0.74, 0.68) if pressed else Color.WHITE


func _add_label(
	rect: Dictionary, text: String, ink: Color, max_font_size: int, k: float
) -> Label:
	var label := Label.new()
	label.text = text
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_set_scaled_rect(label, rect, k)
	add_child(label)
	label.add_theme_font_size_override(
		&"font_size",
		_fit_font_size(label, text, max_font_size, label.size.x * 0.94, label.size.y * 0.92)
	)
	label.add_theme_color_override(&"font_color", ink)
	var shadow := maxi(1, roundi(2.0 * k))
	label.add_theme_color_override(&"font_shadow_color", DROP_SHADOW)
	label.add_theme_constant_override(&"shadow_offset_x", shadow)
	label.add_theme_constant_override(&"shadow_offset_y", shadow)
	return label


## Shrink from `max_font_size` until the text fits its slot, so the longer
## Russian words ("ПОДЕЛИТЬСЯ") stay centered and never reach the plaque's
## gold border, rivets or the neighboring legends.
func _fit_font_size(
	label: Label, text: String, max_font_size: int, max_width: float, max_height: float
) -> int:
	var font := label.get_theme_font(&"font")
	var lines := text.split("\n")
	var size := max_font_size
	while size > 8:
		var width := 0.0
		var height := 0.0
		for line: String in lines:
			var measured := font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, size)
			width = maxf(width, measured.x)
			height += measured.y
		if width <= max_width and height <= max_height:
			break
		size -= 1
	return size


func _set_scaled_rect(control: Control, rect: Dictionary, k: float) -> void:
	control.position = Vector2(roundf(float(rect.x) * k), roundf(float(rect.y) * k))
	control.size = Vector2(roundf(float(rect.w) * k), roundf(float(rect.h) * k))


func _draw() -> void:
	if size.x <= 0.0 or size.y <= 0.0:
		return
	draw_texture_rect(TEXTURE, Rect2(Vector2.ZERO, size), false)
	var k: float = size.x / SRC_W
	var count: int = mini(pixel_colors.size(), CAPACITY)
	for index: int in range(count):
		var color: String = String(pixel_colors[index])
		var texture: Texture2D = TILE_TEXTURES.get(color, TILE_TEXTURES["BLACK"]) as Texture2D
		var column: int = index % GRID_COLS
		var row: int = index / GRID_COLS
		var left: float = roundf((float(GRID.x) + float(column) * float(GRID.pitchX)) * k)
		var top: float = roundf((float(GRID.y) + float(row) * float(GRID.pitchY)) * k)
		var rect := Rect2(left, top, roundf(float(TILE.w) * k), roundf(float(TILE.h) * k))
		draw_texture_rect(texture, rect, false)
