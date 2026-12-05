extends ColorRect
## A single fitted coordinate system for the painting and its interactive ink.

const PAGE := Vector2(360, 640)
const PANEL_SCENE := "res://ui/common/PixelPanel.tscn"
const BUTTON_SCENE := "res://ui/common/PixelButton.tscn"

var stage := Control.new()

func _ready() -> void:
	KitTheme.apply(self)
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	stage.name = "Stage"
	stage.size = PAGE
	stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(stage)
	resized.connect(_fit_stage)
	_fit_stage()

func _fit_stage() -> void:
	var factor := minf(size.x / PAGE.x, size.y / PAGE.y)
	stage.scale = Vector2.ONE * factor
	stage.position = (size - PAGE * factor) * 0.5

func place(control: Control, rect: Rect2) -> void:
	control.position = rect.position
	control.size = rect.size

func picture(parent: Control, id: String, image: Texture2D, rect: Rect2) -> TextureRect:
	var face := TextureRect.new()
	face.name = id
	face.texture = image
	face.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	face.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(face)
	place(face, rect)
	return face

func make_label(parent: Control, id: String, rect: Rect2, ink: Color, font_size: int) -> Label:
	var label := Label.new()
	label.name = id
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.clip_text = true
	label.add_theme_color_override(&"font_color", ink)
	label.add_theme_font_size_override(&"font_size", font_size)
	parent.add_child(label)
	place(label, rect)
	return label

func fit_caption(label: Label, value: String, max_size: int) -> void:
	label.text = value
	var font := label.get_theme_font(&"font")
	var font_size := max_size
	while font_size > 5 and font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > label.size.x:
		font_size -= 1
	label.add_theme_font_size_override(&"font_size", font_size)

func panel(parent: Control, id: String, rect: Rect2, variant: String, rivets := true) -> PixelPanel:
	var frame := (load(PANEL_SCENE) as PackedScene).instantiate() as PixelPanel
	frame.name = id
	frame.variant = variant
	frame.show_rivets = rivets
	parent.add_child(frame)
	place(frame, rect)
	return frame

func action(parent: Control, id: String, key: String, tone: String, callback: Callable) -> PixelButton:
	var button := (load(BUTTON_SCENE) as PackedScene).instantiate() as PixelButton
	button.name = id
	button.translation_key = key
	button.tone = tone
	button.pressed.connect(callback)
	parent.add_child(button)
	return button
