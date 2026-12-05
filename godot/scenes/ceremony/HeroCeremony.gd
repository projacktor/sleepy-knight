extends "res://scenes/shared/ArtStage.gd"

const HERO := "res://ui/common/HeroSprite.tscn"
const HEARTS := "res://ui/common/HeartRow.tscn"
var title: Label
var hero_name: Label
var loot: Label

func _ready() -> void:
	super()
	panel(stage, "Frame", Rect2(7, 9, 346, 622), "default")
	title = make_label(stage, "Header", Rect2(18, 30, 324, 58), PixelTheme.COLOR_GOLD, 22)
	if GameState.hero == null:
		var back := action(stage, "Back", "Back", "wood", _back)
		place(back, Rect2(30, 536, 300, 52))
	else:
		_build_hero()
		_build_info()
	Locale.locale_changed.connect(_refresh)
	_refresh()

func _build_hero() -> void:
	var band := Control.new()
	stage.add_child(band)
	place(band, Rect2(24, 98, 312, 218))
	band.draw.connect(func() -> void:
		band.draw_set_transform(Vector2(156, 169), 0.0, Vector2(1.0, 0.36))
		band.draw_circle(Vector2.ZERO, 94, Color("a37336"))
		band.draw_circle(Vector2.ZERO, 90, Color("583d22"))
		band.draw_arc(Vector2.ZERO, 78, 0, TAU, 48, Color("b9914b"), 2)
		for i in 8:
			var p := Vector2.RIGHT.rotated(i * TAU / 8) * 84.0
			band.draw_rect(Rect2(p - Vector2(2, 2), Vector2(4, 4)), Color("f4cf77"))
	)
	var hero := (load(HERO) as PackedScene).instantiate() as HeroSprite
	hero.name = "Hero"
	hero.hero_type = String(GameState.hero.type)
	hero.target_size = 128
	band.add_child(hero)
	place(hero, Rect2(92, 48, 128, 128))
	hero.pivot_offset = Vector2(64, 112)
	hero.scale = Vector2.ONE * 0.01
	var tween := create_tween()
	tween.tween_property(hero, "scale", Vector2.ONE, 0.43).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	for offset: int in [5, -4, 3, -2, 0]: tween.tween_property(band, "position:x", 24 + offset, 0.04)

func _build_info() -> void:
	var frame := panel(stage, "HeroPanel", Rect2(22, 319, 316, 289), "wood")
	var info := Control.new()
	frame.add_child(info)
	hero_name = make_label(info, "HeroName", Rect2(14, 17, 288, 46), PixelTheme.COLOR_GOLD, 27)
	var divider := Control.new()
	info.add_child(divider)
	place(divider, Rect2(28, 73, 260, 12))
	divider.draw.connect(func() -> void:
		divider.draw_rect(Rect2(0, 5, 116, 2), Color("987035"))
		divider.draw_rect(Rect2(144, 5, 116, 2), Color("987035"))
		divider.draw_colored_polygon(PackedVector2Array([Vector2(130,0), Vector2(136,6), Vector2(130,12), Vector2(124,6)]), Color("d9a24a"))
	)
	loot = make_label(info, "Loot", Rect2(15, 98, 286, 30), PixelTheme.COLOR_TEXT, 18)
	var hearts := (load(HEARTS) as PackedScene).instantiate() as HeartRow
	hearts.name = "Hearts"
	hearts.hp = GameState.hp
	info.add_child(hearts)
	place(hearts, Rect2(16, 149, 284, 32))
	var next := action(info, "Continue", "Continue", "gold", _continue)
	place(next, Rect2(24, 210, 268, 51))
	frame.modulate.a = 0
	create_tween().tween_property(frame, "modulate:a", 1, 0.6)

func _refresh(_tag: String = "") -> void:
	if hero_name == null:
		fit_caption(title, tr("Summoning your hero..."), 22)
		return
	fit_caption(title, tr("YOUR HERO AWAKENS").to_upper(), 24)
	fit_caption(hero_name, tr(String(GameState.hero.type).capitalize()).to_upper(), 27)
	loot.text = tr("RARE LOOT") + " +%d%%" % (GameState.level * 5)

func _back() -> void:
	SceneRouter.go_to(Routes.scene_path(Routes.TAVERN_ORACLE), {}, true)

func _continue() -> void:
	SceneRouter.dismiss_to(Routes.scene_path(Routes.START_HOME))
