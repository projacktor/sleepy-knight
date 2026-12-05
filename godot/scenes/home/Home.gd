extends ColorRect

const Book := preload("res://scenes/home/StartScreen.gd")
const EMPTY := "res://scenes/home/NoHeroHome.tscn"
const FADE_SECONDS := 0.55

@onready var layers: Control = $Layers
var book: Book
var empty: Control
var journey: JourneyStage
var fade: Tween
var progress := 0.0
var sleeping := false
var leaving := false

func _ready() -> void:
	var demo := (load("res://ui/common/DemoPanel.tscn") as PackedScene).instantiate()
	add_child(demo)
	GameState.changed.connect(_sync)
	_sync()

func _sync() -> void:
	if leaving: return
	if GameState.hero == null:
		if empty == null: _show_empty()
		return
	if book == null:
		if empty != null:
			empty.queue_free()
			empty = null
		book = Book.new()
		book.name = "StartScreen"
		book.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		book.sleep_pressed.connect(_sleep)
		book.navigate.connect(_go)
		layers.add_child(book)
		sleeping = GameState.asleep
		if sleeping: _mount_journey()
		_set_progress(1.0 if sleeping else 0.0)
	elif sleeping != GameState.asleep:
		sleeping = GameState.asleep
		_crossfade()
	book.sync_stats()
	if journey != null: _sync_journey()

func _show_empty() -> void:
	if fade != null: fade.kill()
	if book != null:
		book.queue_free()
		book = null
	_drop_journey()
	empty = (load(EMPTY) as PackedScene).instantiate() as Control
	layers.add_child(empty)
	var button := empty.find_child("SetWindow", true, false) as PixelButton
	button.pressed.connect(func() -> void: SceneRouter.go_to(Routes.scene_path(Routes.ONBOARDING), {}, true))

func _mount_journey() -> void:
	if journey != null: return
	journey = (load(Routes.scene_path(Routes.JOURNEY)) as PackedScene).instantiate() as JourneyStage
	journey.name = "JourneyStage"
	_sync_journey()
	journey.wake_pressed.connect(_wake)
	journey.bag_pressed.connect(_go.bind(Routes.INVENTORY))
	journey.settings_pressed.connect(_go.bind(Routes.SETTINGS))
	layers.add_child(journey)

func _sync_journey() -> void:
	if journey.hp != GameState.hp: journey.hp = GameState.hp
	if journey.level != GameState.level: journey.level = GameState.level
	if journey.xp != GameState.xp: journey.xp = GameState.xp
	if journey.hero_type != String(GameState.hero.type): journey.hero_type = String(GameState.hero.type)

func _crossfade() -> void:
	if fade != null: fade.kill()
	if sleeping: _mount_journey()
	var target := 1.0 if sleeping else 0.0
	_set_progress(progress)
	fade = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	fade.tween_method(_set_progress, progress, target, FADE_SECONDS)
	if not sleeping: fade.tween_callback(_drop_journey)

func _set_progress(value: float) -> void:
	progress = value
	book.modulate.a = 1.0 - value
	book.visible = value < 1.0
	book.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED if sleeping else Control.MOUSE_BEHAVIOR_ENABLED
	if journey != null:
		journey.modulate.a = value
		journey.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_ENABLED if sleeping else Control.MOUSE_BEHAVIOR_DISABLED

func _drop_journey() -> void:
	if journey != null:
		layers.remove_child(journey)
		journey.queue_free()
		journey = null

func _sleep() -> void:
	if not leaving and not GameState.asleep and not SceneRouter.is_transitioning():
		GameState.sleep_now()

func _wake() -> void:
	if leaving or not GameState.asleep or SceneRouter.is_transitioning(): return
	leaving = true # wake_now emits changed synchronously, before the curtain covers.
	if fade != null: fade.kill()
	_set_progress(1.0)
	var evaluation: Dictionary = GameState.wake_now()
	if not evaluation.is_empty():
		_go(Routes.DEATH if GameState.hp <= 0 else Routes.MORNING)
	if not SceneRouter.is_transitioning():
		leaving = false
		_sync()

func _go(route: StringName) -> void:
	SceneRouter.go_to(Routes.scene_path(route))
