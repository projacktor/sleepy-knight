class_name JourneyDock
extends Control

const BOTTOM_ASPECT: float = 2160.0 / 950.0

signal wake_pressed
signal bag_pressed
signal settings_pressed

var _background: TextureRect
var _wake: SpriteButton
var _bag: SpriteButton
var _settings: SpriteButton
var _font: Font


func _ready() -> void:
	_font = load("res://ui/fonts/PixelifySans_700Bold.ttf") as Font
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
	_settings = button_scene.instantiate() as SpriteButton
	_settings.name = "Settings"
	_settings.normal_texture = load("res://assets/journey/btn_settings.png")
	_settings.pressed_texture = load("res://assets/journey/btn_settings_pressed.png")
	_settings.pressed.connect(func() -> void: settings_pressed.emit())
	add_child(_settings)
	resized.connect(_layout)
	var locale := get_node_or_null("/root/Locale")
	if locale != null: locale.connect(&"locale_changed", _refresh_locale)
	_layout()


func _refresh_locale(_tag: String) -> void:
	_wake.set_overlay_text(tr("Wake up", "action").to_upper())


func _layout() -> void:
	var panel_width: float = size.x
	_place(_wake, Rect2(panel_width * 0.063, size.y * 0.2147, panel_width * 0.4213, size.y * 0.6))
	_place(_bag, Rect2(panel_width * 0.5333, size.y * 0.2737, panel_width * 0.2106, size.y * 0.5158))
	_place(_settings, Rect2(panel_width * 0.7481, size.y * 0.2779, panel_width * 0.213, size.y * 0.5053))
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
