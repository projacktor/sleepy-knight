extends TextureButton

const Patch := preload("res://scenes/shared/ArtPatch.gd")
const PREFIX := "res://assets/ui/luma/btn_"
var kind := ""
var patch := Patch.new()
var caption := Label.new()

func _ready() -> void:
	ignore_texture_size = true
	stretch_mode = TextureButton.STRETCH_SCALE
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	focus_mode = Control.FOCUS_NONE
	add_child(patch)
	caption.name = "Caption"
	caption.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	caption.clip_text = true
	add_child(caption)
	button_down.connect(_paint.bind(true))
	button_up.connect(_paint.bind(false))

func configure(style: String, value: String) -> void:
	if style != kind:
		kind = style
		texture_normal = load(PREFIX + kind + ".png") as Texture2D
		texture_pressed = load(PREFIX + kind + "_down.png") as Texture2D
	accessibility_name = value
	var margin := 0.11 if kind == "empty" else 0.14
	caption.position = Vector2(size.x * margin, 0)
	caption.size = Vector2(size.x * (1.0 - 2.0 * margin), size.y)
	caption.text = value
	var font := caption.get_theme_font(&"font")
	var point := 20 if kind != "adjust" else 16
	while point > 7 and font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, point).x > caption.size.x:
		point -= 1
	caption.add_theme_font_size_override(&"font_size", point)
	caption.add_theme_color_override(&"font_color", Color("37200d") if kind == "accept" else PixelTheme.COLOR_TEXT)
	_paint(false)

func _paint(down: bool) -> void:
	caption.position.y = 1 if down else 0
	patch.visible = kind != "empty"
	if not patch.visible: return
	var image := texture_pressed if down else texture_normal
	var dims := image.get_size()
	patch.position = size * Vector2(0.17, 0.18)
	patch.size = size * Vector2(0.69, 0.64)
	patch.paint(image, Rect2(dims * Vector2(0.135, 0.18), dims * Vector2(0.032, 0.64)), size.x * 0.032)
