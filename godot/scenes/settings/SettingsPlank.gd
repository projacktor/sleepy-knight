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

const SPRITE_WIDTH: float = 2026.0
const SPRITE_HEIGHT: float = 440.0
const LABEL_COLOR: Color = Color("f2e2ba")
const VALUE_COLOR: Color = Color("c9a877")
const GOLD_COLOR: Color = Color("efb33f")
const CRIMSON_COLOR: Color = Color("d6503c")
const SINK_PIXELS: float = 2.0

var _caption: Label = null
var _value: Label = null
var _slot: Control = null
var _row: HBoxContainer = null


func _init() -> void:
	custom_minimum_size = Vector2(338.0, 74.0)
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
	var spacer := Control.new()
	spacer.name = "Spacer"
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.add_child(spacer)
	_value = _add_label("Value", VALUE_COLOR, false)
	_value.visible = false
	button_down.connect(_on_button_down)
	button_up.connect(_on_button_up)


## Static row caption: the English msgid goes through Godot's auto translator, so
## the label follows a locale change with no manual refresh.
func set_label(key: String) -> SettingsPlank:
	_caption.text = key
	return self


## Dynamic value (a clock, a badge, ON/OFF). The caller builds the string with
## `tr()`; the label itself never auto-translates.
func set_value(text: String, color: Color = VALUE_COLOR) -> SettingsPlank:
	_value.visible = true
	_value.text = text
	_value.add_theme_color_override(&"font_color", color)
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
		_slot.free_child(_slot)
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
	label.add_theme_font_size_override(&"font_size", 16)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_row.add_child(label)
	return label


func _on_button_down() -> void:
	_row.position.y += SINK_PIXELS


func _on_button_up() -> void:
	_row.position.y -= SINK_PIXELS
