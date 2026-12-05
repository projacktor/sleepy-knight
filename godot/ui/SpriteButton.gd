class_name SpriteButton
extends Control

signal pressed
signal state_changed(is_pressed: bool)

@export var normal_texture: Texture2D
@export var pressed_texture: Texture2D
@export var overlay_text: String = ""

var _normal: TextureRect
var _pressed: TextureRect
var _overlay: Label
var _hit_area: Button


func _ready() -> void:
	_normal = get_node("Normal") as TextureRect
	_pressed = get_node("Pressed") as TextureRect
	_overlay = get_node("Overlay") as Label
	_hit_area = get_node("HitArea") as Button
	_normal.texture = normal_texture
	_pressed.texture = pressed_texture
	_normal.visible = true
	_pressed.visible = false
	_overlay.visible = not overlay_text.is_empty()
	_overlay.text = overlay_text
	_hit_area.button_down.connect(_on_button_down)
	_hit_area.button_up.connect(_on_button_up)
	_hit_area.pressed.connect(_on_pressed)


func set_normal_texture(texture: Texture2D) -> void:
	normal_texture = texture
	if is_node_ready():
		_normal.texture = texture


func set_pressed_texture(texture: Texture2D) -> void:
	pressed_texture = texture
	if is_node_ready():
		_pressed.texture = texture


func set_overlay_text(text: String) -> void:
	overlay_text = text
	if is_node_ready():
		_overlay.text = text
		_overlay.visible = not text.is_empty()


func _on_button_down() -> void:
	_normal.visible = false
	_pressed.visible = true
	state_changed.emit(true)


func _on_button_up() -> void:
	_normal.visible = true
	_pressed.visible = false
	state_changed.emit(false)


func _on_pressed() -> void:
	pressed.emit()
