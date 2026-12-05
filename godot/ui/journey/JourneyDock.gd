class_name JourneyDock
extends Control

const BOTTOM_ASPECT: float = 2160.0 / 950.0
# Text pocket and clean wood above the glyphs, in the 455×490 button art.
const BAG_POCKET := Rect2(60, 183, 290, 151)
const BAG_GRAIN := Rect2(60, 179, 290, 13)
const BAG_PRESS_OFFSET := Vector2(2, 14)

signal wake_pressed
signal bag_pressed
signal settings_pressed

var _background: TextureRect
var _wake: SpriteButton
var _bag: SpriteButton
var _settings: SpriteButton
var _font: Font
var _bag_cover := TextureRect.new()
var _bag_label: Label
var _bag_rest_wood: AtlasTexture
var _bag_pressed_wood: AtlasTexture
var _bag_held := false


func _ready() -> void:
	_font = KitTheme.get_shared().default_font
	_background = TextureRect.new()
	_background.name = "HudBottomArt"
	_background.texture = load("res://assets/journey/hud_bottom.png")
	_background.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_background.stretch_mode = TextureRect.STRETCH_SCALE
	_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_background.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_background)
	var button_scene: PackedScene = load("res://ui/SpriteButton.tscn") as PackedScene
	_wake = button_scene.instantiate() as SpriteButton
	_wake.name = "Wake"
	_wake.normal_texture = load("res://assets/journey/plate.png")
	_wake.pressed_texture = load("res://assets/journey/plate_pressed.png")
	_wake.overlay_text = tr("Wake up", "action").to_upper()
	_wake.pressed.connect(func() -> void: wake_pressed.emit())
	_wake.state_changed.connect(_on_wake_state)
	add_child(_wake)
	_bag = button_scene.instantiate() as SpriteButton
	_bag.name = "Bag"
	_bag.normal_texture = load("res://assets/journey/btn_bag.png")
	_bag.pressed_texture = load("res://assets/journey/btn_bag_pressed.png")
	_bag.pressed.connect(func() -> void: bag_pressed.emit())
	add_child(_bag)
	_setup_bag_face()
	_settings = button_scene.instantiate() as SpriteButton
	_settings.name = "Settings"
	_settings.normal_texture = load("res://assets/journey/btn_settings.png")
	_settings.pressed_texture = load("res://assets/journey/btn_settings_pressed.png")
	_settings.pressed.connect(func() -> void: settings_pressed.emit())
	add_child(_settings)
	resized.connect(_layout)
	var locale := get_node_or_null("/root/Locale")
	if locale != null: locale.connect(&"locale_changed", _refresh_locale)
	_refresh_locale("")
	_layout()


func _refresh_locale(_tag: String) -> void:
	_wake.set_overlay_text(tr("Wake up", "action").to_upper())
	_bag.set_overlay_text(tr("Bag").to_upper())
	(_bag.get_node("HitArea") as Button).accessibility_name = tr("Bag")
	_layout_bag_face()


func _setup_bag_face() -> void:
	_bag_label = _bag.get_node("Overlay") as Label
	_bag_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	_bag_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_bag_label.clip_text = true
	_bag_label.add_theme_font_override(&"font", _font)
	_bag_label.add_theme_color_override(&"font_color", Color("f4cd83"))
	_bag_cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bag_cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bag.add_child(_bag_cover)
	_bag.move_child(_bag_cover, _bag_label.get_index())
	_bag_rest_wood = AtlasTexture.new()
	_bag_rest_wood.atlas = _bag.normal_texture
	_bag_rest_wood.region = BAG_GRAIN
	_bag_pressed_wood = AtlasTexture.new()
	_bag_pressed_wood.atlas = _bag.pressed_texture
	_bag_pressed_wood.region = Rect2(BAG_GRAIN.position + BAG_PRESS_OFFSET, BAG_GRAIN.size)
	_bag.state_changed.connect(_on_bag_state)
	_on_bag_state(false)


func _on_bag_state(held: bool) -> void:
	_bag_held = held
	_bag_cover.texture = _bag_pressed_wood if held else _bag_rest_wood
	_layout_bag_face()


func _layout_bag_face() -> void:
	var art := _bag.normal_texture.get_size()
	var k := minf(_bag.size.x / art.x, _bag.size.y / art.y)
	if k <= 0: return
	var origin := (_bag.size - art * k) * 0.5 + BAG_POCKET.position * k
	_bag_cover.position = origin + (BAG_PRESS_OFFSET * k if _bag_held else Vector2.ZERO)
	_bag_cover.size = BAG_POCKET.size * k
	var point := maxi(8, roundi(100 * k))
	while point > 6 and _font.get_string_size(_bag_label.text, HORIZONTAL_ALIGNMENT_CENTER, -1, point).x > _bag_cover.size.x:
		point -= 1
	_bag_label.add_theme_font_size_override(&"font_size", point)
	_bag_label.position = origin + (Vector2.DOWN * 2 if _bag_held else Vector2.ZERO)
	_bag_label.size = _bag_cover.size


func _layout() -> void:
	var panel_width: float = size.x
	_place(_wake, Rect2(panel_width * 0.063, size.y * 0.2147, panel_width * 0.4213, size.y * 0.6))
	_place(_bag, Rect2(panel_width * 0.5333, size.y * 0.2737, panel_width * 0.2106, size.y * 0.5158))
	_place(_settings, Rect2(panel_width * 0.7481, size.y * 0.2779, panel_width * 0.213, size.y * 0.5053))
	_layout_bag_face()
	var overlay: Label = _wake.find_child("Overlay", true, false) as Label
	if overlay != null:
		overlay.add_theme_font_override("font", _font)
		overlay.add_theme_font_size_override("font_size", maxi(8, roundi(panel_width * 0.062)))
		overlay.add_theme_constant_override("letter_spacing", 2)
		overlay.add_theme_color_override("font_color", Color("#3a2213"))


func _place(button: SpriteButton, box: Rect2) -> void:
	button.set_anchors_preset(Control.PRESET_TOP_LEFT)
	button.position = box.position
	button.size = box.size


func _on_wake_state(is_pressed: bool) -> void:
	var overlay: Label = _wake.find_child("Overlay", true, false) as Label
	if overlay != null:
		overlay.position = Vector2(0.0, 2.0 if is_pressed else 0.0)
