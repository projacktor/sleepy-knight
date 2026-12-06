class_name SettingsDrawer
extends PanelContainer
## Expandable wooden drawer under a settings plank, painted from the three text-free
## slices `dropdown_top.png`, `dropdown_mid.png` and `dropdown_bottom.png`.
##
## Port of `SettingsDropdownPanel` in `src/ui/settingsDropdown.tsx`, which stacks the
## same three slices and stretches the middle one. Here the slices are drawn in
## `_draw()` and the PanelContainer keeps its natural behaviour: the drawer grows to
## whatever the localized content needs, so no language can be clipped by a fixed
## sprite height.

const TOP_HEIGHT: float = 28.0
const BOTTOM_HEIGHT: float = 28.0
const MIN_MIDDLE_HEIGHT: float = 20.0
const CONTENT_MARGIN := {"margin_left": 22, "margin_top": 26, "margin_right": 22, "margin_bottom": 22}

var _top: Texture2D = null
var _mid: Texture2D = null
var _bottom: Texture2D = null
var _box: VBoxContainer = null


func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# The drawer is exactly as wide as the settings column; anything a child
	# paints beyond that edge is not meant to be seen and must not leak onto
	# the next plank or off the screen.
	clip_contents = true
	_top = load("res://assets/ui/settings/dropdown_top.png")
	_mid = load("res://assets/ui/settings/dropdown_mid.png")
	_bottom = load("res://assets/ui/settings/dropdown_bottom.png")
	add_theme_stylebox_override(&"panel", StyleBoxEmpty.new())
	var margin := MarginContainer.new()
	margin.name = "Content"
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for key: String in CONTENT_MARGIN:
		margin.add_theme_constant_override(StringName(key), int(CONTENT_MARGIN[key]))
	add_child(margin)
	_box = VBoxContainer.new()
	_box.name = "Rows"
	_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_box.add_theme_constant_override(&"separation", 8)
	margin.add_child(_box)


## The container drawer content is added to.
func get_content() -> VBoxContainer:
	return _box


func _draw() -> void:
	var width: float = size.x
	var middle: float = maxf(size.y - TOP_HEIGHT - BOTTOM_HEIGHT, MIN_MIDDLE_HEIGHT)
	if _mid != null:
		draw_texture_rect(_mid, Rect2(0.0, TOP_HEIGHT, width, middle), false)
	if _top != null:
		draw_texture_rect(_top, Rect2(0.0, 0.0, width, TOP_HEIGHT), false)
	if _bottom != null:
		draw_texture_rect(_bottom, Rect2(0.0, size.y - BOTTOM_HEIGHT, width, BOTTOM_HEIGHT), false)
