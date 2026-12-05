class_name DemoPanel
extends Control
## Floating booth panel, ported from src/systems/DemoPanel.tsx. Mounted once by
## the systems layer; visible only while `GameState.state.game.demoMode` is
## true, so judges see the real morning/death flow and normal play never shows
## it. [PERFECT]/[BAD]/[DEATH] run scripted nights through GameState and route
## into the real scenes; [RESET] restores the pre-demo snapshot and returns
## home with `replace=true`. The panel sits 24 px above the bottom edge.

const BUTTON_SCENE: PackedScene = preload("res://ui/common/PixelButton.tscn")
const BOTTOM_OFFSET: int = 24
const SIDE_OFFSET: int = 16

var _game_state: Node = null
var _panel: PanelContainer = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	_game_state = get_node_or_null("/root/GameState")
	if _game_state != null:
		_game_state.connect(&"changed", _refresh_visibility)
	_refresh_visibility()


## Show/hide from the current GameState snapshot. Also connected to
## GameState.changed so a demo-mode toggle updates the panel immediately.
func _refresh_visibility() -> void:
	var demo: bool = false
	if _game_state != null:
		var state_value: Variant = _game_state.get("state")
		if state_value is Dictionary:
			var state: Dictionary = state_value
			var game_value: Variant = state.get("game", {})
			if game_value is Dictionary:
				var game: Dictionary = game_value
				demo = bool(game.get("demoMode", false))
	visible = demo


func _build() -> void:
	var margin := MarginContainer.new()
	margin.name = "Margin"
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override(&"margin_left", SIDE_OFFSET)
	margin.add_theme_constant_override(&"margin_right", SIDE_OFFSET)
	margin.add_theme_constant_override(&"margin_bottom", BOTTOM_OFFSET)
	add_child(margin)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.alignment = BoxContainer.ALIGNMENT_END
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(column)

	var row := HBoxContainer.new()
	row.name = "Row"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(row)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.add_theme_stylebox_override(&"panel", _panel_style())
	row.add_child(_panel)

	var content := VBoxContainer.new()
	content.name = "Content"
	content.add_theme_constant_override(&"separation", 6)
	_panel.add_child(content)

	var caption := Label.new()
	caption.name = "Caption"
	caption.theme_type_variation = PixelTheme.LABEL_TEXT
	caption.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	caption.add_theme_color_override(&"font_color", PixelTheme.COLOR_HEART_FULL)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.text = "DEMO"
	content.add_child(caption)

	var buttons := HBoxContainer.new()
	buttons.name = "Buttons"
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override(&"separation", 6)
	content.add_child(buttons)
	_add_button(buttons, "PERFECT", _on_perfect)
	_add_button(buttons, "BAD", _on_bad)
	_add_button(buttons, "DEATH", _on_death)
	_add_button(buttons, "RESET", _on_reset)


func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = PixelTheme.COLOR_PANEL
	style.border_color = PixelTheme.COLOR_OUTLINE
	style.set_border_width_all(2)
	style.set_corner_radius_all(PixelTheme.BORDER_RADIUS)
	style.content_margin_left = 8.0
	style.content_margin_right = 8.0
	style.content_margin_top = 6.0
	style.content_margin_bottom = 8.0
	return style


func _add_button(parent: HBoxContainer, text: String, handler: Callable) -> void:
	var button: PixelButton = BUTTON_SCENE.instantiate() as PixelButton
	button.name = "Demo%s" % text.capitalize()
	button.label_text = text
	button.compact = true
	button.pressed.connect(handler)
	parent.add_child(button)


func _on_perfect() -> void:
	_run_night("perfect")


func _on_bad() -> void:
	_run_night("bad")


func _on_death() -> void:
	_run_night("death")


func _on_reset() -> void:
	if _game_state != null:
		_game_state.call("reset_demo")
	_route(Routes.START_HOME, true)


func _run_night(kind: String) -> void:
	if _game_state == null:
		return
	var ran: bool = bool(_game_state.call("run_demo_night", kind))
	if not ran:
		return
	var hp: int = int(_game_state.get("hp"))
	var target: StringName = Routes.DEATH if hp == 0 else Routes.MORNING
	_route(target)


func _route(route: StringName, replace: bool = false) -> void:
	var router: Node = get_node_or_null("/root/SceneRouter")
	if router == null or not router.has_method("go_to"):
		return
	var path: String = Routes.scene_path(route)
	if path.is_empty():
		return
	router.call("go_to", path, {}, replace)
