class_name JourneyStage
extends Control

const SAFE_PADDING: float = 16.0
const TOP_ASPECT: float = 2160.0 / 820.0
const BOTTOM_ASPECT: float = 2160.0 / 950.0

@export var hp: int = 5:
	set(value):
		hp = clampi(value, 0, 7)
		if is_node_ready():
			_apply_state()
@export var xp: int = 1500:
	set(value):
		xp = maxi(value, 0)
		if is_node_ready():
			_apply_state()
@export var level: int = 3:
	set(value):
		level = maxi(value, 0)
		if is_node_ready():
			_apply_state()
@export var hero_type: String = "knight":
	set(value):
		hero_type = value
		if is_node_ready() and _carousel != null:
			_carousel.hero_type = value

signal wake_pressed
signal bag_pressed
signal settings_pressed

var _top_hud: JourneyTopHud
var _carousel: JourneyCarousel
var _dock: JourneyDock


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var background: ColorRect = ColorRect.new()
	background.name = "Background"
	background.color = Color("#030304")
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	var top_scene: PackedScene = load("res://ui/journey/JourneyTopHud.tscn") as PackedScene
	_top_hud = top_scene.instantiate() as JourneyTopHud
	_top_hud.name = "TopHud"
	add_child(_top_hud)

	var carousel_scene: PackedScene = load("res://ui/journey/JourneyCarousel.tscn") as PackedScene
	_carousel = carousel_scene.instantiate() as JourneyCarousel
	_carousel.name = "Carousel"
	add_child(_carousel)

	var dock_scene: PackedScene = load("res://ui/journey/JourneyDock.tscn") as PackedScene
	_dock = dock_scene.instantiate() as JourneyDock
	_dock.name = "Dock"
	_dock.wake_pressed.connect(func() -> void: wake_pressed.emit())
	_dock.bag_pressed.connect(func() -> void: bag_pressed.emit())
	_dock.settings_pressed.connect(func() -> void: settings_pressed.emit())
	add_child(_dock)
	resized.connect(_layout)
	_apply_state()
	_layout()


func _apply_state() -> void:
	if _top_hud != null:
		_top_hud.hp = hp
		_top_hud.xp = xp
		_top_hud.level = level
	if _carousel != null:
		_carousel.hero_type = hero_type


func _layout() -> void:
	var panel_width: float = size.x - SAFE_PADDING * 2.0
	var top_height: float = panel_width / TOP_ASPECT
	var bottom_height: float = panel_width / BOTTOM_ASPECT
	_top_hud.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_top_hud.position = Vector2(SAFE_PADDING, SAFE_PADDING)
	_top_hud.size = Vector2(panel_width, top_height)

	var carousel_height: float = size.y - SAFE_PADDING * 2.0 - top_height - bottom_height + 4.0
	_carousel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_carousel.position = Vector2(SAFE_PADDING, SAFE_PADDING + top_height - 2.0)
	_carousel.size = Vector2(panel_width, carousel_height)

	var dock_y: float = size.y - SAFE_PADDING - bottom_height
	_dock.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_dock.position = Vector2(SAFE_PADDING, dock_y)
	_dock.size = Vector2(panel_width, bottom_height)


func get_carousel() -> JourneyCarousel:
	return _carousel
