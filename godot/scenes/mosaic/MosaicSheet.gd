class_name MosaicSheet
extends Control
## The 2160×3840 Year Mosaic sheet, ported from src/screens/MosaicParts.tsx.
##
## The exported `backgrounds/mosaic.png` bakes the frame, empty plaques, the
## 18×18 socket grid, the legend and the SHARE plate. This control stretches
## that one texture to its rect and overlays the live values in the same
## measured coordinates, so no per-language PNG is needed:
##
##   * title band (left/right diamond ornaments stay visible),
##   * three plaque values,
##   * one tile per recorded night,
##   * the three legend words,
##   * the SHARE plate word.
##
## Tiles are drawn in `_draw()`; the text covers are child nodes so they paint
## above the tiles.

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
## The baked English legend words occupy y 1445–1480 in the 1080×1920 PNG, so
## the covers must span logical y 2870–2990 (actual 1435–1495) to hide them.
const LEGEND_Y := 2870.0
const LEGEND_H := 120.0
const LEGENDS: Array[Dictionary] = [
	{"x": 420.0, "w": 370.0, "msgid": "PERFECT"},
	{"x": 1115.0, "w": 255.0, "msgid": "GOOD"},
	{"x": 1680.0, "w": 210.0, "msgid": "BAD"},
]
## The baked SHARE glyphs sit at actual x 357–727 / y 1663–1767 inside the
## inner wood (x 294–784, y 1617–1778). This rect covers them with padding
## without touching the gold bevel or the corner rivets.
const SHARE_RECT := {"x": 590.0, "y": 3306.0, "w": 980.0, "h": 240.0}

const TITLE_BG := Color("190f07")
const TITLE_INK := Color("e0a838")
const PLAQUE_INK := Color("e8c77f")
const LEGEND_BG := Color("161210")
const LEGEND_INK := Color("c89947")
const SHARE_BG := Color("38210f")
const SHARE_INK := Color("e8d5a0")

var level: int = 0
var streak: int = 0
var perfect_pct: int = 0
var pixel_colors: PackedStringArray = []

var _plaque_texts: PackedStringArray = []
var _title_label: Label = null
var _legend_labels: Array[Label] = []
var _share_label: Label = null
var _share_button: Button = null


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
	if size.x <= 0.0:
		return
	var k: float = size.x / SRC_W

	_title_label = _add_cover(
		TITLE_RECT, TITLE_BG,
		tr("Year mosaic").to_upper(), TITLE_INK,
		maxi(9, roundi(58.0 * k)), k
	)

	var values := PackedStringArray([
		"★ %s %d ★" % [tr("LV"), level],
		"%s\n%d" % [tr("Streak").to_upper(), streak],
		"%s\n%d%%" % [tr("Perfect").to_upper(), perfect_pct],
	])
	for index: int in range(PLAQUES.size()):
		_add_label_only(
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
		var label := _add_cover(
			rect, LEGEND_BG, tr(String(legend.msgid)).to_upper(), LEGEND_INK,
			maxi(9, roundi(52.0 * k)), k
		)
		_legend_labels.append(label)

	_share_label = _add_cover(
		SHARE_RECT, SHARE_BG, tr("Share").to_upper(), SHARE_INK,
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
	_set_scaled_rect(_share_button, SHARE_RECT, k)
	_share_button.pressed.connect(func() -> void: share_pressed.emit())
	add_child(_share_button)


func _add_cover(
	rect: Dictionary, background: Color, text: String, ink: Color,
	font_size: int, k: float
) -> Label:
	var cover := ColorRect.new()
	cover.name = "Cover"
	cover.color = background
	cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_set_scaled_rect(cover, rect, k)
	add_child(cover)
	return _add_label_only(rect, text, ink, font_size, k)


func _add_label_only(
	rect: Dictionary, text: String, ink: Color, font_size: int, k: float
) -> Label:
	var label := Label.new()
	label.text = text
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override(&"font_size", font_size)
	label.add_theme_color_override(&"font_color", ink)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_set_scaled_rect(label, rect, k)
	add_child(label)
	return label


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
