extends "res://scenes/shared/ArtStage.gd"

signal sleep_pressed
signal navigate(route: StringName)

const Patch := preload("res://scenes/shared/ArtPatch.gd")
const BOOK_PATH := "res://assets/start_screen/background.png"
const CANDLE := "res://assets/start_screen/candle.tres"
const HEARTS := "res://ui/common/HeartRow.tscn"
const BOOK_SCALE := 2.5 # 144x256 export on the 360x640 page
const PLAQUES := {
	"Sleep": Rect2(188, 2608, 1785, 489), "MOSAIC": Rect2(95, 3175, 633, 511),
	"BAG": Rect2(772, 3182, 624, 507), "SETTINGS": Rect2(1446, 3176, 616, 510),
}
const STRIP_RECT := Rect2(46, 44, 2076, 291)
const SLEEP_PLAN_BUTTON := Rect2(1700, 1500, 260, 260)
# Exact text-safe pockets on the exported pixel grid. No part of the book,
# navigation icons, edge bevels or corner rivets is repainted.
const INK := {
	"Sleep": Rect2(58, 182, 58, 16), "MOSAIC": Rect2(14, 233, 29, 9),
	"BAG": Rect2(64, 233, 17, 9), "SETTINGS": Rect2(100, 233, 32, 8),
}
const DESTINATIONS := {"MOSAIC": Routes.MOSAIC, "BAG": Routes.INVENTORY, "SETTINGS": Routes.SETTINGS}
var painting: Texture2D
var hearts: HeartRow
var level_label: Label
var sleep_plan: Button
var captions: Dictionary[String, Label] = {}

func _ready() -> void:
	super()
	color = Color.BLACK
	painting = load(BOOK_PATH) as Texture2D
	picture(stage, "Book", painting, Rect2(Vector2.ZERO, PAGE))
	var candle := AnimatedSprite2D.new()
	candle.name = "Candle"
	candle.centered = false
	candle.sprite_frames = load(CANDLE) as SpriteFrames
	candle.position = Vector2(4, 25) * BOOK_SCALE
	candle.scale = Vector2.ONE * BOOK_SCALE
	stage.add_child(candle)
	candle.play(&"default")
	_build_strip()
	for key: String in PLAQUES: _build_plaque(key)
	_build_sleep_plan()
	Locale.locale_changed.connect(_refresh_text)
	MifitState.changed.connect(_sync_plan)
	_sync_plan()
	_refresh_text()

func _build_strip() -> void:
	var strip := Control.new()
	strip.name = "StatusStrip"
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stage.add_child(strip)
	place(strip, _source_rect(STRIP_RECT))
	hearts = (load(HEARTS) as PackedScene).instantiate() as HeartRow
	hearts.name = "Hearts"
	hearts.icon_size = 27
	strip.add_child(hearts)
	hearts.add_theme_constant_override(&"separation", 3)
	place(hearts, Rect2(10, 1, 207, 46))
	var badge := Panel.new()
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var brass := StyleBoxFlat.new()
	brass.bg_color = Color("21150c")
	brass.border_color = Color("ce9d4d")
	brass.set_border_width_all(2)
	badge.add_theme_stylebox_override(&"panel", brass)
	strip.add_child(badge)
	place(badge, Rect2(strip.size.x - 82, 9, 69, 30))
	level_label = make_label(badge, "Level", Rect2(2, 0, 65, 30), Color("ffdc8c"), 18)

func _build_plaque(key: String) -> void:
	var rect := _source_rect(PLAQUES[key])
	var hit := _hit(key.capitalize() + "Plaque", rect)
	var down := load("res://assets/start_screen/%s_pressed.png" % key.to_lower()) as Texture2D
	var overlay := picture(hit, "Depressed", down, Rect2(Vector2.ZERO, rect.size))
	overlay.hide()
	var grid: Rect2 = INK[key]
	var target := Rect2(grid.position * BOOK_SCALE - rect.position, grid.size * BOOK_SCALE)
	var patch := Patch.new()
	hit.add_child(patch)
	place(patch, target)
	var sample := Rect2(grid.position - Vector2(3, 0), Vector2(3, grid.size.y))
	# The narrow SETTINGS pocket ends near a rivet. Sample the lettering-free
	# rows just above it instead of pulling the rivet into the patch.
	if key != "Sleep": sample = Rect2(grid.position - Vector2(0, 2), Vector2(grid.size.x, 2))
	var down_scale := down.get_size() / rect.size
	var down_sample := Rect2((sample.position * BOOK_SCALE - rect.position) * down_scale, sample.size * BOOK_SCALE * down_scale)
	var tile := sample.size.x * BOOK_SCALE
	patch.paint(painting, sample, tile)
	hit.button_down.connect(func() -> void: overlay.show(); patch.paint(down, down_sample, tile))
	hit.button_up.connect(func() -> void: overlay.hide(); patch.paint(painting, sample, tile))
	var ink := Color("321b0b") if key == "Sleep" else Color("ffd480")
	var caption_rect := target.grow_individual(0, 3, 0, 3)
	if key != "Sleep": caption_rect.size.y = 7 * BOOK_SCALE + 6 # ink baseline, independent of shadow depth
	var caption := make_label(hit, key.capitalize() + "Label", caption_rect, ink, 16)
	captions[key] = caption
	if key == "Sleep": hit.pressed.connect(func() -> void: sleep_pressed.emit())
	else: hit.pressed.connect(func() -> void: navigate.emit(DESTINATIONS[key]))

func _hit(id: String, rect: Rect2) -> Button:
	var hit := Button.new()
	hit.name = id
	hit.flat = true
	hit.focus_mode = Control.FOCUS_NONE
	hit.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	stage.add_child(hit)
	place(hit, rect)
	return hit

func _build_sleep_plan() -> void:
	sleep_plan = _hit("SleepPlanButton", _source_rect(SLEEP_PLAN_BUTTON))
	var face := StyleBoxFlat.new()
	face.bg_color = Color("3c2514")
	face.border_color = Color("bb863e")
	face.set_border_width_all(3)
	sleep_plan.flat = false
	for state_name: StringName in [&"normal", &"hover"]: sleep_plan.add_theme_stylebox_override(state_name, face)
	var down := face.duplicate() as StyleBoxFlat
	down.bg_color = Color("25170e")
	sleep_plan.add_theme_stylebox_override(&"pressed", down)
	sleep_plan.text = "✦"
	sleep_plan.add_theme_color_override(&"font_color", PixelTheme.COLOR_GOLD)
	sleep_plan.pressed.connect(func() -> void: navigate.emit(Routes.SLEEP_PLAN))

func _source_rect(rect: Rect2) -> Rect2:
	return Rect2(rect.position / 6.0, rect.size / 6.0)

func _refresh_text(_tag: String = "") -> void:
	for key: String in captions:
		fit_caption(captions[key], tr(key).to_upper(), 36 if key == "Sleep" else 17)
		(captions[key].get_parent() as Control).accessibility_name = tr(key)
	sleep_plan.accessibility_name = tr("Sleep analysis")
	sleep_plan.tooltip_text = tr("Sleep analysis")
	sync_stats()

func _sync_plan() -> void:
	sleep_plan.visible = MifitState.connected

func sync_stats() -> void:
	hearts.hp = GameState.hp
	fit_caption(level_label, "%s %d" % [tr("LV"), GameState.level], 18)
