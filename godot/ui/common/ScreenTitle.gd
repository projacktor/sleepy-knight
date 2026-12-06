class_name ScreenTitle
extends VBoxContainer
## Gold pixel screen title flanked by two rotated diamond ornaments, ported
## from ScreenTitle in src/ui/tavernBase.tsx. An optional subtitle sits below
## in dim tan (PixelTheme.LABEL_TEXT).
##
## Localization follows the rest of the kit: set `translation_key` /
## `subtitle_key` to English msgids and the labels refresh on
## Locale.locale_changed, or set `title_text` / `subtitle_text` directly.

const COLOR_TITLE: Color = Color("efb33f")
const ORNAMENT_COLOR: Color = Color("d9a24a")
## Smallest size a title steps down to before it is trimmed.
const MIN_TITLE_FONT_SIZE: int = 14

@export var title_text: String = "":
	set(new_text):
		title_text = new_text
		if is_node_ready():
			_refresh_text()

@export var translation_key: String = "":
	set(new_key):
		translation_key = new_key
		if is_node_ready():
			_refresh_text()

@export var subtitle_text: String = "":
	set(new_text):
		subtitle_text = new_text
		if is_node_ready():
			_refresh_text()

@export var subtitle_key: String = "":
	set(new_key):
		subtitle_key = new_key
		if is_node_ready():
			_refresh_text()

@export var title_size: int = PixelTheme.TITLE_FONT_SIZE:
	set(new_size):
		title_size = new_size
		if is_node_ready():
			_refresh_text()

var _row: HBoxContainer = null
var _title_label: Label = null
var _subtitle_label: Label = null
var _locale_node: Node = null


class Ornament extends Control:
	const DIAMOND: float = 12.0
	const COLOR: Color = Color("d9a24a")

	func _init() -> void:
		custom_minimum_size = Vector2(DIAMOND, DIAMOND)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var half: float = DIAMOND * 0.5
		draw_colored_polygon(
			PackedVector2Array([
				Vector2(half, 0.0),
				Vector2(DIAMOND, half),
				Vector2(half, DIAMOND),
				Vector2(0.0, half),
			]),
			COLOR
		)


func _ready() -> void:
	KitTheme.apply(self)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override(&"separation", 8)

	_row = HBoxContainer.new()
	_row.name = "TitleRow"
	_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_row.add_theme_constant_override(&"separation", 12)
	add_child(_row)
	_row.add_child(Ornament.new())

	_title_label = Label.new()
	_title_label.name = "TitleLabel"
	_title_label.theme_type_variation = PixelTheme.TITLE_TEXT
	_title_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_title_label.add_theme_color_override(&"font_color", COLOR_TITLE)
	_title_label.add_theme_constant_override(&"letter_spacing", 2)
	_row.add_child(_title_label)
	_row.add_child(Ornament.new())

	_subtitle_label = Label.new()
	_subtitle_label.name = "SubtitleLabel"
	_subtitle_label.theme_type_variation = PixelTheme.LABEL_TEXT
	_subtitle_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_subtitle_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_subtitle_label.add_theme_color_override(&"font_color", PixelTheme.COLOR_TEXT_DIM)
	add_child(_subtitle_label)

	_locale_node = get_node_or_null("/root/Locale")
	if _locale_node != null and _locale_node.has_signal(&"locale_changed"):
		_locale_node.connect(&"locale_changed", _on_locale_changed)
	resized.connect(_fit_title)
	_title_label.minimum_size_changed.connect(_fit_title_deferred)
	_refresh_text()


func _exit_tree() -> void:
	if _locale_node != null and is_instance_valid(_locale_node):
		if _locale_node.is_connected(&"locale_changed", _on_locale_changed):
			_locale_node.disconnect(&"locale_changed", _on_locale_changed)


func _refresh_text() -> void:
	if _title_label == null:
		return
	_title_label.text = _resolve(title_text, translation_key)
	_title_label.add_theme_font_size_override(&"font_size", title_size)
	_subtitle_label.text = _resolve(subtitle_text, subtitle_key)
	_subtitle_label.visible = not _subtitle_label.text.is_empty()
	_fit_title.call_deferred()


## A title that a row sizes for it (`SIZE_EXPAND` or `SIZE_EXPAND_FILL`) yields
## to its neighbours instead of pushing them: the caption gives up its claim
## on the full text width, steps down to `MIN_TITLE_FONT_SIZE` and is trimmed
## only as a last resort, so a long Russian heading can never widen a header
## past the edge of the screen. A title that is placed by hand keeps its
## natural size.
func _fit_title() -> void:
	if _title_label == null:
		return
	var bounded: bool = (size_flags_horizontal & Control.SIZE_EXPAND) != 0
	_title_label.clip_text = bounded
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL if bounded \
		else Control.SIZE_SHRINK_BEGIN
	_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS if bounded \
		else TextServer.OVERRUN_NO_TRIMMING
	if bounded:
		TextFit.fit_width(_title_label, _title_label.size.x, title_size, MIN_TITLE_FONT_SIZE)
	else:
		_title_label.add_theme_font_size_override(&"font_size", title_size)


## A translation change alters the caption before the row has handed out new
## widths; fit once the layout has settled.
func _fit_title_deferred() -> void:
	_fit_title.call_deferred()


func _resolve(text: String, key: String) -> String:
	if not key.is_empty():
		return tr(key)
	return text


func _on_locale_changed(_locale: String) -> void:
	_refresh_text()
