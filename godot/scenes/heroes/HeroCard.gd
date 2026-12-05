class_name HeroCard
extends Control
## One wood-framed summoning-grid card from src/screens/HeroesParts.tsx.
## The active class gets a gold border and the localized YOURS tag.

const EDGE := Color("1c110a")
const GOLD := Color("eab54d")
const GOLD_LIGHT := Color("ffd970")
const GOLD_EDGE := Color("9c6a1c")
const BEVEL := Color("6b4423")
const MID := Color("4d3018")
const WELL := Color("20130b")

var hero_type: String = "knight":
	set(value):
		hero_type = value
		if is_node_ready():
			_refresh()
var display_name: String = "":
	set(value):
		display_name = value
		if is_node_ready():
			_refresh()
var condition: String = "":
	set(value):
		condition = value
		if is_node_ready():
			_refresh()
var is_current: bool = false:
	set(value):
		is_current = value
		if is_node_ready():
			_refresh()
var bust: Texture2D = null:
	set(value):
		bust = value
		if is_node_ready():
			_refresh()

var _portrait: TextureRect = null
var _name_label: Label = null
var _condition_label: Label = null
var _tag: PanelContainer = null
var _tag_label: Label = null


func _ready() -> void:
	theme = KitTheme.get_shared()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = false
	_build()
	resized.connect(_layout)
	_refresh()


func get_bust_texture() -> Texture2D:
	return _portrait.texture if _portrait != null else null


func get_tag_text() -> String:
	return _tag_label.text if _tag_label != null else ""


func is_tag_visible() -> bool:
	return _tag != null and _tag.visible


func _build() -> void:
	var margin := MarginContainer.new()
	margin.name = "Content"
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override(&"margin_left", 6)
	margin.add_theme_constant_override(&"margin_right", 6)
	margin.add_theme_constant_override(&"margin_top", 6)
	margin.add_theme_constant_override(&"margin_bottom", 12)
	add_child(margin)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override(&"separation", 2)
	margin.add_child(column)

	_portrait = TextureRect.new()
	_portrait.name = "Bust"
	_portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_portrait.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(_portrait)

	_name_label = _make_label("", GOLD, PixelTheme.LABEL_TEXT)
	_name_label.name = "NameLabel"
	_name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# Cards must fit three per row: never let a long class name widen the grid.
	_name_label.clip_text = true
	_name_label.add_theme_font_size_override(&"font_size", 10)
	column.add_child(_name_label)

	_condition_label = _make_label("", PixelTheme.COLOR_TEXT_DIM, PixelTheme.LABEL_TEXT)
	_condition_label.name = "ConditionLabel"
	_condition_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_condition_label.clip_text = true
	_condition_label.add_theme_font_size_override(&"font_size", 10)
	column.add_child(_condition_label)

	_tag = PanelContainer.new()
	_tag.name = "YoursTag"
	_tag.visible = false
	_tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = GOLD
	style.border_color = EDGE
	style.set_border_width_all(2)
	style.content_margin_left = 5
	style.content_margin_right = 5
	style.content_margin_top = 1
	style.content_margin_bottom = 1
	_tag.add_theme_stylebox_override(&"panel", style)
	add_child(_tag)
	_tag_label = _make_label("", Color("2c1d0f"), PixelTheme.LABEL_TEXT)
	_tag_label.name = "YoursLabel"
	_tag_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_tag.add_child(_tag_label)


func _refresh() -> void:
	if _name_label == null:
		return
	_portrait.texture = bust
	_name_label.text = display_name.to_upper()
	_condition_label.text = condition
	_tag_label.text = tr("Yours").to_upper()
	_tag.visible = is_current
	_layout()
	queue_redraw()


func _layout() -> void:
	if _tag == null:
		return
	_tag.reset_size()
	_tag.position = Vector2(
		roundf((size.x - _tag.size.x) * 0.5), roundf(size.y - _tag.size.y + 6.0)
	)


func _draw() -> void:
	var width: float = roundf(size.x)
	var height: float = roundf(size.y)
	if width <= 0.0 or height <= 0.0:
		return
	var edge: Color = GOLD if is_current else EDGE
	draw_rect(Rect2(0.0, 0.0, width, height), edge)
	draw_rect(Rect2(2.0, 2.0, width - 4.0, height - 4.0), MID)
	draw_rect(Rect2(2.0, 2.0, width - 4.0, 2.0), GOLD_LIGHT if is_current else BEVEL)
	draw_rect(Rect2(2.0, height - 4.0, width - 4.0, 2.0), GOLD_EDGE if is_current else EDGE)
	draw_rect(Rect2(4.0, 4.0, width - 8.0, height - 8.0), WELL)


func _make_label(text: String, color: Color, variation: StringName) -> Label:
	var label := Label.new()
	label.text = text
	label.theme_type_variation = variation
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_color_override(&"font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label
