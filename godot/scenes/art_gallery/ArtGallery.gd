class_name ArtGalleryScreen
extends Control
## QA art wall, ported from src/screens/ArtGalleryScreen.tsx.
##
## Reads `res://assets/manifest.json` (written by tools/godot_export) and lays
## out every generated sprite, the 1-bit e-ink set on paper backing, scenes /
## backgrounds, icons and the audio catalogue. This is a debug screen, not a
## gameplay route; missing manifest entries are counted instead of crashing.

const BACKGROUND := Color("221812")
const MANIFEST_PATH := "res://assets/manifest.json"
const AUDIO_DIR := "res://audio"
const PANEL_SCENE := preload("res://ui/common/PixelPanel.tscn")
const BUTTON_SCENE := preload("res://ui/common/PixelButton.tscn")
const TITLE_SCENE := preload("res://ui/common/ScreenTitle.tscn")

const SECTIONS: Array[Dictionary] = [
	{"key": "sprites", "heading": "Sprites", "paper": false},
	{"key": "sprites_1bit", "heading": "Sprites 1-bit (e-ink)", "paper": true},
	{"key": "backgrounds", "heading": "Scenes / Backgrounds", "paper": false},
	{"key": "icons", "heading": "Icons", "paper": false},
]

const PREVIEW_MAX := 176.0
const CONTENT_PADDING := 16.0

var _locale_node: Node = null
var _content: VBoxContainer = null
var _body_label: Label = null
var _headings: PackedStringArray = PackedStringArray()
var _row_count: int = 0
var _audio_rows: PackedStringArray = PackedStringArray()
var _errors: PackedStringArray = PackedStringArray()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme = KitTheme.get_shared()
	_locale_node = get_node_or_null("/root/Locale")
	if _locale_node != null and _locale_node.has_signal(&"locale_changed"):
		_locale_node.connect(&"locale_changed", _on_locale_changed)
	_build()
	_rebuild()


func get_section_headings() -> PackedStringArray:
	return _headings.duplicate()


func get_row_count() -> int:
	return _row_count


func get_audio_rows() -> PackedStringArray:
	return _audio_rows.duplicate()


func get_error_count() -> int:
	return _errors.size()


func get_error_texts() -> PackedStringArray:
	return _errors.duplicate()


func _build() -> void:
	var background := ColorRect.new()
	background.name = "Background"
	background.color = BACKGROUND
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(scroll)

	var margin := MarginContainer.new()
	margin.name = "SafeMargin"
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override(&"margin_left", int(CONTENT_PADDING))
	margin.add_theme_constant_override(&"margin_top", int(CONTENT_PADDING))
	margin.add_theme_constant_override(&"margin_right", int(CONTENT_PADDING))
	margin.add_theme_constant_override(&"margin_bottom", int(CONTENT_PADDING))
	scroll.add_child(margin)

	_content = VBoxContainer.new()
	_content.name = "Content"
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override(&"separation", 12)
	margin.add_child(_content)

	var title := TITLE_SCENE.instantiate() as ScreenTitle
	title.name = "Title"
	title.translation_key = "Art Gallery"
	title.title_size = 20
	_content.add_child(title)

	_body_label = _make_label("", PixelTheme.COLOR_TEXT_DIM, PixelTheme.LABEL_TEXT)
	_body_label.name = "Body"
	_body_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_body_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_content.add_child(_body_label)


func _rebuild() -> void:
	_headings = PackedStringArray()
	_audio_rows = PackedStringArray()
	_errors = PackedStringArray()
	_row_count = 0
	for child: Node in _content.get_children():
		if child.name == "Title" or child.name == "Body":
			continue
		_content.remove_child(child)
		child.queue_free()
	_body_label.text = tr("QA wall: every pipeline asset, straight from assets/manifest.ts.")
	var manifest: Dictionary = _read_manifest()
	for section: Dictionary in SECTIONS:
		var key := String(section.key)
		var heading := String(section.heading)
		_headings.append(heading)
		var panel := _new_section_panel(key)
		var entries: Dictionary = manifest.get(key, {}) as Dictionary
		for name: Variant in entries.keys():
			var entry: Dictionary = entries[name] as Dictionary
			_add_asset_row(panel, String(name), entry, bool(section.paper))
			_row_count += 1
		if entries.is_empty():
			var empty := _make_label("(empty)", PixelTheme.COLOR_TEXT_DIM, PixelTheme.LABEL_TEXT)
			panel.get_content_box().add_child(empty)
	var audio_panel := _new_section_panel("audio")
	_add_audio_rows(audio_panel)

	var back := BUTTON_SCENE.instantiate() as PixelButton
	back.name = "BackButton"
	back.translation_key = "Back"
	back.tone = "wood"
	back.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	back.pressed.connect(_on_back_pressed)
	_content.add_child(back)


func _read_manifest() -> Dictionary:
	if not FileAccess.file_exists(MANIFEST_PATH):
		_errors.append("missing %s" % MANIFEST_PATH)
		return {}
	var text: String = FileAccess.get_file_as_string(MANIFEST_PATH)
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		return parsed as Dictionary
	_errors.append("unreadable %s" % MANIFEST_PATH)
	return {}


func _new_section_panel(section_key: String) -> PixelPanel:
	var panel := PANEL_SCENE.instantiate() as PixelPanel
	panel.name = "Section_%s" % section_key
	panel.variant = "wood"
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# PixelPanel resolves @onready Content/Box only once it enters the tree, so
	# add the panel before filling its content box.
	_content.add_child(panel)
	var heading := _make_label(
		section_key.to_upper(), PixelTheme.COLOR_GOLD, PixelTheme.LABEL_TEXT
	)
	heading.name = "Heading"
	panel.get_content_box().add_child(heading)
	return panel


func _add_asset_row(panel: PixelPanel, asset_name: String, entry: Dictionary, paper: bool) -> void:
	var width: float = float(entry.get("width", 64))
	var height: float = float(entry.get("height", 64))
	if width <= 0.0 or height <= 0.0:
		width = float(entry.get("frameWidth", 64)) * float(entry.get("frames", 1))
		height = float(entry.get("frameHeight", 64))
	var scale: float = minf(PREVIEW_MAX / maxf(width, 1.0), PREVIEW_MAX / maxf(height, 1.0))
	var texture_path: String = "res://assets/%s" % String(entry.get("texture", ""))
	if texture_path == "res://assets/":
		_errors.append("%s has no texture" % asset_name)
		return
	var texture := load(texture_path) as Texture2D
	if texture == null:
		_errors.append("missing %s" % texture_path)
		return

	var row := HBoxContainer.new()
	row.name = "Asset_%s" % asset_name
	row.add_theme_constant_override(&"separation", 10)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.get_content_box().add_child(row)

	var padding: float = 4.0 if paper else 0.0
	var preview_size := Vector2(
		maxf(roundf(width * scale), 1.0) + padding * 2.0,
		maxf(roundf(height * scale), 1.0) + padding * 2.0
	)
	var preview := Control.new()
	preview.name = "Preview"
	preview.custom_minimum_size = preview_size
	preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(preview)

	var holder: Control = preview
	if paper:
		var backing := PanelContainer.new()
		backing.name = "PaperBacking"
		backing.custom_minimum_size = preview_size
		backing.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var style := StyleBoxFlat.new()
		style.bg_color = Color("f2e7d5")
		style.content_margin_left = 4
		style.content_margin_right = 4
		style.content_margin_top = 4
		style.content_margin_bottom = 4
		backing.add_theme_stylebox_override(&"panel", style)
		preview.add_child(backing)
		backing.set_anchors_preset(Control.PRESET_FULL_RECT)
		holder = backing

	var image := TextureRect.new()
	image.name = "Texture"
	image.texture = texture
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	image.custom_minimum_size = Vector2(
		maxf(roundf(width * scale), 1.0), maxf(roundf(height * scale), 1.0)
	)
	image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(image)

	var info := VBoxContainer.new()
	info.name = "Info"
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override(&"separation", 2)
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(info)

	var name_label := _make_label(asset_name, PixelTheme.COLOR_TEXT, PixelTheme.LABEL_TEXT)
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.add_child(name_label)

	var frames: int = int(entry.get("frames", 1))
	var frame_width: float = float(entry.get("frameWidth", width))
	var frame_height: float = float(entry.get("frameHeight", height))
	var meta_text := "%dx%d" % [roundi(width), roundi(height)]
	if frames > 1:
		meta_text = "%dx%d · %df" % [roundi(frame_width), roundi(frame_height), frames]
	var meta := _make_label(meta_text, PixelTheme.COLOR_TEXT_DIM, PixelTheme.LABEL_TEXT)
	info.add_child(meta)


func _add_audio_rows(panel: PixelPanel) -> void:
	var heading := _make_label("AUDIO", PixelTheme.COLOR_GOLD, PixelTheme.LABEL_TEXT)
	heading.name = "Heading"
	panel.get_content_box().add_child(heading)
	var directory := DirAccess.open(AUDIO_DIR)
	if directory == null:
		_errors.append("cannot open %s" % AUDIO_DIR)
		return
	var files: PackedStringArray = directory.get_files()
	files.sort()
	for file_name: Variant in files:
		var name := String(file_name)
		if not (name.ends_with(".mp3") or name.ends_with(".wav")):
			continue
		var stream := load("%s/%s" % [AUDIO_DIR, name]) as AudioStream
		var seconds: float = stream.get_length() if stream != null else 0.0
		var loop: bool = name.begins_with("music_")
		var line := "%s · %.1fs%s" % [name, seconds, " · loop" if loop else ""]
		_audio_rows.append(line)
		var label := _make_label(line, PixelTheme.COLOR_TEXT, PixelTheme.LABEL_TEXT)
		panel.get_content_box().add_child(label)


func _make_label(text: String, color: Color, variation: StringName) -> Label:
	var label := Label.new()
	label.text = text
	label.theme_type_variation = variation
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_color_override(&"font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _on_locale_changed(_locale: String) -> void:
	_body_label.text = tr("QA wall: every pipeline asset, straight from assets/manifest.ts.")


func _on_back_pressed() -> void:
	var router: Node = get_node_or_null("/root/SceneRouter")
	if router == null:
		return
	if router.call(&"can_go_back"):
		router.call(&"back")
	elif router.has_method(&"dismiss_to"):
		router.call(&"dismiss_to", Routes.scene_path(Routes.START_HOME))
