class_name PixelPanel
extends PanelContainer
## Chunky pixel panel, ported from src/ui/PixelPanel.tsx and the WoodPanel /
## Parchment pair in src/ui/tavernBase.tsx.
##
## The frame is drawn in `_draw()` (the PanelContainer's own stylebox is
## replaced with StyleBoxEmpty) so every edge lands on a whole pixel. Put
## screen content into `get_content_box()`, a VBoxContainer already inset by
## the frame's border, bevel and padding.
##
## Variants:
##   default   -- 2px #2b1e12 edge, #5c4328 top bevel, #3a2a1c fill
##   wood      -- 2px #1c110a edge, #6b4423 top bevel, #33200f fill
##   parchment -- 2px #7a5a30 edge, #f4e8cc top bevel, #e9d6ac fill
##   inset     -- 2px #2b1e12 edge, sunken #2c2016 well
##
## `show_rivets` pins four 5x5 #d9a24a brass rivets 4 px from the corners,
## matching CornerRivets in tavernBase.tsx.

const COLOR_EDGE_DEFAULT: Color = Color("2b1e12")
const COLOR_BEVEL_DEFAULT: Color = Color("5c4328")
const COLOR_FILL_DEFAULT: Color = Color("3a2a1c")
const COLOR_EDGE_WOOD: Color = Color("1c110a")
const COLOR_BEVEL_WOOD: Color = Color("6b4423")
const COLOR_FILL_WOOD: Color = Color("33200f")
const COLOR_EDGE_PARCHMENT: Color = Color("7a5a30")
const COLOR_BEVEL_PARCHMENT: Color = Color("f4e8cc")
const COLOR_FILL_PARCHMENT: Color = Color("e9d6ac")
const COLOR_EDGE_INSET: Color = Color("2b1e12")
const COLOR_FILL_INSET: Color = Color("2c2016")
const COLOR_RIVET: Color = Color("d9a24a")

const BORDER: int = 2
const BEVEL: int = 2
const CONTENT_PAD: int = 12
const RIVET_SIZE: int = 5
const RIVET_INSET: int = 4

@export_enum("default", "wood", "parchment", "inset") var variant: String = "default":
	set(new_variant):
		variant = new_variant
		if is_node_ready():
			_update_layout()
			queue_redraw()

@export var show_rivets: bool = false:
	set(new_value):
		show_rivets = new_value
		if is_node_ready():
			queue_redraw()

@onready var _content: MarginContainer = $Content
@onready var _box: VBoxContainer = $Content/Box


func _ready() -> void:
	KitTheme.apply(self)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# The kit draws the frame itself; PanelContainer's stylebox would paint an
	# anti-aliased rounded rectangle underneath it.
	add_theme_stylebox_override(&"panel", StyleBoxEmpty.new())
	_update_layout()


## Vertical container screen authors fill with their content.
func get_content_box() -> VBoxContainer:
	return _box


func _update_layout() -> void:
	if _content == null:
		return
	var inset: int = BORDER + BEVEL + CONTENT_PAD
	if variant == "inset":
		inset = BORDER + BEVEL + CONTENT_PAD - 4
	_content.add_theme_constant_override(&"margin_left", inset)
	_content.add_theme_constant_override(&"margin_top", inset)
	_content.add_theme_constant_override(&"margin_right", inset)
	_content.add_theme_constant_override(&"margin_bottom", inset)
	queue_redraw()


func _draw() -> void:
	var width: float = roundf(size.x)
	var height: float = roundf(size.y)
	if width <= 0.0 or height <= 0.0:
		return
	match variant:
		"wood":
			_draw_layered_frame(COLOR_EDGE_WOOD, COLOR_BEVEL_WOOD, COLOR_FILL_WOOD)
		"parchment":
			_draw_layered_frame(COLOR_EDGE_PARCHMENT, COLOR_BEVEL_PARCHMENT, COLOR_FILL_PARCHMENT)
		"inset":
			_draw_inset_frame()
		_:
			_draw_layered_frame(COLOR_EDGE_DEFAULT, COLOR_BEVEL_DEFAULT, COLOR_FILL_DEFAULT)
	if show_rivets:
		_draw_rivets(width, height)


func _draw_layered_frame(edge: Color, bevel: Color, fill: Color) -> void:
	var width: float = roundf(size.x)
	var height: float = roundf(size.y)
	draw_rect(Rect2(0.0, 0.0, width, height), edge)
	draw_rect(
		Rect2(float(BORDER), float(BORDER), width - 2.0 * float(BORDER), height - 2.0 * float(BORDER)),
		fill
	)
	var body_width: float = width - 2.0 * float(BORDER)
	draw_rect(Rect2(float(BORDER), float(BORDER), body_width, float(BEVEL)), bevel)
	var bottom: Color = fill.darkened(0.18)
	draw_rect(
		Rect2(
			float(BORDER),
			height - float(BORDER) - float(BEVEL),
			body_width,
			float(BEVEL)
		),
		bottom
	)


func _draw_inset_frame() -> void:
	var width: float = roundf(size.x)
	var height: float = roundf(size.y)
	draw_rect(Rect2(0.0, 0.0, width, height), COLOR_EDGE_INSET)
	draw_rect(
		Rect2(
			float(BORDER),
			float(BORDER),
			width - 2.0 * float(BORDER),
			height - 2.0 * float(BORDER)
		),
		COLOR_FILL_INSET
	)
	# Sunken: the top edge is a dark shadow, the bottom edge catches the light.
	var body_width: float = width - 2.0 * float(BORDER)
	draw_rect(Rect2(float(BORDER), float(BORDER), body_width, float(BEVEL)), COLOR_EDGE_WOOD)
	draw_rect(
		Rect2(
			float(BORDER),
			height - float(BORDER) - float(BEVEL),
			body_width,
			float(BEVEL)
		),
		COLOR_BEVEL_DEFAULT
	)


func _draw_rivets(width: float, height: float) -> void:
	var size_px: float = float(RIVET_SIZE)
	var inset: float = float(RIVET_INSET)
	var left: float = inset
	var right: float = width - inset - size_px
	var top: float = inset
	var bottom: float = height - inset - size_px
	draw_rect(Rect2(left, top, size_px, size_px), COLOR_RIVET)
	draw_rect(Rect2(right, top, size_px, size_px), COLOR_RIVET)
	draw_rect(Rect2(left, bottom, size_px, size_px), COLOR_RIVET)
	draw_rect(Rect2(right, bottom, size_px, size_px), COLOR_RIVET)
