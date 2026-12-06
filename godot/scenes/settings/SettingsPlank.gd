class_name SettingsPlank
extends TextureButton
## One riveted plank of the settings screen, drawn from the text-free slice
## `res://assets/ui/settings/row_blank.png`.
##
## The React original (`src/ui/settingsSprite.tsx`) bakes the English word into
## every plank slice and overlays a dynamic value at sprite coordinates. Baking
## words into PNGs is forbidden here (AGENTS.md: no per-language art), so this row
## keeps the plank art and puts a real localized Label on top of it. The slice is
## 2026x440 sprite pixels; the 338x74 minimum maps it onto the 360x640 canvas the
## same way `useSettingsScale()` does.
##
## Children lay out as `caption … value / accessory`, so a row can carry a toggle,
## a badge, or a plain right-aligned value.
##
## The plank is exactly as wide as its column and never wider. The caption fills
## whatever the value and the accessory leave and, in a narrow column, steps its
## font down before it trims, so no translation can push the settings column past
## the edge of the screen.

const SPRITE_WIDTH: float = 2026.0
const SPRITE_HEIGHT: float = 440.0
const ROW_HEIGHT: float = 74.0
const LABEL_COLOR: Color = Color("f2e2ba")
const VALUE_COLOR: Color = Color("c9a877")
const GOLD_COLOR: Color = Color("efb33f")
const CRIMSON_COLOR: Color = Color("d6503c")
const SINK_PIXELS: float = 2.0

const FONT_SIZE: int = 16
const MIN_FONT_SIZE: int = 10
## The widest a value claims before its own font steps down, so a long value
## ("Как на устройстве") always leaves the caption a readable share of the row.
const VALUE_MAX_WIDTH: float = 170.0

var _caption: Label = null
var _value: Label = null
var _slot: Control = null
var _row: HBoxContainer = null
var _sunk: bool = false


func _init() -> void:
	# Width comes from the column (SIZE_EXPAND_FILL); only the height is fixed.
	custom_minimum_size = Vector2(0.0, ROW_HEIGHT)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ignore_texture_size = true
	stretch_mode = TextureButton.STRETCH_SCALE
	texture_normal = load("res://assets/ui/settings/row_blank.png")
	texture_pressed = texture_normal
	texture_hover = texture_normal
	texture_disabled = texture_normal
	focus_mode = Control.FOCUS_NONE
	_row = HBoxContainer.new()
	_row.name = "Row"
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.set_anchors_preset(Control.PRESET_FULL_RECT)
	_row.offset_left = 22.0
	_row.offset_right = -18.0
	_row.offset_top = 6.0
	_row.offset_bottom = -8.0
	_row.add_theme_constant_override(&"separation", 10)
	add_child(_row)
	_caption = _add_label("Caption", LABEL_COLOR, true)
	# The caption gives way first: it takes the room the value and the accessory
	# leave and never asks for the full width of its text.
	_caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_caption.clip_text = true
	_caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_caption.resized.connect(_fit_caption)
	_caption.minimum_size_changed.connect(_fit_caption_deferred)
	_value = _add_label("Value", VALUE_COLOR, false)
	_value.visible = false
	button_down.connect(_on_button_down)
	button_up.connect(_on_button_up)


func _notification(what: int) -> void:
	if what == Control.NOTIFICATION_SCROLL_BEGIN:
		# A TouchScroll took the gesture. The engine already dropped the press,
		# so rise now; the release that still arrives later is a no-op.
		_rise()


## Static row caption: the English msgid goes through Godot's auto translator, so
## the label follows a locale change with no manual refresh.
func set_label(key: String) -> SettingsPlank:
	_caption.text = key
	_fit_caption.call_deferred()
	return self


## Dynamic value (a clock, a badge, ON/OFF). The caller builds the string with
## `tr()`; the label itself never auto-translates.
func set_value(text: String, color: Color = VALUE_COLOR) -> SettingsPlank:
	_value.visible = true
	_value.text = text
	_value.add_theme_color_override(&"font_color", color)
	TextFit.fit_width(_value, VALUE_MAX_WIDTH, FONT_SIZE, MIN_FONT_SIZE)
	return self


func hide_value() -> SettingsPlank:
	_value.visible = false
	return self


func caption_label() -> Label:
	return _caption


func value_label() -> Label:
	return _value


## Right-hand control (a toggle). Replaces any previous accessory.
func set_accessory(control: Control) -> SettingsPlank:
	if _slot != null and is_instance_valid(_slot):
		_slot.queue_free()
		_slot = null
	if control == null:
		return self
	control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.add_child(control)
	_slot = control
	return self


func accessory() -> Control:
	return _slot


## `translatable` labels hold an English msgid and are re-translated by Godot on a
## locale change; the value label holds already-formatted text.
func _add_label(node_name: String, color: Color, translatable: bool) -> Label:
	var label := Label.new()
	label.name = node_name
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_ALWAYS if translatable \
		else Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_color_override(&"font_color", color)
	label.add_theme_font_size_override(&"font_size", FONT_SIZE)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_row.add_child(label)
	return label


## Steps the caption down to the width the row gave it. The text is read the
## way the Label shows it, so a longer Russian or Chinese caption is fitted too.
func _fit_caption() -> void:
	if _caption == null or _value == null:
		return
	var text: String = tr(_caption.text) if _caption.auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED \
		else _caption.text
	if text.is_empty():
		return
	TextFit.fit_width(_caption, _caption.size.x, FONT_SIZE, MIN_FONT_SIZE)


## A translation change alters the caption's own minimum size before the row
## has handed out new widths; fit once the layout has settled.
func _fit_caption_deferred() -> void:
	_fit_caption.call_deferred()


func _on_button_down() -> void:
	if _sunk:
		return
	_sunk = true
	_row.position.y += SINK_PIXELS


func _on_button_up() -> void:
	_rise()


func _rise() -> void:
	if not _sunk:
		return
	_sunk = false
	_row.position.y -= SINK_PIXELS
