class_name JourneyCarousel
extends Control

const TILE_MS: float = 10000.0
const LOOP_MS: float = 50000.0
const HERO_SCALE: float = 0.52
const STRIP_GROUND: float = 880.0 / 1024.0
const HERO_SOLE: float = 244.0 / 256.0
const TILE_PATHS: Array[String] = [
	"res://assets/journey/tiles/tile_01.png",
	"res://assets/journey/tiles/tile_02.png",
	"res://assets/journey/tiles/tile_08.png",
	"res://assets/journey/tiles/tile_04.png",
	"res://assets/journey/tiles/tile_05.png",
]

@export var hero_type: String = "knight":
	set(value):
		hero_type = value
		if is_node_ready():
			_set_hero()
@export var walking: bool = true:
	set(value):
		walking = value
		if is_node_ready():
			_set_walking()

var _tile_textures: Array[Texture2D] = []
var _tiles: Array[TextureRect] = []
var _start_ticks_msec: int = 0
var _last_phase: int = -1
var _sky: TextureRect
var _gradient: TextureRect
var _hero: AnimatedSprite2D


func _ready() -> void:
	_build_background()
	_build_tiles()
	_build_hero()
	_start_ticks_msec = Time.get_ticks_msec()
	resized.connect(_layout)
	_layout()


func _process(_delta: float) -> void:
	var elapsed_msec: int = Time.get_ticks_msec() - _start_ticks_msec
	var strip_width: float = size.y * 5.0
	var loop_fraction: float = float(elapsed_msec % int(LOOP_MS)) / LOOP_MS
	var offset: float = -loop_fraction * strip_width
	for copy_index: int in range(2):
		var copy_x: float = offset + float(copy_index) * strip_width
		for slot_index: int in range(5):
			var tile_index: int = copy_index * 5 + slot_index
			_tiles[tile_index].position = Vector2(copy_x + float(slot_index) * size.y, 0.0)
	var phase: int = int(floor(float(elapsed_msec) / TILE_MS))
	if phase != _last_phase:
		_last_phase = phase
		_update_tile_cycle(phase)


func _build_background() -> void:
	_gradient = TextureRect.new()
	_gradient.name = "Gradient"
	_gradient.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_gradient.set_anchors_preset(Control.PRESET_FULL_RECT)
	var gradient: Gradient = Gradient.new()
	gradient.colors = PackedColorArray([
		Color(4.0 / 255.0, 12.0 / 255.0, 21.0 / 255.0),
		Color(1.0 / 255.0, 3.0 / 255.0, 5.0 / 255.0),
	])
	var texture: GradientTexture2D = GradientTexture2D.new()
	texture.gradient = gradient
	texture.width = 1
	texture.height = 64
	texture.fill = GradientTexture2D.FILL_LINEAR
	texture.fill_from = Vector2(0.0, 0.0)
	texture.fill_to = Vector2(0.0, 1.0)
	_gradient.texture = texture
	_gradient.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_gradient.stretch_mode = TextureRect.STRETCH_SCALE
	add_child(_gradient)

	_sky = TextureRect.new()
	_sky.name = "Sky"
	_sky.texture = load("res://assets/journey/sky.png")
	_sky.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sky.set_anchors_preset(Control.PRESET_FULL_RECT)
	_sky.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_sky.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	add_child(_sky)


func _build_tiles() -> void:
	for tile_path: String in TILE_PATHS:
		_tile_textures.append(load(tile_path) as Texture2D)
	for tile_index: int in range(10):
		var tile: TextureRect = TextureRect.new()
		tile.name = "Tile_%d" % tile_index
		tile.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tile.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tile.stretch_mode = TextureRect.STRETCH_SCALE
		tile.size = Vector2(size.y, size.y)
		add_child(tile)
		_tiles.append(tile)
	_update_tile_cycle(0)


func _build_hero() -> void:
	_hero = AnimatedSprite2D.new()
	_hero.name = "Hero"
	_hero.flip_h = true
	add_child(_hero)
	_set_hero()


func _set_hero() -> void:
	if _hero == null:
		return
	var frames: SpriteFrames = load("res://assets/sprites/heroes/hero_%s_walk.tres" % hero_type) as SpriteFrames
	_hero.sprite_frames = frames
	_hero.frame = 0
	_set_walking()
	_layout()


func _set_walking() -> void:
	if _hero == null:
		return
	if walking:
		_hero.play(&"default")
	else:
		_hero.stop()


func _update_tile_cycle(phase: int) -> void:
	for copy_index: int in range(2):
		for slot_index: int in range(5):
			var cycle_index: int = posmod(phase + slot_index, 5)
			_tiles[copy_index * 5 + slot_index].texture = _tile_textures[cycle_index]
			_tiles[copy_index * 5 + slot_index].size = Vector2(size.y, size.y)


func _layout() -> void:
	if _sky != null:
		_sky.set_anchors_preset(Control.PRESET_FULL_RECT)
	if _gradient != null:
		_gradient.set_anchors_preset(Control.PRESET_FULL_RECT)
	var hero_height: float = size.y * HERO_SCALE
	var hero_top: float = size.y * STRIP_GROUND - hero_height * HERO_SOLE
	if _hero != null:
		_hero.scale = Vector2(hero_height / 256.0, hero_height / 256.0)
		# Pixel art: land the sprite on whole pixels so the walk strip stays crisp.
		_hero.position = Vector2(
			roundf(size.x * 0.5), roundf(hero_top + hero_height * 0.5)
		)
	for tile: TextureRect in _tiles:
		tile.size = Vector2(size.y, size.y)
