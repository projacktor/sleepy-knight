class_name JourneyTopHud
extends Control

const TOP_ASPECT: float = 2160.0 / 820.0

@export var hp: int = 5:
	set(value):
		hp = clampi(value, 0, 7)
		if is_node_ready():
			_layout()
@export var xp: int = 1500:
	set(value):
		xp = maxi(value, 0)
		if is_node_ready():
			_layout()
@export var level: int = 3:
	set(value):
		level = maxi(value, 0)
		if is_node_ready():
			_layout()

var _background: TextureRect
var _hearts: Array[TextureRect] = []
var _level_label: Label
var _xp_fill: TextureRect
var _font: Font
var _heart_full: Texture2D
var _heart_empty: Texture2D
var _xp_texture: Texture2D


func _ready() -> void:
	_font = load("res://ui/fonts/PixelifySans_700Bold.ttf") as Font
	_heart_full = load("res://assets/icons/heart_full.png")
	_heart_empty = load("res://assets/icons/heart_empty.png")
	_xp_texture = load("res://assets/journey/xp_bar.png")
	_background = TextureRect.new()
	_background.name = "HudTopArt"
	_background.texture = load("res://assets/journey/hud_top.png")
	_background.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_background.stretch_mode = TextureRect.STRETCH_SCALE
	_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_background.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_background)
	for heart_index: int in range(7):
		var heart: TextureRect = TextureRect.new()
		heart.name = "Heart_%d" % heart_index
		heart.mouse_filter = Control.MOUSE_FILTER_IGNORE
		heart.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		heart.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
		add_child(heart)
		_hearts.append(heart)
	_level_label = Label.new()
	_level_label.name = "Level"
	_level_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_level_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_level_label.add_theme_font_override("font", _font)
	_level_label.add_theme_color_override("font_color", Color("#eab54d"))
	_level_label.add_theme_constant_override("letter_spacing", 1)
	add_child(_level_label)
	_xp_fill = TextureRect.new()
	_xp_fill.name = "XpFill"
	_xp_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_xp_fill.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_xp_fill.stretch_mode = TextureRect.STRETCH_SCALE
	add_child(_xp_fill)
	resized.connect(_layout)
	var locale := get_node_or_null("/root/Locale")
	if locale != null: locale.connect(&"locale_changed", func(_tag: String) -> void: _layout())
	_layout()


func _layout() -> void:
	var panel_width: float = size.x
	var heart_box: Rect2 = Rect2(panel_width * 0.07, size.y * 0.11, panel_width * 0.86, size.y * 0.415)
	var heart_size: float = roundf(panel_width * 0.06)
	var gap: float = panel_width * 0.0244
	var row_width: float = heart_size * 7.0 + gap * 6.0
	var heart_y: float = heart_box.position.y + (heart_box.size.y - heart_size) * 0.5
	for index: int in range(7):
		var heart: TextureRect = _hearts[index]
		heart.texture = _heart_full if index < hp else _heart_empty
		heart.position = Vector2(heart_box.position.x + (heart_box.size.x - row_width) * 0.5 + float(index) * (heart_size + gap), heart_y)
		heart.size = Vector2(heart_size, heart_size)

	var badge: Rect2 = Rect2(panel_width * 0.0694, size.y * 0.5537, panel_width * 0.2282, size.y * 0.311)
	_level_label.position = badge.position
	_level_label.size = badge.size
	_level_label.add_theme_font_size_override("font_size", maxi(8, roundi(panel_width * 0.042)))
	_level_label.text = tr("LV") + " " + str(level)

	var progress: float = float(xp % 700) / 700.0
	var state: int = clampi(ceili(progress * 7.0), 0, 7)
	_xp_fill.visible = state > 0
	if state > 0:
		var groove: Rect2 = Rect2(panel_width * 0.4306, size.y * 0.6451, panel_width * 0.5, size.y * 0.1476)
		var atlas: AtlasTexture = AtlasTexture.new()
		atlas.atlas = _xp_texture
		atlas.region = Rect2(float(state - 1) * 1091.0, 0.0, 1091.0, 121.0)
		_xp_fill.texture = atlas
		_xp_fill.position = groove.position
		_xp_fill.size = groove.size
