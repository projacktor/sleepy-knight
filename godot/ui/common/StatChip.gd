class_name StatChip
extends PanelContainer
## Rounded stat pill, ported from src/ui/StatChip.tsx: a dim 12 px label and a
## bright coloured value (LV 2, STREAK 3, PERFECT 68%). Unlike the wood kit
## controls this chip keeps the RN's soft pill radius.

const PILL_RADIUS: int = 8
const PAD_H: int = 12
const PAD_V: int = 8
const GAP: int = 8

@export var label_text: String = "LV":
	set(new_text):
		label_text = new_text
		if is_node_ready():
			_refresh()

@export var value_text: String = "1":
	set(new_text):
		value_text = new_text
		if is_node_ready():
			_refresh()

@export_enum("gold", "leaf", "text") var tone: String = "gold":
	set(new_tone):
		tone = new_tone
		if is_node_ready():
			_refresh()

var _label: Label = null
var _value: Label = null


func _ready() -> void:
	KitTheme.apply(self)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = PixelTheme.COLOR_INSET
	style.border_color = PixelTheme.COLOR_OUTLINE
	style.set_border_width_all(1)
	style.set_corner_radius_all(PILL_RADIUS)
	style.content_margin_left = float(PAD_H)
	style.content_margin_right = float(PAD_H)
	style.content_margin_top = float(PAD_V)
	style.content_margin_bottom = float(PAD_V)
	add_theme_stylebox_override(&"panel", style)

	var row := HBoxContainer.new()
	row.name = "Row"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override(&"separation", GAP)
	add_child(row)

	_label = Label.new()
	_label.name = "Label"
	_label.theme_type_variation = PixelTheme.LABEL_TEXT
	_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_label.add_theme_color_override(&"font_color", PixelTheme.COLOR_TEXT_DIM)
	row.add_child(_label)

	_value = Label.new()
	_value.name = "ValueLabel"
	_value.theme_type_variation = PixelTheme.LABEL_TEXT
	_value.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	row.add_child(_value)

	_refresh()


## Convenience setter for numeric values.
func set_value(value: Variant) -> void:
	value_text = str(value)


## Current value colour, exposed for tests and screen authors.
func get_tone_color() -> Color:
	match tone:
		"leaf":
			return PixelTheme.COLOR_LEAF
		"text":
			return PixelTheme.COLOR_TEXT
		_:
			return PixelTheme.COLOR_GOLD


func _refresh() -> void:
	if _label == null:
		return
	_label.text = label_text
	_value.text = value_text
	_value.add_theme_color_override(&"font_color", get_tone_color())
	queue_redraw()


func _draw() -> void:
	var width: float = roundf(size.x)
	if width <= 2.0:
		return
	draw_rect(Rect2(1.0, 0.0, width - 2.0, 1.0), PixelTheme.COLOR_BEVEL_LIGHT)
