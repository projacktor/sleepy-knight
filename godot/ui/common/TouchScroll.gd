class_name TouchScroll
extends ScrollContainer
## Phone-first scroll container: no scrollbars, and a finger drag scrolls the
## content wherever the drag starts — on a button, a plank, a text field or a
## bare panel — without firing the control under the finger.
##
## Why the engine default is not enough on a touchscreen: Godot's own drag
## scrolling is driven by mouse events and only reaches the ScrollContainer
## while the pointer is over something that lets pointer events through. A
## `BaseButton` or `LineEdit` stops them, so a list full of rows could only be
## moved through its scrollbar — which is exactly what must not be shown.
##
## `TouchScroll` watches pointer events before the GUI does (`_input`), leaves
## the press with the control under the finger (so taps, toggles and text
## fields keep working), and takes the gesture over once the finger has moved
## `scroll_deadzone` pixels vertically. From then on it scrolls 1:1 with the
## finger, swallows the motion so nothing below selects or drags, and announces
## `NOTIFICATION_SCROLL_BEGIN` — the same notification the engine sends — which
## makes a held button forget its press. The release is passed on, so the button
## still rises, but it never emits `pressed`.
##
## Both event families are understood, because a phone delivers a touch plus
## an emulated mouse event while a desktop mouse delivers a mouse event plus an
## emulated touch. The first press wins and the other family's copy of the same
## gesture is ignored, so nothing is ever scrolled twice.
##
## Children that own their vertical drag (the alarm `WheelPicker`) join
## `DRAG_OWNER_GROUP`; a gesture that starts on them is left alone.
##
## A short flick keeps scrolling for a moment (`scroll_started` /
## `scroll_ended` bracket both the drag and the flick) and stops as soon as the
## finger touches the screen again.

## Group for children that handle a vertical drag themselves.
const DRAG_OWNER_GROUP: StringName = &"touch_scroll_drag_owner"

## Pixels a finger must travel before the gesture stops being a tap.
const DRAG_DEADZONE: int = 12

## Flick settings: finger speed (px/s) below which a release is a plain stop,
## the fastest flick that is honoured, and how quickly a flick slows down.
const FLING_MIN_SPEED: float = 140.0
const FLING_MAX_SPEED: float = 2600.0
const FLING_DECELERATION: float = 2400.0
## The flick speed is the average over this many milliseconds before release,
## and a finger that rests longer than this before lifting produces no flick.
const FLING_WINDOW_MSEC: float = 100.0
const FLING_REST_MSEC: float = 80.0
## A gesture shorter than this cannot be timed, so it gets no flick. Human
## drags span tens of milliseconds; a scripted one puts every event in the
## same millisecond and must land exactly where it was put.
const FLING_MIN_SPAN_MSEC: float = 8.0

const _NO_POINTER: StringName = &""
const _TOUCH: StringName = &"touch"
const _MOUSE: StringName = &"mouse"

var _pointer: StringName = _NO_POINTER
var _touch_index: int = -1
var _anchor: Vector2 = Vector2.ZERO
var _start_scroll: float = 0.0
var _dragging: bool = false
## Recent finger positions: x = ticks (msec), y = local pointer position.
var _samples: Array[Vector2] = []
var _fling_speed: float = 0.0


func _init() -> void:
	# SHOW_NEVER keeps vertical scrolling (wheel, drag, code) and only hides the
	# bar; the content gets the whole width of the container.
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll_deadzone = DRAG_DEADZONE
	follow_focus = true


func _ready() -> void:
	set_process(false)
	# The soft keyboard shrinks the window while a field is being edited: keep
	# the focused field inside the visible area once the new size is laid out.
	resized.connect(_keep_focus_visible_deferred)


## True while a finger (or the mouse) is dragging the content.
func is_drag_scrolling() -> bool:
	return _dragging


## True while a released flick is still coasting.
func is_flinging() -> bool:
	return not is_zero_approx(_fling_speed)


## Registers a child that handles a vertical drag itself.
static func own_drag(control: Node) -> void:
	control.add_to_group(DRAG_OWNER_GROUP)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_VISIBILITY_CHANGED:
			if not is_visible_in_tree():
				_abandon()
		NOTIFICATION_EXIT_TREE:
			_abandon()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventScreenTouch:
		_touch(event)
	elif event is InputEventScreenDrag:
		if _tracks(_TOUCH, event.index):
			_follow(make_input_local(event).position)
		if _dragging:
			_consume()
	elif event is InputEventMouseButton:
		_button(event)
	elif event is InputEventMouseMotion:
		if _pointer == _MOUSE and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			# The release was lost (the button went up outside the window).
			_end()
		elif _tracks(_MOUSE, -1):
			_follow(make_input_local(event).position)
		if _dragging:
			_consume()


func _touch(event: InputEventScreenTouch) -> void:
	if event.pressed:
		_stop_fling()
		if _pointer == _NO_POINTER or _pointer == _TOUCH:
			_begin(_TOUCH, event.index, make_input_local(event).position)
	elif _tracks(_TOUCH, event.index):
		_end()


func _button(event: InputEventMouseButton) -> void:
	if event.button_index != MOUSE_BUTTON_LEFT:
		if event.pressed:
			_stop_fling()
		return
	if event.pressed:
		_stop_fling()
		if _pointer == _NO_POINTER or _pointer == _MOUSE:
			_begin(_MOUSE, -1, make_input_local(event).position)
	elif _tracks(_MOUSE, -1):
		_end()


## True when `family` — and, for a touch, the finger `index` — is the pointer
## this container is following.
func _tracks(family: StringName, index: int) -> bool:
	return _pointer == family and (family != _TOUCH or index == _touch_index)


func _begin(family: StringName, index: int, point: Vector2) -> void:
	# A press of the same family replaces a gesture whose release never came.
	if _pointer != _NO_POINTER:
		_abandon()
	if not Rect2(Vector2.ZERO, size).has_point(point):
		return
	if _has_drag_owner_at(point):
		return
	_pointer = family
	_touch_index = index
	_anchor = point
	_start_scroll = get_v_scroll_bar().value
	_samples.clear()
	_sample(point)


func _follow(point: Vector2) -> void:
	var shift: float = point.y - _anchor.y
	if not _dragging:
		if absf(shift) <= scroll_deadzone:
			return
		_dragging = true
		# Same contract as the engine's drag scrolling: a child button that is
		# being held forgets the press, so the release never clicks it.
		propagate_notification(Control.NOTIFICATION_SCROLL_BEGIN)
		scroll_started.emit()
	# The content follows the finger 1:1; the deadzone that decided the gesture
	# is not replayed, so the list does not jump when the drag begins.
	var deadzone: float = signf(shift) * scroll_deadzone
	get_v_scroll_bar().value = _start_scroll - (shift - deadzone)
	_sample(point)


func _end() -> void:
	var was_dragging: bool = _dragging
	_pointer = _NO_POINTER
	_touch_index = -1
	_dragging = false
	if was_dragging:
		propagate_notification(Control.NOTIFICATION_SCROLL_END)
		scroll_ended.emit()
		_fling()


## Ends the gesture without a flick (hidden, removed, or replaced mid-drag).
func _abandon() -> void:
	_stop_fling()
	if _pointer == _NO_POINTER:
		return
	var was_dragging: bool = _dragging
	_pointer = _NO_POINTER
	_touch_index = -1
	_dragging = false
	_samples.clear()
	if was_dragging:
		propagate_notification(Control.NOTIFICATION_SCROLL_END)
		scroll_ended.emit()


func _sample(point: Vector2) -> void:
	var now: float = float(Time.get_ticks_msec())
	_samples.append(Vector2(now, point.y))
	while _samples.size() > 2 and now - _samples[0].x > FLING_WINDOW_MSEC:
		_samples.remove_at(0)


func _fling() -> void:
	_stop_fling()
	if _samples.size() < 2:
		return
	var newest: Vector2 = _samples.back()
	var oldest: Vector2 = _samples[0]
	var span: float = newest.x - oldest.x
	# A finger that came to rest before lifting is a stop, not a flick. A span
	# too short to measure is no evidence either, which keeps scripted drags
	# (every event in the same millisecond) exact.
	if span < FLING_MIN_SPAN_MSEC or float(Time.get_ticks_msec()) - newest.x > FLING_REST_MSEC:
		return
	# The finger moved `oldest.y -> newest.y` in `span` msec; the content moves
	# the opposite way.
	var speed: float = -(newest.y - oldest.y) / (span / 1000.0)
	if absf(speed) < FLING_MIN_SPEED:
		return
	_fling_speed = clampf(speed, -FLING_MAX_SPEED, FLING_MAX_SPEED)
	set_process(true)


func _stop_fling() -> void:
	if is_zero_approx(_fling_speed):
		return
	_fling_speed = 0.0
	set_process(false)


func _process(delta: float) -> void:
	var bar: VScrollBar = get_v_scroll_bar()
	var limit: float = maxf(bar.max_value - bar.page, 0.0)
	var value: float = bar.value + _fling_speed * delta
	_fling_speed = move_toward(_fling_speed, 0.0, FLING_DECELERATION * delta)
	if value <= 0.0 or value >= limit or is_zero_approx(_fling_speed):
		bar.value = clampf(value, 0.0, limit)
		_stop_fling()
	else:
		bar.value = value


## Keeps the event from the GUI stage: no text selection, no drag and drop,
## and nothing left for the engine's own drag scrolling to move a second time.
func _consume() -> void:
	get_viewport().set_input_as_handled()


func _keep_focus_visible_deferred() -> void:
	if is_inside_tree():
		_keep_focus_visible.call_deferred()


func _keep_focus_visible() -> void:
	var focused: Control = get_viewport().gui_get_focus_owner()
	if focused != null and focused.is_visible_in_tree() and is_ancestor_of(focused):
		ensure_control_visible(focused)


## True when the control under `point` (local) is, or sits inside, a child
## that owns its vertical drag.
func _has_drag_owner_at(point: Vector2) -> bool:
	var owners: Array[Node] = get_tree().get_nodes_in_group(DRAG_OWNER_GROUP)
	var found: bool = false
	for node: Node in owners:
		var control := node as Control
		if control != null and control != self and is_ancestor_of(control):
			found = true
			break
	if not found:
		return false
	var hit: Control = _deepest_control(self, get_global_transform() * point)
	while hit != null and hit != self:
		if hit.is_in_group(DRAG_OWNER_GROUP):
			return true
		hit = hit.get_parent_control()
	return false


## The control the GUI would give a press at `point` (global): the last
## visible, non-ignoring control in tree order that contains the point, with
## clipped parents limiting the search to their own rect.
func _deepest_control(node: Control, point: Vector2) -> Control:
	if not node.is_visible_in_tree():
		return null
	var local: Vector2 = node.get_global_transform().affine_inverse() * point
	var inside: bool = Rect2(Vector2.ZERO, node.size).has_point(local)
	if inside or not node.clip_contents:
		for index: int in range(node.get_child_count() - 1, -1, -1):
			var child := node.get_child(index) as Control
			if child == null or child.is_set_as_top_level():
				continue
			var found: Control = _deepest_control(child, point)
			if found != null:
				return found
	if inside and node.mouse_filter != Control.MOUSE_FILTER_IGNORE:
		return node
	return null
