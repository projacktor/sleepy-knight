class_name HeartRow
extends HBoxContainer
## HP pips from the real pixel heart icons, ported from src/ui/HeartRow.tsx.
## Renders `max_hp` nearest-neighbour icons centred with an 8 px gap: full
## hearts for `i < hp`, empty hearts for the rest.

const HEART_FULL_PATH: String = "res://assets/icons/heart_full.png"
const HEART_EMPTY_PATH: String = "res://assets/icons/heart_empty.png"
const GAP: int = 8

@export var hp: int = 7:
	set(new_hp):
		hp = clampi(new_hp, 0, maxi(max_hp, 0))
		if is_node_ready():
			_update_icons()

@export var max_hp: int = 7:
	set(new_max):
		max_hp = maxi(new_max, 0)
		hp = clampi(hp, 0, max_hp)
		if is_node_ready():
			_rebuild()

@export var icon_size: int = 22:
	set(new_size):
		icon_size = maxi(new_size, 1)
		if is_node_ready():
			_rebuild()

var _full: Texture2D = null
var _empty: Texture2D = null
var _icons: Array[TextureRect] = []


func _ready() -> void:
	alignment = BoxContainer.ALIGNMENT_CENTER
	add_theme_constant_override(&"separation", GAP)
	_full = load(HEART_FULL_PATH) as Texture2D
	_empty = load(HEART_EMPTY_PATH) as Texture2D
	if _full == null or _empty == null:
		push_error("HeartRow: heart icons are missing under res://assets/icons/")
	_rebuild()


func _rebuild() -> void:
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	_icons.clear()
	for index: int in range(max_hp):
		var icon := TextureRect.new()
		icon.name = "Heart_%d" % index
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_SCALE
		icon.custom_minimum_size = Vector2(float(icon_size), float(icon_size))
		icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		add_child(icon)
		_icons.append(icon)
	_update_icons()


func _update_icons() -> void:
	for index: int in range(_icons.size()):
		_icons[index].texture = _full if index < hp else _empty
