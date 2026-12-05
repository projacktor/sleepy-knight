class_name InventoryScreen
extends Control
## Bag / inventory screen, ported from src/screens/InventoryScreen.tsx,
## BagParts.tsx and bagMeta.ts.
##
## The baked `bag/title.png` and `bag/button_close.png` sprites contain English
## words, so this screen never draws them: the title is a ScreenTitle and the
## bottom action is a PixelButton, both driven by godot/i18n/*.po. The
## text-free `bag/panel_consumables.png` frame keeps its live ribbon title and
## scrollable rows exactly where the React layout measured them.

const BACKGROUND := Color("150d08")
const PANEL_TEXTURE := preload("res://assets/ui/bag/panel_consumables.png")
const SLOT_FRAME_TEXTURE := preload("res://assets/ui/bag/slot_frame.png")
const SLOT_EMPTY_TEXTURE := preload("res://assets/ui/bag/slot_empty.png")
const PANEL_SCENE := preload("res://ui/common/PixelPanel.tscn")
const BUTTON_SCENE := preload("res://ui/common/PixelButton.tscn")
const TITLE_SCENE := preload("res://ui/common/ScreenTitle.tscn")

const PANEL_ASPECT := 1540.0 / 1920.0
const SLOT_ASPECT := 870.0 / 840.0
const RIBBON_TOP := 0.015
const RIBBON_HEIGHT := 0.125
const BOX_LEFT := 0.046
const BOX_RIGHT := 0.95
const BOX_TOP := 0.154
const BOX_BOTTOM := 0.962
const ROW_HEIGHT := 54.0
const CONTENT_PADDING := 16.0

const SECTIONS: Array[Dictionary] = [
	{"key": "armor", "label": "Armor"},
	{"key": "utilities", "label": "Utilities"},
	{"key": "charm", "label": "Charm"},
]

const CHARM_EMOJI := {
	"cosmetic_ember": "🔥",
	"cosmetic_hat": "🎩",
	"cosmetic_aura": "✨",
	"cosmetic_pet": "🐾",
	"cosmetic_frame": "🖼️",
	"cosmetic_gold": "👑",
}

## null selects the "all items / consumables" view; a String is a slot section.
var section: Variant = null

var _game: Node = null
var _locale_node: Node = null
var _layout: VBoxContainer = null
var _title: ScreenTitle = null
var _slots_row: HBoxContainer = null
var _slot_views: Dictionary = {} # section key -> Dictionary of nodes
var _panel: Control = null
var _ribbon_label: Label = null
var _panel_rows: Control = null
var _scroll: ScrollContainer = null
var _rows: VBoxContainer = null
var _empty_label: Label = null
var _back_button: PixelButton = null
var _toast: PanelContainer = null
var _toast_label: Label = null
var _toast_timer: Timer = null
var _items: Array[Dictionary] = []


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


## Current filter: null (all items) or "armor" / "utilities" / "charm".
func get_section() -> Variant:
	return section


## Toggle the category filter, mirroring the slot tap in the React screen.
func toggle_section(key: String) -> void:
	if key != "armor" and key != "utilities" and key != "charm":
		return
	section = null if section == key else key
	_refresh()


func get_ribbon_text() -> String:
	return _ribbon_label.text if _ribbon_label != null else ""


func get_item_row_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	for item: Dictionary in _items:
		ids.append(String(item.id))
	return ids


func get_slot_text(key: String) -> String:
	if not _slot_views.has(key):
		return ""
	var view: Dictionary = _slot_views[key]
	var label: Label = view.name_label
	return label.text


func get_toast_text() -> String:
	return _toast_label.text if _toast_label != null else ""


func is_toast_visible() -> bool:
	return _toast != null and _toast.visible


## Perform the row action for an item id (the same path a row tap takes).
func press_item(id: String) -> bool:
	for item: Dictionary in _items:
		if String(item.id) == id:
			_activate_item(item)
			return true
	return false


func _build() -> void:
	var background := ColorRect.new()
	background.name = "Background"
	background.color = BACKGROUND
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	var margin := MarginContainer.new()
	margin.name = "SafeMargin"
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override(&"margin_left", int(CONTENT_PADDING))
	margin.add_theme_constant_override(&"margin_top", int(CONTENT_PADDING))
	margin.add_theme_constant_override(&"margin_right", int(CONTENT_PADDING))
	margin.add_theme_constant_override(&"margin_bottom", int(CONTENT_PADDING))
	add_child(margin)

	_layout = VBoxContainer.new()
	_layout.name = "Layout"
	_layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layout.add_theme_constant_override(&"separation", 8)
	margin.add_child(_layout)

	_title = TITLE_SCENE.instantiate() as ScreenTitle
	_title.name = "Title"
	_title.translation_key = "Bag"
	_layout.add_child(_title)

	_slots_row = HBoxContainer.new()
	_slots_row.name = "Slots"
	_slots_row.add_theme_constant_override(&"separation", 8)
	_layout.add_child(_slots_row)
	for spec: Dictionary in SECTIONS:
		_add_slot_column(String(spec.key), String(spec.label))

	_panel = Control.new()
	_panel.name = "ItemsPanel"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layout.add_child(_panel)
	var panel_texture := TextureRect.new()
	panel_texture.name = "PanelTexture"
	panel_texture.texture = PANEL_TEXTURE
	panel_texture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	panel_texture.stretch_mode = TextureRect.STRETCH_SCALE
	panel_texture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel_texture.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.add_child(panel_texture)

	_ribbon_label = _make_label("", PixelTheme.COLOR_GOLD, PixelTheme.BODY_TEXT)
	_ribbon_label.name = "RibbonTitle"
	_ribbon_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ribbon_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_ribbon_label.add_theme_font_size_override(&"font_size", 13)
	_ribbon_label.add_theme_constant_override(&"letter_spacing", 3)
	_panel.add_child(_ribbon_label)

	_panel_rows = Control.new()
	_panel_rows.name = "RowsBox"
	_panel_rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_panel_rows)

	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel_rows.add_child(_scroll)

	_rows = VBoxContainer.new()
	_rows.name = "Rows"
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows.add_theme_constant_override(&"separation", 0)
	_scroll.add_child(_rows)

	_empty_label = _make_label("", PixelTheme.COLOR_TEXT_DIM, PixelTheme.LABEL_TEXT)
	_empty_label.name = "EmptyLabel"
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.set_anchors_preset(Control.PRESET_FULL_RECT)
	_empty_label.offset_left = 12
	_empty_label.offset_top = 24
	_empty_label.offset_right = -12
	_empty_label.offset_bottom = -12
	_panel_rows.add_child(_empty_label)

	var spacer := Control.new()
	spacer.name = "Spacer"
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layout.add_child(spacer)

	_back_button = BUTTON_SCENE.instantiate() as PixelButton
	_back_button.name = "BackButton"
	_back_button.translation_key = "Back"
	_back_button.tone = "wood"
	_back_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_back_button.pressed.connect(_on_back_pressed)
	_layout.add_child(_back_button)

	_toast = PanelContainer.new()
	_toast.name = "Toast"
	_toast.visible = false
	_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color("2c2016")
	style.border_color = Color("d9a24a")
	style.set_border_width_all(2)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	_toast.add_theme_stylebox_override(&"panel", style)
	add_child(_toast)
	_toast_label = _make_label("", PixelTheme.COLOR_TEXT, PixelTheme.LABEL_TEXT)
	_toast_label.name = "ToastLabel"
	_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_toast.add_child(_toast_label)

	_toast_timer = Timer.new()
	_toast_timer.name = "ToastTimer"
	_toast_timer.one_shot = true
	_toast_timer.wait_time = 3.0
	_toast_timer.timeout.connect(_hide_toast)
	add_child(_toast_timer)


func _add_slot_column(key: String, _label: String) -> void:
	var column := VBoxContainer.new()
	column.name = "Slot_%s" % key
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override(&"separation", 4)
	_slots_row.add_child(column)

	var label := _make_label("", PixelTheme.COLOR_GOLD, PixelTheme.LABEL_TEXT)
	label.name = "SlotLabel"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override(&"font_size", 9)
	label.add_theme_constant_override(&"letter_spacing", 2)
	column.add_child(label)

	var underline := ColorRect.new()
	underline.name = "Underline"
	underline.color = PixelTheme.COLOR_GOLD
	underline.visible = false
	underline.custom_minimum_size = Vector2(0.0, 2.0)
	column.add_child(underline)

	var frame := Control.new()
	frame.name = "SlotFrame"
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(frame)
	var texture := TextureRect.new()
	texture.name = "SlotTexture"
	texture.texture = SLOT_EMPTY_TEXTURE
	texture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	texture.stretch_mode = TextureRect.STRETCH_SCALE
	texture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.add_child(texture)

	var icon_layer := CenterContainer.new()
	icon_layer.name = "IconLayer"
	icon_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.add_child(icon_layer)

	var hit := Button.new()
	hit.name = "HitArea"
	hit.flat = true
	hit.focus_mode = Control.FOCUS_NONE
	hit.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	hit.set_anchors_preset(Control.PRESET_FULL_RECT)
	hit.add_theme_stylebox_override(&"normal", StyleBoxEmpty.new())
	hit.add_theme_stylebox_override(&"hover", StyleBoxEmpty.new())
	hit.add_theme_stylebox_override(&"pressed", StyleBoxEmpty.new())
	hit.add_theme_stylebox_override(&"focus", StyleBoxEmpty.new())
	hit.pressed.connect(toggle_section.bind(key))
	frame.add_child(hit)

	# Multi-word item names ("Adventurer Hat" → "Шляпа авантюриста") must wrap
	# inside the third of the screen instead of clipping on both sides. Reserve
	# two line heights so the second line is never cut by the column.
	var name_label := _make_label(" ", PixelTheme.COLOR_GOLD, PixelTheme.LABEL_TEXT)
	name_label.name = "SlotValue"
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.clip_text = false
	name_label.custom_minimum_size = Vector2(0.0, 28.0)
	name_label.add_theme_font_size_override(&"font_size", 9)
	column.add_child(name_label)

	_slot_views[key] = {
		"label": label,
		"underline": underline,
		"frame": frame,
		"texture": texture,
		"icon_layer": icon_layer,
		"name_label": name_label,
		"column": column,
	}


func _refresh() -> void:
	_refresh_slots()
	_refresh_items()
	_ribbon_label.text = _section_title()


func _refresh_slots() -> void:
	var equipped: Dictionary = _equipped()
	for spec: Dictionary in SECTIONS:
		var key := String(spec.key)
		var view: Dictionary = _slot_views[key]
		var label: Label = view.label
		var active: bool = section != null and String(section) == key
		label.text = tr(String(spec.label)).to_upper()
		label.add_theme_color_override(
			&"font_color",
			PixelTheme.COLOR_GOLD if active else PixelTheme.COLOR_TEXT_DIM
		)
		label.modulate.a = 1.0 if active else 0.7
		view.underline.visible = active

		var texture_rect: TextureRect = view.texture
		var icon_layer: CenterContainer = view.icon_layer
		for child: Node in icon_layer.get_children():
			icon_layer.remove_child(child)
			child.queue_free()
		var equipped_id: Variant = equipped.get(key, null)
		if equipped_id == null:
			texture_rect.texture = SLOT_EMPTY_TEXTURE
			view.name_label.text = " "
			continue
		texture_rect.texture = SLOT_FRAME_TEXTURE
		var id := String(equipped_id)
		view.name_label.text = ArtifactsMeta.display_name(StringName(id))
		var icon_path: String = ArtifactsMeta.icon_path(StringName(id))
		if not icon_path.is_empty():
			var icon := TextureRect.new()
			icon.name = "SlotIcon"
			icon.texture = load(icon_path) as Texture2D
			icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			icon.custom_minimum_size = Vector2(44.0, 44.0)
			icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
			icon_layer.add_child(icon)
		else:
			var emoji := _make_label(_charm_emoji(id), PixelTheme.COLOR_TEXT, PixelTheme.BODY_TEXT)
			emoji.name = "SlotEmoji"
			emoji.add_theme_font_size_override(&"font_size", 28)
			icon_layer.add_child(emoji)


func _refresh_items() -> void:
	_items = _build_items()
	for child: Node in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	for index: int in range(_items.size()):
		_add_row(_items[index], index)
	_empty_label.text = tr("Nothing yet. Win chests with Perfect Weeks.")
	_empty_label.visible = _items.is_empty()
	_scroll.visible = not _items.is_empty()


func _add_row(item: Dictionary, index: int) -> void:
	var button := Button.new()
	button.name = "Item_%s" % String(item.id)
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.custom_minimum_size = Vector2(0.0, ROW_HEIGHT)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_theme_stylebox_override(&"normal", StyleBoxEmpty.new())
	button.add_theme_stylebox_override(&"hover", StyleBoxEmpty.new())
	button.add_theme_stylebox_override(&"pressed", StyleBoxEmpty.new())
	button.add_theme_stylebox_override(&"focus", StyleBoxEmpty.new())
	button.set_meta("item_id", String(item.id))
	button.set_meta("equipped", bool(item.equipped))
	button.pressed.connect(_activate_item.bind(item))
	_rows.add_child(button)

	if index > 0:
		var divider := ColorRect.new()
		divider.name = "Divider"
		divider.color = Color("1e1006")
		divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
		divider.set_anchors_preset(Control.PRESET_TOP_WIDE)
		divider.offset_bottom = 2.0
		button.add_child(divider)

	var row := HBoxContainer.new()
	row.name = "Row"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 12.0
	row.offset_right = -12.0
	row.offset_top = 2.0
	row.offset_bottom = -2.0
	row.add_theme_constant_override(&"separation", 8)
	button.add_child(row)

	var icon_box := CenterContainer.new()
	icon_box.name = "IconBox"
	icon_box.custom_minimum_size = Vector2(44.0, 0.0)
	icon_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon_box)
	var icon_path: String = ArtifactsMeta.icon_path(StringName(String(item.id)))
	if not icon_path.is_empty():
		var icon := TextureRect.new()
		icon.name = "Icon"
		icon.texture = load(icon_path) as Texture2D
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.custom_minimum_size = Vector2(40.0, 40.0)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon_box.add_child(icon)
	else:
		var emoji := _make_label(_charm_emoji(String(item.id)), PixelTheme.COLOR_TEXT, PixelTheme.BODY_TEXT)
		emoji.add_theme_font_size_override(&"font_size", 24)
		icon_box.add_child(emoji)

	var name_label := _make_label(
		String(item.name).to_upper(), Color("e8d5a0"), PixelTheme.BODY_TEXT
	)
	name_label.name = "ItemName"
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.clip_text = true
	name_label.add_theme_font_size_override(&"font_size", 11)
	row.add_child(name_label)

	if bool(item.equipped):
		var badge := _make_label(
			tr("Equipped").to_upper(), PixelTheme.COLOR_GOLD, PixelTheme.LABEL_TEXT
		)
		badge.name = "EquippedBadge"
		badge.add_theme_font_size_override(&"font_size", 8)
		row.add_child(badge)

	if int(item.count) > 1:
		var count := _make_label(
			"x%d" % int(item.count), Color("e8d5a0"), PixelTheme.BODY_TEXT
		)
		count.name = "CountLabel"
		count.add_theme_font_size_override(&"font_size", 11)
		row.add_child(count)


func _build_items() -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	if _game == null:
		return items
	var game: Dictionary = _game.state.game
	var equipped: Dictionary = game.get("equipped", {})
	var counts: Dictionary = ArtifactsMeta.count_items(game.get("artifacts", []))
	for raw_id: Variant in counts.keys():
		var id := StringName(str(raw_id))
		var meta: Dictionary = ArtifactsMeta.item_meta(id)
		if meta.is_empty():
			continue
		var slot := String(meta.get("slot", ""))
		var equipped_id: Variant = equipped.get(slot, null)
		var is_equipped: bool = (
			not slot.is_empty() and equipped_id != null and String(equipped_id) == String(id)
		)
		if section != null and (String(section) == "charm"
				or String(meta.get("section", "")) != String(section)):
			continue
		items.append({
			"id": String(id),
			"name": ArtifactsMeta.display_name(id),
			"count": int(counts[raw_id]),
			"equipped": is_equipped,
			"kind": String(meta.get("kind", "")),
			"slot": slot,
		})
	if section == null or String(section) == "charm":
		for raw_id: Variant in game.get("cosmetics", []):
			var id := String(raw_id)
			var charm: Variant = equipped.get("charm", null)
			var is_equipped: bool = charm != null and String(charm) == id
			items.append({
				"id": id,
				"name": ArtifactsMeta.display_name(StringName(id)),
				"count": 1,
				"equipped": is_equipped,
				"kind": "cosmetic",
				"slot": "",
			})
	return items


func _activate_item(item: Dictionary) -> void:
	if _game == null:
		return
	var id := String(item.id)
	var kind := String(item.kind)
	var slot := String(item.slot)
	if kind == "consumable":
		_press_consumable(id)
	elif bool(item.equipped):
		_game.call(&"unequip", "charm" if kind == "cosmetic" else slot)
	elif kind == "cosmetic":
		_game.call(&"equip_cosmetic", id)
	else:
		_game.call(&"equip", slot, id)


func _press_consumable(id: String) -> void:
	match id:
		"hourglass":
			var ok: bool = bool(_game.call(&"use_hourglass", _today_iso()))
			_show_toast(tr("Night upgraded to GOOD!") if ok
				else tr("No recent rough night to rewrite."))
		"lucky_coin":
			_show_toast(tr("Lucky Coin will bless your next chest automatically."))
		"phoenix_feather":
			_show_toast(tr("The feather awakens only when the hero falls."))


func _show_toast(text: String) -> void:
	_toast_label.text = text
	_toast.visible = true
	_toast_timer.start()
	_layout_content()


func _hide_toast() -> void:
	_toast.visible = false


func _section_title() -> String:
	if section == null:
		return tr("Items").to_upper()
	for spec: Dictionary in SECTIONS:
		if String(spec.key) == String(section):
			return tr(String(spec.label)).to_upper()
	return tr("Items").to_upper()


func _equipped() -> Dictionary:
	if _game == null:
		return {}
	return _game.state.game.get("equipped", {}) as Dictionary


func _today_iso() -> String:
	return Time.get_date_string_from_unix_time(floori(Time.get_unix_time_from_system()))


func _charm_emoji(id: String) -> String:
	return String(CHARM_EMOJI.get(id, "💎"))


func _make_label(text: String, color: Color, variation: StringName) -> Label:
	var label := Label.new()
	label.text = text
	label.theme_type_variation = variation
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_color_override(&"font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _layout_content() -> void:
	if _layout == null:
		return
	var width: float = maxf(size.x - CONTENT_PADDING * 2.0, 1.0)
	var slot_width: float = maxf((width - 16.0) / 3.0, 1.0)
	for key: String in _slot_views.keys():
		var view: Dictionary = _slot_views[key]
		var frame: Control = view.frame
		frame.custom_minimum_size = Vector2(0.0, roundf(slot_width * SLOT_ASPECT))
	var panel_height: float = roundf(width * PANEL_ASPECT)
	_panel.custom_minimum_size = Vector2(width, panel_height)
	_ribbon_label.position = Vector2(0.0, panel_height * RIBBON_TOP)
	_ribbon_label.size = Vector2(width, panel_height * RIBBON_HEIGHT)
	var box_width: float = width * (BOX_RIGHT - BOX_LEFT)
	var box_height: float = panel_height * (BOX_BOTTOM - BOX_TOP)
	_panel_rows.position = Vector2(width * BOX_LEFT, panel_height * BOX_TOP)
	_panel_rows.size = Vector2(box_width, box_height)
	_scroll.position = Vector2.ZERO
	_scroll.size = Vector2(box_width, box_height)
	if _toast.visible:
		var toast_width: float = minf(320.0, size.x - 32.0)
		_toast.size = Vector2(toast_width, 0.0)
		_toast.position = Vector2(
			roundf((size.x - toast_width) * 0.5), roundf(size.y - 104.0)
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
