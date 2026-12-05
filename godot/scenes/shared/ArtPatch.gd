extends Control
## Repeat a clean neighbouring swatch over baked lettering, preserving the
## texture's row colours and grain on both resting and depressed faces.

var _texture: Texture2D
var _swatch: Rect2
var _tile_width: float

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func paint(image: Texture2D, swatch: Rect2, tile_width: float) -> void:
	_texture = image
	_swatch = swatch
	_tile_width = maxf(tile_width, 1.0)
	queue_redraw()

func _draw() -> void:
	if _texture == null: return
	var left := 0.0
	while left < size.x:
		var width := minf(_tile_width, size.x - left)
		var crop := Rect2(_swatch.position, Vector2(_swatch.size.x * width / _tile_width, _swatch.size.y))
		draw_texture_rect_region(_texture, Rect2(left, 0, width, size.y), crop)
		left += width
