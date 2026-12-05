extends SceneTree

const HERO_TYPES: Array[String] = [
	"monk", "ranger", "druid", "rogue", "knight",
	"paladin", "ninja", "mage", "warlock",
]


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	get_root().size = Vector2i(360, 640)
	var failed: bool = false
	for hero_type: String in HERO_TYPES:
		var frames: SpriteFrames = load("res://assets/sprites/heroes/hero_%s_walk.tres" % hero_type) as SpriteFrames
		if frames == null:
			push_error("Missing SpriteFrames for %s" % hero_type)
			failed = true
			continue
		var frame_count: int = frames.get_frame_count(&"default")
		print("journey_smoke hero=%s frames=%d" % [hero_type, frame_count])
		if frame_count < 2:
			push_error("Hero %s has only %d frames" % [hero_type, frame_count])
			failed = true

	var stage_scene: PackedScene = load("res://scenes/journey/JourneyStage.tscn") as PackedScene
	var stage: JourneyStage = stage_scene.instantiate() as JourneyStage
	stage.hp = 5
	stage.xp = 1500
	stage.level = 3
	stage.hero_type = "knight"
	stage.set_anchors_preset(Control.PRESET_TOP_LEFT)
	stage.position = Vector2.ZERO
	stage.size = Vector2(360.0, 640.0)
	get_root().add_child(stage)
	await process_frame
	stage.set_anchors_preset(Control.PRESET_TOP_LEFT)
	stage.position = Vector2.ZERO
	stage.size = Vector2(360.0, 640.0)
	stage._layout()

	var top: JourneyTopHud = stage.find_child("TopHud", true, false) as JourneyTopHud
	var carousel: JourneyCarousel = stage.find_child("Carousel", true, false) as JourneyCarousel
	var dock: JourneyDock = stage.find_child("Dock", true, false) as JourneyDock
	var hero: AnimatedSprite2D = carousel.find_child("Hero", true, false) as AnimatedSprite2D
	if top == null or carousel == null or dock == null or hero == null:
		push_error("JourneyStage geometry nodes are missing")
		failed = true
	else:
		var hero_rect: Rect2 = Rect2(hero.position - hero.scale * 256.0 * 0.5, hero.scale * 256.0)
		print("journey_smoke top_panel=%s carousel=%s dock=%s hero_rect=%s" % [
			top.size,
			carousel.size,
			dock.size,
			hero_rect,
		])
		if top.size.x <= 0.0 or carousel.size.y <= 0.0 or dock.size.x <= 0.0:
			push_error("Invalid JourneyStage panel geometry")
			failed = true

	if failed:
		print("journey_smoke FAILED")
		quit(1)
	else:
		print("journey_smoke OK")
		quit(0)
