class_name SettingsToggle
extends BaseButton
## The gold ON/OFF switch of the settings planks, assembled from the two text-free
## slices `toggle_track.png` and `toggle_knob_blank.png`.
##
## Port of `src/ui/SpriteToggle.tsx`. The React version bakes "ON"/"OFF" into the
## knob, which cannot work for three languages, so the caption is a real Label over
## a blank knob and the knob slides between the two sprite end positions with a
## short tween (the RN spring, flattened to whole pixels).

const TRACK_SIZE: Vector2 = Vector2(66.0, 30.0)
const KNOB_SIZE: Vector2 = Vector2(26.0, 26.0)
const KNOB_INSET: float = 2.0
const ANIM_SECONDS: float = 0.12
const CAPTION_INK_ON: Color = Color("3a2408")
const CAPTION_INK_OFF: Color = Color("c9a877")
const CAPTION_PADDING: float = 2.0
const CAPTION_SIZE_MAX: int = 10
const CAPTION_SIZE_MIN: int = 6

signal changed(on: bool)

var _knob: TextureRect = null
var _caption: Label = null
var _tween: Tween = null
var _on := true


func _init(start_on: bool = true) -> void:
	custom_minimum_size = TRACK_SIZE
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	focus_mode = Control.FOCUS_NONE
	var track := TextureRect.new()
	track.name = "Track"
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.texture = load("res://assets/ui/settings/toggle_track.png")
	track.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	track.stretch_mode = TextureRect.STRETCH_SCALE
	track.size = TRACK_SIZE
	add_child(track)
	_knob = TextureRect.new()
	_knob.name = "Knob"
	_knob.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_knob.texture = load("res://assets/ui/settings/toggle_knob_blank.png")
	_knob.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_knob.stretch_mode = TextureRect.STRETCH_SCALE
	_knob.size = KNOB_SIZE
	add_child(_knob)
	_caption = Label.new()
	_caption.name = "Caption"
	_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_caption.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_caption.set_anchors_preset(Control.PRESET_FULL_RECT)
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_caption.add_theme_font_size_override(&"font_size", CAPTION_SIZE_MAX)
	_knob.add_child(_caption)
	_on = start_on
	pressed.connect(_flip)
	# Paint before entering the tree: without this a toggle created with
	# `SettingsToggle.new(true)` kept the knob at the origin and read as OFF.
	_paint(false)


func _ready() -> void:
	KitTheme.apply(self)
	_paint(false)


## Current switch position.
func is_on() -> bool:
	return _on


## Apply a state without announcing it (screen start-up, restore from settings).
func set_on(value: bool) -> void:
	_on = value
	_paint(false)


## Toggle and emit `changed`, exactly as a tap does.
func flip() -> void:
	_flip()


func _flip() -> void:
	_on = not _on
	_paint(true)
	changed.emit(_on)


## Re-reads the localized ON/OFF caption after a language change. It repaints rather
## than only swapping the text, because a Russian "ВЫКЛ" needs a smaller glyph size
## than an English "OFF" and the knob must not move out from under it.
func refresh_text() -> void:
	_paint(false)


func _paint(animate: bool) -> void:
	_caption.text = tr("ON") if _on else tr("OFF")
	_caption.add_theme_color_override(&"font_color", CAPTION_INK_ON if _on else CAPTION_INK_OFF)
	_caption.add_theme_font_size_override(&"font_size", _caption_size(_caption.text))
	var target := Vector2(
		TRACK_SIZE.x - KNOB_SIZE.x - KNOB_INSET if _on else KNOB_INSET,
		(TRACK_SIZE.y - KNOB_SIZE.y) * 0.5
	)
	if not animate or not is_inside_tree():
		if _tween != null:
			_tween.kill()
			_tween = null
		_knob.position = target
		return
	_tween = create_tween()
	_tween.tween_property(_knob, "position", target, ANIM_SECONDS)


## The knob is a fixed 26 px circle, so the caption is measured and stepped down
## until it sits inside the gold edge with whole-pixel padding on both sides.
func _caption_size(text: String) -> int:
	var font := get_theme_default_font()
	var available: float = KNOB_SIZE.x - CAPTION_PADDING * 2.0
	var size: int = CAPTION_SIZE_MAX
	while font != null and size > CAPTION_SIZE_MIN:
		if font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= available:
			break
		size -= 1
	return size
