class_name Screen
extends Control
## Common screen chrome, ported from src/ui/Screen.tsx: deep-espresso
## background (theme.ts colors.bg = #221812), one 16 px screen inset, and an
## optional gold title with a short rule. The optional Back button calls
## SceneRouter.back(), matching every RN screen that uses useScreenTransition().
##
## Ported screens inherit this scene and add their content to get_body().
## Keep whole-screen styling out of here: this node only provides the frame.

signal back_requested

const BACKGROUND_COLOR: Color = Color("221812")
const TITLE_COLOR: Color = Color("eab54d")
const SAFE_PADDING: float = 16.0

@export var title: String = "":
	set(value):
		title = value
		_refresh_title()
@export var show_back: bool = true:
	set(value):
		show_back = value
		_refresh_title()
@export var background_texture: Texture2D = null:
	set(value):
		background_texture = value
		_refresh_background()

@onready var _background: ColorRect = $Background
@onready var _background_image: TextureRect = $BackgroundTexture
@onready var _safe_margin: MarginContainer = $SafeMargin
@onready var _title_bar: VBoxContainer = $SafeMargin/Layout/TitleBar
@onready var _back_button: Button = $SafeMargin/Layout/TitleBar/Header/BackButton
@onready var _title_label: Label = $SafeMargin/Layout/TitleBar/Header/TitleLabel
@onready var _title_spacer: Control = $SafeMargin/Layout/TitleBar/Header/HeaderSpacer
@onready var _body: VBoxContainer = $SafeMargin/Layout/Body


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_back_button.pressed.connect(_on_back_pressed)
	_refresh_title()
	_refresh_background()
	_apply_safe_area()
	resized.connect(_apply_safe_area)
	get_viewport().size_changed.connect(_apply_safe_area)


## Container that screens fill with their own content.
func get_body() -> VBoxContainer:
	return _body


func _refresh_title() -> void:
	if not is_node_ready():
		return
	_title_bar.visible = not title.is_empty() or show_back
	_title_label.visible = not title.is_empty()
	_title_label.text = title
	_back_button.visible = show_back
	# Mirror the button's width on the right so the title stays centred.
	_title_spacer.visible = show_back
	_back_button.text = tr("Back")


func _refresh_background() -> void:
	if not is_node_ready():
		return
	_background.color = BACKGROUND_COLOR
	_background_image.texture = background_texture
	_background_image.visible = background_texture != null


## theme.ts screenPad is 16 px, but on a phone the notch/gesture bar shrinks the
## usable rectangle. DisplayServer reports the safe area in physical window
## pixels while Controls live in the 360x640 canvas, so convert by the stretch
## ratio before adding the 16 px inset.
func _apply_safe_area() -> void:
	if not is_node_ready():
		return
	var left: float = SAFE_PADDING
	var top: float = SAFE_PADDING
	var right: float = SAFE_PADDING
	var bottom: float = SAFE_PADDING
	var window_size: Vector2i = DisplayServer.window_get_size()
	if window_size.x > 0 and window_size.y > 0:
		var viewport_size: Vector2 = get_viewport().get_visible_rect().size
		var scale: Vector2 = Vector2(
			viewport_size.x / float(window_size.x),
			viewport_size.y / float(window_size.y)
		)
		var safe: Rect2i = DisplayServer.get_display_safe_area()
		left += float(safe.position.x) * scale.x
		top += float(safe.position.y) * scale.y
		right += float(window_size.x - safe.end.x) * scale.x
		bottom += float(window_size.y - safe.end.y) * scale.y
	_safe_margin.add_theme_constant_override(&"margin_left", int(round(left)))
	_safe_margin.add_theme_constant_override(&"margin_top", int(round(top)))
	_safe_margin.add_theme_constant_override(&"margin_right", int(round(right)))
	_safe_margin.add_theme_constant_override(&"margin_bottom", int(round(bottom)))


func _on_back_pressed() -> void:
	back_requested.emit()
	# Resolve the autoload at runtime so this scene also loads in dev scripts
	# that do not boot the full project (e.g. the router capture harness).
	var router: Node = get_node_or_null("/root/SceneRouter")
	if router != null and router.has_method("back"):
		router.call("back")
