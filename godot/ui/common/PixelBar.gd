class_name PixelBar
extends Control
## Framed pixel progress bar, the Godot take on src/ui/PixelBar.tsx: a dark
## 2 px outline, an inset track, and a leaf-green fill with a 1 px highlight on
## top and a 1 px shade underneath. The fill is rounded to whole pixels so the
## bar never shows a half-lit column.

const EDGE_WIDTH: int = 2
const MIN_WIDTH: int = 96

@export var value: float = 0.0:
	set(new_value):
		value = new_value
		queue_redraw()

@export var max_value: float = 7.0:
	set(new_max):
		max_value = new_max
		queue_redraw()

@export var fill_color: Color = PixelTheme.COLOR_LEAF:
	set(new_color):
		fill_color = new_color
		queue_redraw()

@export var bar_height: int = 14:
	set(new_height):
		bar_height = maxi(new_height, 6)
		if is_node_ready():
			custom_minimum_size.y = float(bar_height)
		queue_redraw()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(
		maxf(custom_minimum_size.x, float(MIN_WIDTH)),
		float(bar_height)
	)


## Set both ends of the scale in one call.
func set_progress(new_value: float, new_max: float) -> void:
	value = new_value
	max_value = new_max


## Fraction filled, clamped to 0..1.
func get_ratio() -> float:
	if max_value <= 0.0:
		return 0.0
	return clampf(value / max_value, 0.0, 1.0)


func _draw() -> void:
	var width: float = roundf(size.x)
	var height: float = minf(roundf(size.y), float(bar_height))
	if width < float(EDGE_WIDTH * 2) or height < float(EDGE_WIDTH * 2):
		return
	var top: float = roundf((size.y - height) * 0.5)
	draw_rect(Rect2(0.0, top, width, height), PixelTheme.COLOR_OUTLINE)
	var track := Rect2(
		float(EDGE_WIDTH),
		top + float(EDGE_WIDTH),
		width - float(EDGE_WIDTH * 2),
		height - float(EDGE_WIDTH * 2)
	)
	draw_rect(track, PixelTheme.COLOR_INSET)
	var fill_width: float = roundf(track.size.x * get_ratio())
	if fill_width <= 0.0:
		return
	draw_rect(Rect2(track.position, Vector2(fill_width, track.size.y)), fill_color)
	draw_rect(Rect2(track.position, Vector2(fill_width, 1.0)), fill_color.lightened(0.3))
	draw_rect(
		Rect2(track.position.x, track.end.y - 1.0, fill_width, 1.0),
		fill_color.darkened(0.3)
	)
