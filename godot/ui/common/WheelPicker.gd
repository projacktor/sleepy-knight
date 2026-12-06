class_name WheelPicker
extends Control
## Three-row snap wheel, ported from src/ui/WheelPicker.tsx. The centre row is
## the selected value; the neighbours peek in above and below. Mouse wheel and
## row clicks step one row, a drag moves the strip continuously and snaps on
## release. Values are night-line minutes (minutes from noon), so the default
## formatter prints a 24-hour clock through SleepTime.NOON_MIN.

signal value_changed(new_value: int)

const ITEM_HEIGHT: int = 40
const VISIBLE_COUNT: int = 3
const HEIGHT: int = ITEM_HEIGHT * VISIBLE_COUNT
const BORDER_COLOR: Color = Color("5c4328")
const BAND_FILL: Color = Color(1.0, 0.95, 0.85, 0.04)
const TEXT_SIZE: int = PixelTheme.BODY_FONT_SIZE

var _values: PackedInt32Array = PackedInt32Array()
var _position: float = 0.0
var _selected_index: int = 0
var _formatter: Callable = Callable()
var _drag_active: bool = false
var _drag_start_y: float = 0.0
var _drag_start_position: float = 0.0


func _ready() -> void:
	KitTheme.apply(self)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	custom_minimum_size = Vector2(
		maxf(custom_minimum_size.x, 160.0),
		float(HEIGHT)
	)
	resized.connect(queue_redraw)
	# A drag on the wheel turns the wheel; a TouchScroll around it must not
	# also scroll the list underneath.
	TouchScroll.own_drag(self)


## Fill the wheel. `p_selected_value` that is not in `p_values` selects row 0.
## An empty/invalid formatter falls back to `format_minutes`.
func setup(
	p_values: PackedInt32Array,
	p_selected_value: int,
	p_formatter: Callable = Callable()
) -> void:
	_values = p_values.duplicate()
	_formatter = p_formatter if p_formatter.is_valid() else Callable()
	var found: int = _values.find(p_selected_value)
	_selected_index = maxi(found, 0)
	_position = float(_selected_index)
	queue_redraw()


## Move the wheel to a value without emitting `value_changed`.
func set_value(new_value: int) -> void:
	var index: int = _values.find(new_value)
	if index < 0:
		return
	_selected_index = index
	_position = float(index)
	queue_redraw()


## Value currently snapped to the centre row (0 when the wheel is empty).
func get_value() -> int:
	if _values.is_empty():
		return 0
	return _values[_nearest_index()]


func get_values() -> PackedInt32Array:
	return _values.duplicate()


func get_selected_index() -> int:
	return _nearest_index()


## 12:00 = 0 min, 21:00 = 540, 00:00 = 720, 07:00 = 1140 -> "19:00" etc.
static func format_minutes(minutes: int) -> String:
	var clock_min: int = posmod(minutes + SleepTime.NOON_MIN, SleepTime.DAY_MIN)
	var hours: int = floori(float(clock_min) / 60.0)
	var mins: int = clock_min % 60
	return "%02d:%02d" % [hours, mins]


func _format(minutes: int) -> String:
	if _formatter.is_valid():
		return str(_formatter.call(minutes))
	return format_minutes(minutes)


func _nearest_index() -> int:
	if _values.is_empty():
		return 0
	return clampi(roundi(_position), 0, _values.size() - 1)


func _step(delta: int) -> void:
	if _values.is_empty():
		return
	var current: int = _nearest_index()
	var next: int = clampi(current + delta, 0, _values.size() - 1)
	_position = float(next)
	_commit(next)
	queue_redraw()


func _commit(index: int) -> void:
	if index == _selected_index:
		return
	_selected_index = index
	value_changed.emit(_values[index])


func _snap() -> void:
	var index: int = _nearest_index()
	_position = float(index)
	_commit(index)
	queue_redraw()


func _row_at(y: float) -> int:
	var row_height: float = maxf(size.y / float(VISIBLE_COUNT), 1.0)
	return clampi(floori(y / row_height), 0, VISIBLE_COUNT - 1)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_step(-1)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_step(1)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			_handle_press(mb.pressed, mb.position)
	elif event is InputEventMouseMotion and _drag_active:
		_drag_to((event as InputEventMouseMotion).position)
		accept_event()
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		_handle_press(touch.pressed, touch.position)
	elif event is InputEventScreenDrag and _drag_active:
		_drag_to((event as InputEventScreenDrag).position)
		accept_event()


func _handle_press(pressed: bool, position: Vector2) -> void:
	if pressed:
		if _drag_active:
			return
		_drag_active = true
		var row: int = _row_at(position.y)
		if row == 0:
			_step(-1)
		elif row == VISIBLE_COUNT - 1:
			_step(1)
		_drag_start_y = position.y
		_drag_start_position = _position
		accept_event()
		return
	if not _drag_active:
		return
	_drag_active = false
	_snap()
	accept_event()


func _drag_to(position: Vector2) -> void:
	if _values.is_empty():
		return
	var delta: float = (position.y - _drag_start_y) / float(ITEM_HEIGHT)
	_position = clampf(
		_drag_start_position - delta,
		0.0,
		float(_values.size() - 1)
	)
	queue_redraw()


func _draw() -> void:
	var width: float = roundf(size.x)
	var height: float = roundf(size.y)
	if width <= 0.0 or height <= 0.0:
		return
	draw_rect(Rect2(0.0, 0.0, width, height), BORDER_COLOR)
	draw_rect(Rect2(1.0, 1.0, width - 2.0, height - 2.0), Color("2b1e12"))

	var band_top: float = roundf((height - float(ITEM_HEIGHT)) * 0.5)
	draw_rect(
		Rect2(1.0, band_top + 1.0, width - 2.0, float(ITEM_HEIGHT) - 2.0),
		BAND_FILL
	)
	draw_rect(Rect2(1.0, band_top, width - 2.0, 1.0), BORDER_COLOR)
	draw_rect(
		Rect2(1.0, band_top + float(ITEM_HEIGHT) - 1.0, width - 2.0, 1.0),
		BORDER_COLOR
	)

	if _values.is_empty():
		return
	var font: Font = get_theme_font(&"font", &"Label")
	if font == null:
		font = ThemeDB.fallback_font
	var highlight: int = _nearest_index()
	for index: int in range(_values.size()):
		var top: float = roundf(
			band_top + (float(index) - _position) * float(ITEM_HEIGHT)
		)
		if top + float(ITEM_HEIGHT) <= 0.0 or top >= height:
			continue
		var color: Color = (
			PixelTheme.COLOR_GOLD if index == highlight else PixelTheme.COLOR_TEXT_DIM
		)
		var baseline: float = roundf(
			top + (float(ITEM_HEIGHT) + font.get_ascent(TEXT_SIZE)
				- font.get_descent(TEXT_SIZE)) * 0.5
		)
		draw_string(
			font,
			Vector2(0.0, baseline),
			_format(_values[index]),
			HORIZONTAL_ALIGNMENT_CENTER,
			width,
			TEXT_SIZE,
			color
		)
