class_name HeroSprite
extends Control
## Centred animated pixel hero, ported from src/ui/HeroSprite.tsx.
##
## `hero_type` picks one of the nine generated 256x256 strips; `walking`
## swaps the 2-frame front idle strip for the 6-frame side walk cycle (the
## walk art faces left, so it is mirrored to face the travel direction).
## The sprite lands on whole pixels inside a `target_size` square.

const HERO_TYPES: Array[String] = [
	"monk", "ranger", "druid", "rogue", "knight",
	"paladin", "ninja", "mage", "warlock",
]
const SPRITE_DIR: String = "res://assets/sprites/heroes/"
const FRAME_SIZE: float = 256.0

@export_enum("monk", "ranger", "druid", "rogue", "knight", "paladin", "ninja", "mage", "warlock")
var hero_type: String = "knight":
	set(new_type):
		hero_type = new_type
		if is_node_ready():
			_reload()

@export var walking: bool = false:
	set(new_value):
		walking = new_value
		if is_node_ready():
			_reload()

@export var target_size: float = 96.0:
	set(new_size):
		target_size = maxf(new_size, 1.0)
		if is_node_ready():
			custom_minimum_size = Vector2(target_size, target_size)
			_layout()

var _sprite: AnimatedSprite2D = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(target_size, target_size)
	_sprite = AnimatedSprite2D.new()
	_sprite.name = "Sprite"
	_sprite.centered = true
	_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(_sprite)
	resized.connect(_layout)
	_reload()


## The inner animation node, exposed for geometry tests.
func get_animated_sprite() -> AnimatedSprite2D:
	return _sprite


func _reload() -> void:
	if _sprite == null:
		return
	var idle_path: String = "%shero_%s.tres" % [SPRITE_DIR, hero_type]
	var walk_path: String = "%shero_%s_walk.tres" % [SPRITE_DIR, hero_type]
	var use_walk: bool = walking and ResourceLoader.exists(walk_path)
	var path: String = walk_path if use_walk else idle_path
	var frames: SpriteFrames = load(path) as SpriteFrames
	_sprite.sprite_frames = frames
	_sprite.flip_h = use_walk
	if frames == null:
		_sprite.stop()
		push_error("HeroSprite: missing SpriteFrames at %s" % path)
	else:
		_sprite.play(&"default")
	_layout()


func _layout() -> void:
	if _sprite == null:
		return
	var sprite_scale: float = target_size / FRAME_SIZE
	_sprite.scale = Vector2(sprite_scale, sprite_scale)
	_sprite.position = Vector2(roundf(size.x * 0.5), roundf(size.y * 0.5))
