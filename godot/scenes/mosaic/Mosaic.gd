class_name MosaicScreen
extends Control
## Year Mosaic screen, ported from src/screens/MosaicScreen.tsx.
##
## One `backgrounds/mosaic.png` sheet scaled to the viewport width carries the
## whole mockup; MosaicSheet overlays the live stats, night tiles and localized
## legend. Share captures the rendered sheet (cropped from the viewport) into
## `user://share/mosaic.png` — Android FileProvider exposes `files/share/` — and
## hands that path to the native share sheet. On desktop the native call is a
## silent no-op and the screen shows a status toast instead.

const BACKGROUND := Color("1b120a")
const BUTTON_SCENE := preload("res://ui/common/PixelButton.tscn")

## Kept overridable so the headless smoke test can target a sandbox folder.
var share_dir: String = "user://share"
var last_share_status: String = "idle"
var last_share_native: bool = false

var _game: Node = null
var _locale_node: Node = null
var _sheet: MosaicSheet = null
var _scroll: ScrollContainer = null
var _content: VBoxContainer = null
var _status: PanelContainer = null
var _status_label: Label = null
var _status_timer: Timer = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme = KitTheme.get_shared()
	_game = get_node_or_null("/root/GameState")
	_locale_node = get_node_or_null("/root/Locale")
	_build()
	if _game != null:
		_game.connect(&"changed", _on_state_changed)
	if _locale_node != null and _locale_node.has_signal(&"locale_changed"):
		_locale_node.connect(&"locale_changed", _on_locale_changed)
	resized.connect(_layout_content)
	_refresh()
	_layout_content()


func get_sheet() -> MosaicSheet:
	return _sheet


func get_share_path() -> String:
	return share_dir.path_join("mosaic.png")


func get_status_text() -> String:
	return _status_label.text if _status_label != null else ""


func is_status_visible() -> bool:
	return _status != null and _status.visible


## Render the sheet region and write it to `share_dir/mosaic.png`. Returns
## "saved" or "failed"; `last_share_native` records whether the device share
## sheet accepted the call (always false on desktop).
func capture_share() -> String:
	var absolute_dir: String = ProjectSettings.globalize_path(share_dir)
	var dir_error: Error = DirAccess.make_dir_recursive_absolute(absolute_dir)
	if dir_error != OK:
		last_share_status = "failed"
		return last_share_status
	var image: Image = _capture_sheet_image()
	if image == null or image.is_empty():
		last_share_status = "failed"
		return last_share_status
	var path: String = get_share_path()
	var error: Error = image.save_png(ProjectSettings.globalize_path(path))
	if error != OK:
		last_share_status = "failed"
		return last_share_status
	var sync := get_node_or_null("/root/NativeSync") as NativeSyncNode
	var bridge: Object = sync.get_bridge() if sync != null else AndroidBridge.new()
	last_share_native = bridge.share_image(path, tr("My The Sleepy Knight year mosaic"))
	last_share_status = "saved"
	_show_status(tr("Mosaic saved for sharing"))
	return last_share_status


func _capture_sheet_image() -> Image:
	if _sheet == null:
		return null
	var viewport: Viewport = get_viewport()
	if DisplayServer.get_name() != "headless" and viewport != null:
		var texture: ViewportTexture = viewport.get_texture()
		if texture != null:
			var full: Image = texture.get_image()
			if full != null and full.get_width() > 0 and full.get_height() > 0:
				var visible_size: Vector2 = viewport.get_visible_rect().size
				if visible_size.x > 0.0 and visible_size.y > 0.0:
					var scale := Vector2(
						float(full.get_width()) / visible_size.x,
						float(full.get_height()) / visible_size.y
					)
					var rect := _sheet.get_global_rect()
					var crop := Rect2i(
						Vector2i(roundi(rect.position.x * scale.x), roundi(rect.position.y * scale.y)),
						Vector2i(roundi(rect.size.x * scale.x), roundi(rect.size.y * scale.y))
					)
					var bounds := Rect2i(Vector2i.ZERO, full.get_size())
					crop = crop.intersection(bounds)
					if crop.size.x > 0 and crop.size.y > 0:
						return full.get_region(crop)
	# Headless (dummy renderer) cannot read the frame; keep the export path
	# working with a correctly sized backdrop so callers still get a file.
	var fallback := Image.create(
		maxi(roundi(_sheet.size.x), 1), maxi(roundi(_sheet.size.y), 1),
		false, Image.FORMAT_RGBA8
	)
	fallback.fill(BACKGROUND)
	return fallback


func _build() -> void:
	var background := ColorRect.new()
	background.name = "Background"
	background.color = BACKGROUND
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# Touch drag must keep working, but the scrollbar itself is ugly over the
	# painted frame — same treatment as the other scrollable screens.
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_scroll)

	_content = VBoxContainer.new()
	_content.name = "Content"
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override(&"separation", 16)
	_scroll.add_child(_content)

	var top_pad := Control.new()
	top_pad.name = "TopPad"
	top_pad.custom_minimum_size = Vector2(0.0, 24.0)
	top_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.add_child(top_pad)

	_sheet = MosaicSheet.new()
	_sheet.name = "MosaicSheet"
	_sheet.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sheet.share_pressed.connect(capture_share)
	_content.add_child(_sheet)

	var back := BUTTON_SCENE.instantiate() as PixelButton
	back.name = "BackButton"
	back.translation_key = "Back"
	back.tone = "wood"
	back.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	back.pressed.connect(_on_back_pressed)
	_content.add_child(back)

	var bottom_pad := Control.new()
	bottom_pad.name = "BottomPad"
	bottom_pad.custom_minimum_size = Vector2(0.0, 24.0)
	bottom_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.add_child(bottom_pad)

	_status = PanelContainer.new()
	_status.name = "StatusToast"
	_status.visible = false
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color("2c2016")
	style.border_color = Color("d9a24a")
	style.set_border_width_all(2)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	_status.add_theme_stylebox_override(&"panel", style)
	add_child(_status)
	_status_label = Label.new()
	_status_label.name = "StatusLabel"
	_status_label.theme_type_variation = PixelTheme.LABEL_TEXT
	_status_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.add_theme_color_override(&"font_color", PixelTheme.COLOR_TEXT)
	_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.add_child(_status_label)

	_status_timer = Timer.new()
	_status_timer.name = "StatusTimer"
	_status_timer.one_shot = true
	_status_timer.wait_time = 3.0
	_status_timer.timeout.connect(func() -> void: _status.visible = false)
	add_child(_status_timer)


func _refresh() -> void:
	if _sheet == null:
		return
	var level: int = 0
	var streak: int = 0
	var nights: Array = []
	if _game != null:
		var game: Dictionary = _game.state.game
		var hero: Variant = game.get("hero")
		if hero != null:
			level = int((hero as Dictionary).get("level", 0))
		streak = int(game.get("perfectWeekStreak", 0))
		nights = game.get("nights", []) as Array
	var perfect_count: int = 0
	for night: Variant in nights:
		if String((night as Dictionary).get("outcome", "")) == "PERFECT":
			perfect_count += 1
	var perfect_pct: int = 0
	if not nights.is_empty():
		perfect_pct = roundi(100.0 * float(perfect_count) / float(nights.size()))
	var colors := PackedStringArray()
	for night: Variant in nights:
		colors.append(String((night as Dictionary).get("pixel", "BLACK")))
	_sheet.set_data(level, streak, perfect_pct, colors)


func _show_status(text: String) -> void:
	_status_label.text = text
	_status.visible = true
	_status_timer.start()
	_layout_content()


func _layout_content() -> void:
	if _sheet == null:
		return
	var width: float = maxf(size.x, 1.0)
	_sheet.custom_minimum_size = Vector2(width, roundf(width * (MosaicSheet.SRC_H / MosaicSheet.SRC_W)))
	if _status.visible:
		var toast_width: float = minf(320.0, size.x - 32.0)
		_status.size = Vector2(toast_width, 0.0)
		_status.position = Vector2(
			roundf((size.x - toast_width) * 0.5), roundf(size.y - 88.0)
		)


func _on_state_changed() -> void:
	_refresh()


func _on_locale_changed(_locale: String) -> void:
	_refresh()


func _on_back_pressed() -> void:
	var router: Node = get_node_or_null("/root/SceneRouter")
	if router == null:
		return
	if router.call(&"can_go_back"):
		router.call(&"back")
	elif router.has_method(&"dismiss_to"):
		router.call(&"dismiss_to", Routes.scene_path(Routes.START_HOME))
