class_name PixelButton
extends Control
## The one unified tavern button, ported from TavernButton / GoldButton /
## WoodButton / PixelButton in src/ui/tavernControls.tsx.
##
## Every tone is the same riveted 2 px edge with a bevelled body and a
## pixel-bold centred label; only the palette changes. The control sinks 2 px
## while held (the frame is drawn offset instead of moving the node, so
## containers never relayout on a tap).
##
## Localization: set `translation_key` (an English msgid from godot/i18n/*.po)
## and the label follows Locale.locale_changed live. Otherwise assign
## `label_text` directly.
##
## Width: by default the button claims exactly the width of its label, so rows
## of buttons keep their natural size. A button flagged `SIZE_EXPAND` or
## `SIZE_EXPAND_FILL` in a container hands that decision to the container and
## adapts instead: the label steps down to `TextFit.MIN_FONT_SIZE` and is
## trimmed with an ellipsis only as a last resort, so a long translation can
## never push the container past the edge of the screen. With `wrap_label` the
## caption wraps onto another line rather than shrink.

signal pressed

const COLOR_EDGE: Color = Color("1c110a")
const COLOR_RIVET: Color = Color("d9a24a")

const TAVERN_TOP: Color = Color("6b4423")
const TAVERN_FILL: Color = Color("4d3018")
const TAVERN_BOTTOM: Color = Color("33200f")

const GOLD_TOP: Color = Color("ffd970")
const GOLD_FILL: Color = Color("efb33f")
const GOLD_BOTTOM: Color = Color("9c6a1c")
const GOLD_INK: Color = Color("2c1d0f")

const WOOD_TOP: Color = Color("6b4423")
const WOOD_FILL: Color = Color("4d3018")
const WOOD_BOTTOM: Color = Color("33200f")

const DANGER: Color = Color("d4483c")

const EDGE_WIDTH: int = 2
const BEVEL_HEIGHT: int = 3
const RIVET_SIZE: int = 4
const RIVET_INSET: int = 5
const PRESS_SINK: float = 2.0

@export var label_text: String = "":
	set(new_text):
		label_text = new_text
		if is_node_ready():
			_refresh_text()

@export var translation_key: String = "":
	set(new_key):
		translation_key = new_key
		if is_node_ready():
			_refresh_text()

@export_enum("tavern", "gold", "wood") var tone: String = "tavern":
	set(new_tone):
		tone = new_tone
		if is_node_ready():
			_refresh_style()

@export var danger: bool = false:
	set(new_value):
		danger = new_value
		if is_node_ready():
			_refresh_style()

@export var compact: bool = false:
	set(new_value):
		compact = new_value
		if is_node_ready():
			_refresh_style()
			_layout()

## Wrap the caption inside the width the container gives instead of asking for
## the whole line. The button grows in height to keep every line visible.
@export var wrap_label: bool = false:
	set(new_value):
		wrap_label = new_value
		if is_node_ready():
			_refresh_text()

## Caption lines the button always has room for. With `wrap_label` a row of
## buttons keeps one height whether or not every caption needs a second line.
@export var label_lines: int = 1:
	set(new_value):
		label_lines = maxi(new_value, 1)
		if is_node_ready():
			_refresh_minimum()
			_layout()

@export var disabled: bool = false:
	set(new_value):
		disabled = new_value
		if is_node_ready():
			_refresh_disabled()

@onready var _label: Label = $Label
@onready var _hit: Button = $HitArea

var _held: bool = false
var _locale_node: Node = null
## Whether the label was last measured as container-sized (see `_is_bounded`).
var _bounded: bool = false
## Guards the caption-height probe in `_lines_height`.
var _measuring: bool = false


func _ready() -> void:
	KitTheme.apply(self)
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	# The label is the text-safe area inside the padding: text that still does
	# not fit after the font was stepped down is trimmed here, never painted
	# over the riveted edge.
	_label.clip_text = true
	_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_label.minimum_size_changed.connect(_on_label_minimum_changed)
	_hit.focus_mode = Control.FOCUS_NONE
	_hit.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_hit.button_down.connect(_on_hit_button_down)
	_hit.button_up.connect(_on_hit_button_up)
	_hit.pressed.connect(_on_hit_pressed)
	_locale_node = get_node_or_null("/root/Locale")
	if _locale_node != null and _locale_node.has_signal(&"locale_changed"):
		_locale_node.connect(&"locale_changed", _on_locale_changed)
	_refresh_style()
	_refresh_text()
	_refresh_disabled()
	resized.connect(_layout)
	_layout()


func _exit_tree() -> void:
	if _locale_node != null and is_instance_valid(_locale_node):
		if _locale_node.is_connected(&"locale_changed", _on_locale_changed):
			_locale_node.disconnect(&"locale_changed", _on_locale_changed)


func _notification(what: int) -> void:
	if what == Control.NOTIFICATION_SCROLL_BEGIN and _held:
		# A TouchScroll took the gesture. The engine already dropped the press,
		# so the release that still arrives later must not click: rise now.
		_held = false
		_layout()
		queue_redraw()


## True while the button is held down (before the release emits `pressed`).
func is_pressed() -> bool:
	return _held


## Set the visible label without touching `translation_key`.
func set_label(text: String) -> void:
	translation_key = ""
	label_text = text


func _refresh_text() -> void:
	if _label == null:
		return
	if not translation_key.is_empty():
		_label.text = tr(translation_key)
	else:
		_label.text = label_text
	_apply_wrap()
	_refresh_minimum()
	_layout()


func _refresh_style() -> void:
	if _label == null:
		return
	_label.theme_type_variation = PixelTheme.LABEL_TEXT if compact else PixelTheme.BODY_TEXT
	_label.add_theme_color_override(&"font_color", _text_color())
	_refresh_minimum()
	_layout()
	queue_redraw()


## A button the container sizes: the horizontal expand flag means the width
## comes from the outside, so the label must not claim its full line.
func _is_bounded() -> bool:
	return (size_flags_horizontal & Control.SIZE_EXPAND) != 0


func _refresh_minimum() -> void:
	if _label == null:
		return
	var pad: Vector2 = _padding()
	# Measure at the type-scale size. A smaller fitted size says nothing about
	# the space the label wants when there is room for it. The width comes from
	# the font, not from the Label: a clipped label reports a 1 px minimum.
	_label.remove_theme_font_size_override(&"font_size")
	var base_size: int = get_theme_font_size(&"font_size", _label.theme_type_variation)
	var font: Font = _label.get_theme_font(&"font")
	var height: float = _label.get_combined_minimum_size().y
	if label_lines > 1:
		height = maxf(height, _lines_height())
	_bounded = _is_bounded()
	var width: float
	if _bounded:
		width = 0.0
	elif wrap_label:
		width = ceilf(TextFit.unwrapped_width(font, _label.text, base_size) + pad.x * 2.0)
	else:
		width = ceilf(TextFit.text_width(font, _label.text, base_size) + pad.x * 2.0)
	custom_minimum_size = Vector2(width, ceilf(height + pad.y * 2.0))
	var parent: Node = get_parent()
	if parent == null or not (parent is Container):
		size = Vector2(
			maxf(size.x, custom_minimum_size.x),
			maxf(size.y, custom_minimum_size.y)
		)


## Height of `label_lines` caption lines, measured by the label itself so the
## type scale, the CJK fallback metrics and the line spacing are all honoured.
func _lines_height() -> float:
	if _measuring or _label == null:
		return 0.0
	_measuring = true
	var text: String = _label.text
	_label.text = "Hg\n".repeat(label_lines - 1) + "Hg"
	var height: float = _label.get_combined_minimum_size().y
	_label.text = text
	_measuring = false
	return height


## A wrapped label is only as tall as its current width makes it, so a new
## width needs a new height.
func _on_label_minimum_changed() -> void:
	if wrap_label and is_node_ready():
		_refresh_minimum()
		_layout()


func _apply_wrap() -> void:
	if wrap_label:
		# A wrapping label reports its wrapped height, but only while it is not
		# trimming: the engine stops a clipping label from asking for more room.
		_label.autowrap_mode = TextFit.wrap_mode_for(_label.text)
		_label.clip_text = false
		_label.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	else:
		_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		_label.clip_text = true
		_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS


func _refresh_disabled() -> void:
	if _hit == null:
		return
	_hit.disabled = disabled
	if disabled:
		_held = false
		modulate = Color(1.0, 1.0, 1.0, 0.5)
	else:
		modulate = Color.WHITE
	_layout()
	queue_redraw()


func _padding() -> Vector2:
	if compact:
		# A wrapped caption keeps a slimmer side padding: the longest first line
		# the settings regions need ("cn — Материковый") only breaks after the
		# dash inside a 130 px cell.
		return Vector2(6.0, 6.0) if wrap_label else Vector2(10.0, 6.0)
	return Vector2(16.0, 12.0)


func _layout() -> void:
	if _label == null:
		return
	if _bounded != _is_bounded():
		# The expand flags changed after the last measure: ask for space again.
		_refresh_minimum()
	var pad: Vector2 = _padding()
	var sink: float = PRESS_SINK if _held else 0.0
	var inner := Vector2(
		maxf(size.x - pad.x * 2.0, 0.0),
		maxf(size.y - pad.y * 2.0, 0.0)
	)
	if not wrap_label:
		TextFit.fit_width(_label, inner.x,
			get_theme_font_size(&"font_size", _label.theme_type_variation))
	_label.position = Vector2(pad.x, pad.y + sink)
	_label.size = inner


func _text_color() -> Color:
	match tone:
		"gold":
			return GOLD_INK
		"wood":
			return DANGER if danger else PixelTheme.COLOR_TEXT_DIM
		_:
			return PixelTheme.COLOR_GOLD


func _fill_color() -> Color:
	match tone:
		"gold":
			return GOLD_FILL
		_:
			return TAVERN_FILL


func _top_color() -> Color:
	match tone:
		"gold":
			return GOLD_TOP
		"wood":
			return WOOD_TOP
		_:
			return TAVERN_TOP


func _bottom_color() -> Color:
	match tone:
		"gold":
			return GOLD_BOTTOM
		"wood":
			return WOOD_BOTTOM
		_:
			return TAVERN_BOTTOM


func _on_hit_button_down() -> void:
	if disabled:
		return
	_held = true
	_layout()
	queue_redraw()


func _on_hit_button_up() -> void:
	if not _held:
		return
	_held = false
	_layout()
	queue_redraw()


func _on_hit_pressed() -> void:
	if disabled:
		return
	pressed.emit()


func _on_locale_changed(_locale: String) -> void:
	_refresh_text()


func _draw() -> void:
	var width: float = roundf(size.x)
	var height: float = roundf(size.y)
	if width <= 0.0 or height <= 0.0:
		return
	var sink: float = PRESS_SINK if _held else 0.0
	var origin := Vector2(0.0, sink)
	var draw_height: float = height - PRESS_SINK
	draw_rect(Rect2(origin, Vector2(width, draw_height)), COLOR_EDGE)

	var body := Rect2(
		origin + Vector2(float(EDGE_WIDTH), float(EDGE_WIDTH)),
		Vector2(width - 2.0 * float(EDGE_WIDTH), draw_height - 2.0 * float(EDGE_WIDTH))
	)
	draw_rect(body, _fill_color())
	draw_rect(
		Rect2(body.position, Vector2(body.size.x, float(BEVEL_HEIGHT))),
		_top_color()
	)
	draw_rect(
		Rect2(
			body.position.x,
			body.end.y - float(BEVEL_HEIGHT),
			body.size.x,
			float(BEVEL_HEIGHT)
		),
		_bottom_color()
	)

	var rivet: float = float(RIVET_SIZE)
	var inset: float = float(RIVET_INSET)
	var left: float = origin.x + inset
	var right: float = origin.x + width - inset - rivet
	var top: float = origin.y + inset
	var bottom: float = origin.y + draw_height - inset - rivet
	draw_rect(Rect2(left, top, rivet, rivet), COLOR_RIVET)
	draw_rect(Rect2(right, top, rivet, rivet), COLOR_RIVET)
	draw_rect(Rect2(left, bottom, rivet, rivet), COLOR_RIVET)
	draw_rect(Rect2(right, bottom, rivet, rivet), COLOR_RIVET)
