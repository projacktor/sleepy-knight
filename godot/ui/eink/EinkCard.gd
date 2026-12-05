class_name EinkCardHost
extends Node

signal _card_released

const Fonts := preload("res://ui/theme/theme_factory.gd")
const HERO_DIR := "res://assets/sprites_1bit/heroes/hero_"
const HEROES := ["monk", "ranger", "druid", "rogue", "knight", "paladin", "ninja", "mage", "warlock"]
const HEART_FULL := preload("res://assets/sprites_1bit/misc/1bit_heart_full.png")
const HEART_EMPTY := preload("res://assets/sprites_1bit/misc/1bit_heart_empty.png")
const LABELS := {"en": ["LV", "STREAK", "NEXT"], "ru": ["УР.", "СЕРИЯ", "ДАЛЕЕ"], "zh-Hans": ["等级", "连胜", "下级"]}

@onready var _card: SubViewport = $Card
@onready var _icon: SubViewport = $Icon
@onready var _paper: Control = $Card/Paper
var _portrait: TextureRect
var _title: Label
var _level: Label
var _streak: Label
var _next: Label
var _hearts: Array[TextureRect] = []
var _empty_heart: Texture2D
var _cell_insides: Array[ColorRect] = []
var _busy := false

func _ready() -> void:
	_paper.theme = _ink_theme()
	_frame(Rect2i(0, 0, 296, 152))
	_frame(Rect2i(8, 12, 96, 128))
	_portrait = _picture(Rect2i(10, 30, 92, 92))
	_title = _label(Rect2i(114, 14, 120, 28), 16)
	_solid(Rect2i(236, 16, 52, 24), Color.BLACK)
	_level = _label(Rect2i(238, 16, 48, 24), 12, Color.WHITE)
	_level.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_solid(Rect2i(114, 46, 174, 2), Color.BLACK)
	if DisplayServer.get_name() != "headless": _empty_heart = _ink_outline(HEART_EMPTY)
	for i in 7: _hearts.append(_picture(Rect2i(114 + 19 * i, 59, 16, 16)))
	_streak = _label(Rect2i(114, 82, 174, 24), 16)
	_next = _label(Rect2i(114, 110, 54, 26), 12)
	for i in 7: _cell_insides.append(_frame(Rect2i(171 + 17 * i, 116, 14, 14)))
	var service := get_node_or_null(^"/root/EinkService")
	if service != null: service.set_capture_providers(render_card_png_base64, render_icon_png_base64)
	var game_state := get_node_or_null(^"/root/GameState")
	if game_state != null:
		game_state.changed.connect(func() -> void:
			if service != null and service.has_config(): service.schedule_push(game_state.state.game)
		)

static func _ink_outline(texture: Texture2D) -> Texture2D:
	# The empty heart strip is a white outline on transparent paper: its alpha, not its RGB, carries the outline.
	var image := texture.get_image()
	if image == null or image.is_empty(): return null
	image.resize(16, 16, Image.INTERPOLATE_NEAREST)
	for y in 16:
		for x in 16:
			image.set_pixel(x, y, Color.BLACK if image.get_pixel(x, y).a >= 0.25 else Color.WHITE)
	return ImageTexture.create_from_image(image)

static func _ink_theme() -> Theme:
	var theme := Theme.new()
	var primary := _ink_font(Fonts.FONT_LATIN_PATH)
	var fallback := _ink_font(Fonts.FONT_CJK_PATH)
	primary.fallbacks = [fallback]
	theme.default_font = primary
	theme.set_color(&"font_color", &"Label", Color.BLACK)
	return theme

static func _ink_font(path: String) -> FontFile:
	# FontFile resources are shared with the game UI; change only the capture copy.
	var font := (load(path) as FontFile).duplicate() as FontFile
	font.antialiasing = TextServer.FONT_ANTIALIASING_NONE
	font.oversampling = 1.0
	font.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
	font.generate_mipmaps = false
	return font

func _place(node: Control, rect: Rect2i) -> void:
	node.position = rect.position
	node.size = rect.size
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_paper.add_child(node)

func _solid(rect: Rect2i, color: Color) -> ColorRect:
	var fill := ColorRect.new()
	fill.color = color
	_place(fill, rect)
	return fill

func _frame(rect: Rect2i) -> ColorRect:
	_solid(rect, Color.BLACK)
	return _solid(rect.grow(-2), Color.WHITE)

func _picture(rect: Rect2i) -> TextureRect:
	var picture := TextureRect.new()
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_place(picture, rect)
	return picture

func _label(rect: Rect2i, font_size: int, color := Color.BLACK) -> Label:
	var label := Label.new()
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.clip_text = true
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override(&"font_size", font_size)
	label.add_theme_color_override(&"font_color", color)
	_place(label, rect)
	return label

func render_card_png_base64(game_dict: Dictionary) -> String:
	if not _can_capture(_card): return ""
	var hero: Variant = game_dict.get("hero")
	if not hero is Dictionary or hero.get("type") not in HEROES: return ""
	while _busy: await _card_released
	_busy = true
	var data := ""
	if _layout(game_dict, hero): data = await _capture(_card)
	_busy = false
	_card_released.emit()
	return data

func _layout(game: Dictionary, hero: Dictionary) -> bool:
	var strip := load(HERO_DIR + str(hero.type) + ".tres") as SpriteFrames
	if strip == null or _empty_heart == null: return false
	_portrait.texture = strip.get_frame_texture(&"default", 0)
	var locale := get_node_or_null(^"/root/Locale")
	var labels: Array = LABELS.get(locale.get_locale() if locale else "en", LABELS.en)
	_title.text = tr(str(hero.type).capitalize())
	_level.text = "%s %d" % [labels[0], int(hero.get("level", 1))]
	var streak := int(game.get("perfectWeekStreak", 0))
	_streak.text = "%s %d" % [labels[1], streak]
	_next.text = labels[2]
	for i in 7:
		_hearts[i].texture = HEART_FULL if i < int(game.get("hp", 0)) else _empty_heart
		_cell_insides[i].color = Color.BLACK if i < streak else Color.WHITE
	return true

func render_icon_png_base64(_game_dict: Dictionary = {}) -> String:
	return await _capture(_icon) if _can_capture(_icon) else ""

func _can_capture(viewport: SubViewport) -> bool:
	return is_inside_tree() and is_instance_valid(viewport) and DisplayServer.get_name() != "headless"

func _capture(viewport: SubViewport) -> String:
	await RenderingServer.frame_post_draw
	if not _can_capture(viewport): return ""
	var texture := viewport.get_texture()
	var image := texture.get_image() if texture != null else null
	if image == null or image.is_empty() or image.get_size() != viewport.size: return ""
	var width := image.get_width()
	var pixels := PackedByteArray()
	pixels.resize(width * image.get_height())
	for y in image.get_height():
		for x in width:
			pixels[y * width + x] = 0 if image.get_pixel(x, y).get_luminance() < 0.5 else 255
	var bw := Image.create_from_data(width, image.get_height(), false, Image.FORMAT_L8, pixels)
	return Marshalls.raw_to_base64(bw.save_png_to_buffer())
