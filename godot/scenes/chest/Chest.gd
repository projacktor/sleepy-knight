class_name ChestScreen
extends Control
## Weekly / level-up loot chest — port of src/screens/ChestScreen.tsx,
## ChestParts.tsx and ChestReveal.tsx.
##
## Localization (PLAN.md stage 2): the RN mockup bakes English words into
## title_weekly_chest*.png, plaque_ready.png, ribbon_lucky.png and
## button_claim.png. Those sprites are NOT rendered here — the closed stage
## shows a localized ScreenTitle plus a PixelPanel badge and the reveal
## button is a PixelButton, so no untranslated English reaches the screen.
## Only the text-free art is used: the two candles, both chests, the card
## frame, the open-chest glow and the sparkles.

signal opened(result: Variant)

const BG_COLOR: Color = Color("150d08")
const CONTENT_MAX: float = 480.0
const SHAKE_AMPLITUDE: float = 8.0
const SHAKE_STEP_SECONDS: float = 0.04
const SHAKE_STEPS: Array[float] = [-1.0, 1.0, -0.6, 0.6, -0.3, 0.3, 0.0]
const RIBBON_KEYS: Dictionary = {
	&"common": "Common",
	&"rare": "Rare",
	&"epic": "Epic",
}
const RIBBON_COLORS: Dictionary = {
	&"common": Color("8b93a6"),
	&"rare": Color("4b84d8"),
	&"epic": Color("9b59d0"),
}

## Loot currently revealed; null keeps the closed stage on screen, exactly the
## RN screen's `loot` state.
var loot: Variant = null
var tried_empty: bool = false
## Test seam: the last destination this screen asked SceneRouter for — "back",
## a scene path, or "" when it never navigated. Routes.START_HOME and
## HERO_CEREMONY may not be ported yet, in which case SceneRouter logs one
## error and stays put instead of swapping, so tests assert on the request.
var last_navigation: String = ""

var _audio: Node = null
var _closed: Control = null
var _title: ScreenTitle = null
var _badge: PixelPanel = null
var _badge_label: Label = null
var _chest_row: Control = null
var _candle_l: TextureRect = null
var _candle_r: TextureRect = null
var _chest: TextureRect = null
var _caption: Label = null
var _stage_hit: Button = null
var _reveal: Control = null
var _reveal_title: ScreenTitle = null
var _card: LootCard = null
var _ribbon: RarityRibbon = null
var _open_chest: TextureRect = null
var _sparkle_a: TextureRect = null
var _sparkle_b: TextureRect = null
var _take: PixelButton = null
var _opening: bool = false


func _ready() -> void:
	KitTheme.apply(self)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var background := ColorRect.new()
	background.name = "Background"
	background.color = BG_COLOR
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	_audio = get_node_or_null("/root/AudioService")

	_build_closed_stage()
	_build_reveal_stage()
	var locale_node: Node = get_node_or_null("/root/Locale")
	if locale_node != null and locale_node.has_signal(&"locale_changed"):
		# The caption is wrapped from tr() by hand, so it re-wraps on a locale
		# switch; ScreenTitle / PixelButton / the card refresh themselves.
		locale_node.connect(
			&"locale_changed", func(_locale: String) -> void: _layout()
		)
	resized.connect(_layout)
	_layout()


## The closed stage is the whole-screen tap target, like the RN Pressable.
func _build_closed_stage() -> void:
	_closed = Control.new()
	_closed.name = "ClosedStage"
	_closed.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_closed)

	_title = ScreenTitle.new()
	_title.name = "Title"
	_title.translation_key = "Weekly chest"
	_closed.add_child(_title)

	_badge = (
		load("res://ui/common/PixelPanel.tscn") as PackedScene
	).instantiate() as PixelPanel
	_badge.name = "Badge"
	_badge.variant = "default"
	_badge.show_rivets = true
	_closed.add_child(_badge)
	_badge_label = Label.new()
	_badge_label.name = "BadgeLabel"
	_badge_label.theme_type_variation = PixelTheme.LABEL_TEXT
	_badge_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_badge_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_badge.get_content_box().add_child(_badge_label)

	_chest_row = Control.new()
	_chest_row.name = "ChestRow"
	_chest_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_closed.add_child(_chest_row)
	_candle_l = _sprite("candle_l.png")
	_candle_l.name = "CandleL"
	_candle_r = _sprite("candle_r.png")
	_candle_r.name = "CandleR"
	_chest = _sprite("chest_steel.png")
	_chest.name = "Chest"
	_chest_row.add_child(_candle_l)
	_chest_row.add_child(_candle_r)
	_chest_row.add_child(_chest)

	_caption = Label.new()
	_caption.name = "Caption"
	_caption.theme_type_variation = PixelTheme.BODY_TEXT
	_caption.add_theme_color_override(&"font_color", PixelTheme.COLOR_TEXT_DIM)
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	# tr() + AUTO_TRANSLATE_MODE_DISABLED: the caption is pre-wrapped below so
	# its height stays stable for the space-evenly stack (an autowrap Label
	# reports its height at the minimum word width, which would be ~960 px).
	_caption.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_closed.add_child(_caption)

	# The tap target sits above the stage so one press anywhere opens.
	_stage_hit = Button.new()
	_stage_hit.name = "StageHit"
	_stage_hit.flat = true
	_stage_hit.focus_mode = Control.FOCUS_NONE
	_stage_hit.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_stage_hit.pressed.connect(_on_stage_pressed)
	_closed.add_child(_stage_hit)


func _build_reveal_stage() -> void:
	_reveal = Control.new()
	_reveal.name = "RevealStage"
	_reveal.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reveal.visible = false
	add_child(_reveal)

	_reveal_title = ScreenTitle.new()
	_reveal_title.name = "RevealTitle"
	_reveal_title.translation_key = "Chest opened"
	_reveal.add_child(_reveal_title)

	_card = LootCard.new()
	_card.name = "LootCard"
	_reveal.add_child(_card)

	_ribbon = RarityRibbon.new()
	_ribbon.name = "RarityRibbon"
	_reveal.add_child(_ribbon)

	_open_chest = _sprite("chest_open_glow.png")
	_open_chest.name = "OpenChest"
	_reveal.add_child(_open_chest)
	_sparkle_a = _sprite("sparkle_1.png")
	_sparkle_a.name = "SparkleA"
	_reveal.add_child(_sparkle_a)
	_sparkle_b = _sprite("sparkle_1.png")
	_sparkle_b.name = "SparkleB"
	_reveal.add_child(_sparkle_b)

	_take = (
		load("res://ui/common/PixelButton.tscn") as PackedScene
	).instantiate() as PixelButton
	_take.name = "TakeButton"
	_take.tone = "gold"
	_take.translation_key = "Take item"
	_take.pressed.connect(_on_take_pressed)
	_reveal.add_child(_take)


func _sprite(file_name: String) -> TextureRect:
	var rect := TextureRect.new()
	rect.texture = load("res://assets/ui/chest/" + file_name) as Texture2D
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_SCALE
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rect


func _layout() -> void:
	if size.x <= 1.0 or size.y <= 1.0:
		return
	_closed.position = Vector2.ZERO
	_closed.size = size
	_reveal.position = Vector2.ZERO
	_reveal.size = size
	var content_w: float = minf(size.x, CONTENT_MAX)
	_layout_closed(content_w)
	_layout_reveal(content_w)


func _layout_closed(content_w: float) -> void:
	if not _closed.visible:
		return
	var lucky: bool = _is_lucky()
	_title.size = Vector2(
		content_w * 0.92, _title.get_combined_minimum_size().y
	)
	# A held Lucky Coin turns the title gold (mockup 26).
	var title_label := _title.get_node("TitleRow/TitleLabel") as Label
	if title_label != null:
		title_label.add_theme_color_override(
			&"font_color", Color("ffd970") if lucky else ScreenTitle.COLOR_TITLE
		)
	# Msgids, not tr(): the Label auto-translates and refreshes live on
	# Locale/TranslationServer changes.
	_badge_label.text = "Lucky Coin" if lucky else "Tap to open"
	_badge_label.add_theme_color_override(
		&"font_color", PixelTheme.COLOR_GOLD if lucky else PixelTheme.COLOR_TEXT_DIM
	)
	var badge_min: Vector2 = _badge.get_combined_minimum_size()
	_badge.size = Vector2(maxf(badge_min.x, 150.0), maxf(badge_min.y, 34.0))

	var candle_w: float = content_w * 0.13
	var chest_w: float = content_w * 0.60
	var gap: float = 8.0
	var candle_l_h: float = candle_w * 310.0 / 110.0
	var candle_r_h: float = candle_w * 310.0 / 158.0
	_chest.texture = load(
		"res://assets/ui/chest/chest_gold.png" if lucky else
		"res://assets/ui/chest/chest_steel.png"
	) as Texture2D
	var chest_ratio: float = 544.0 / 626.0 if lucky else 478.0 / 626.0
	var chest_h: float = chest_w * chest_ratio
	var row_w: float = candle_w * 2.0 + chest_w + gap * 2.0
	var row_h: float = maxf(maxf(candle_l_h, candle_r_h) + gap, chest_h)
	var row_x: float = (content_w - row_w) * 0.5

	_candle_l.position = Vector2(row_x, row_h - candle_l_h - gap)
	_candle_l.size = Vector2(candle_w, candle_l_h)
	_chest.position = Vector2(row_x + candle_w + gap, row_h - chest_h)
	_chest.size = Vector2(chest_w, chest_h)
	_candle_r.position = Vector2(
		row_x + candle_w + gap + chest_w + gap, row_h - candle_r_h - gap
	)
	_candle_r.size = Vector2(candle_w, candle_r_h)
	_chest_row.position = Vector2.ZERO
	_chest_row.size = Vector2(content_w, row_h)

	_caption.text = _wrap_lines(
		tr(_caption_msgid()), content_w * 0.9
	)
	_caption.size = Vector2(content_w * 0.9, 60.0)

	# space-evenly, the RN stage's justifyContent.
	var items: Array[Control] = [_title, _badge, _chest_row, _caption]
	var total: float = 0.0
	for item: Control in items:
		total += item.size.y
	var usable: float = size.y - 24.0
	var gap_y: float = maxf((usable - total) / float(items.size() + 1), 4.0)
	var y: float = 12.0 + gap_y
	for item: Control in items:
		item.position = Vector2((content_w - item.size.x) * 0.5, y)
		y += item.size.y + gap_y

	_stage_hit.position = Vector2.ZERO
	_stage_hit.size = Vector2(content_w, size.y)


func _layout_reveal(content_w: float) -> void:
	if not _reveal.visible:
		return
	_reveal_title.size = Vector2(
		content_w * 0.92, _reveal_title.get_combined_minimum_size().y
	)
	var card_w: float = content_w * 0.72
	var card_h: float = card_w * 626.0 / 522.0
	_card.size = Vector2(card_w, card_h)
	_card.layout_content()

	var ribbon_w: float = card_w * 0.55
	var ribbon_h: float = ribbon_w * 146.0 / 382.0
	_ribbon.size = Vector2(ribbon_w, ribbon_h)

	var chest_w: float = content_w * 0.60
	var chest_h: float = chest_w * 486.0 / 612.0
	_open_chest.size = Vector2(chest_w, chest_h)
	var sparkle_a: float = chest_w * 0.09
	_sparkle_a.size = Vector2(sparkle_a, sparkle_a * 42.0 / 38.0)
	var sparkle_b: float = chest_w * 0.07
	_sparkle_b.size = Vector2(sparkle_b, sparkle_b * 42.0 / 38.0)

	var take_min: Vector2 = _take.get_combined_minimum_size()
	_take.size = Vector2(maxf(take_min.x, content_w * 0.62), take_min.y)

	var items: Array[Control] = [_reveal_title, _card, _open_chest, _take]
	var items_total: float = 0.0
	for item: Control in items:
		items_total += item.size.y
	# The ribbon overhangs the card's top edge, so the title/card gap has to
	# reserve that much room or the ribbon lands on the title.
	var ribbon_reserve: float = ribbon_h * 0.45 + 4.0
	var usable: float = size.y - 24.0
	var gap_y: float = maxf((usable - items_total - ribbon_reserve) / 5.0, 4.0)
	var y: float = 12.0 + gap_y
	_reveal_title.position = Vector2((content_w - _reveal_title.size.x) * 0.5, y)
	y += _reveal_title.size.y + maxf(gap_y, ribbon_reserve)
	_card.position = Vector2((content_w - card_w) * 0.5, y)
	_card.pivot_offset = _card.size * 0.5
	_ribbon.position = Vector2(
		_card.position.x + (card_w - ribbon_w) * 0.5,
		_card.position.y - ribbon_h * 0.45
	)
	y += card_h + gap_y
	_open_chest.position = Vector2((content_w - chest_w) * 0.5, y)
	_sparkle_a.position = _open_chest.position + Vector2(
		chest_w * 0.06, chest_h * 0.12
	)
	_sparkle_b.position = _open_chest.position + Vector2(
		chest_w * 0.96 - _sparkle_b.size.x, chest_h * 0.30
	)
	y += chest_h + gap_y
	_take.position = Vector2((content_w - _take.size.x) * 0.5, y)


func _caption_msgid() -> String:
	return "No chest waiting." if tried_empty else "One chest every week. One item inside."


## Greedy word wrap with the caption's own theme font, so the label can keep
## autowrap off and report a stable height (explicit \n, not a measured
## minimum). CJK has no spaces and fits on one line at this width.
func _wrap_lines(text: String, max_width: float) -> String:
	var font: Font = _caption.get_theme_font("font")
	var font_size: int = _caption.get_theme_font_size("font_size")
	var lines: Array[String] = []
	var current: String = ""
	for word: String in text.split(" "):
		var candidate: String = word if current.is_empty() else current + " " + word
		var width: float = font.get_string_size(
			candidate, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size
		).x
		if current.is_empty() or width <= max_width:
			current = candidate
		else:
			lines.append(current)
			current = word
	if not current.is_empty():
		lines.append(current)
	return "\n".join(lines)


func _is_lucky() -> bool:
	var state: Node = get_node_or_null("/root/GameState")
	if state == null:
		return false
	var snapshot: Variant = state.get("state")
	if not (snapshot is Dictionary):
		return false
	var game: Variant = (snapshot as Dictionary).get("game")
	if not (game is Dictionary):
		return false
	return (game as Dictionary).get("artifacts", []).has("lucky_coin")


func _on_stage_pressed() -> void:
	if _opening or loot != null:
		return
	_opening = true
	if _audio != null and _audio.has_method("play_sfx"):
		_audio.call("play_sfx", AudioService.SFX_CHEST)
	# makeShake(): seven 40 ms steps of a decaying horizontal kick, then the
	# chest opens on the final frame.
	var base_x: float = _chest.position.x
	var tween: Tween = create_tween()
	for factor: float in SHAKE_STEPS:
		tween.tween_property(
			_chest, "position:x", base_x + factor * SHAKE_AMPLITUDE, SHAKE_STEP_SECONDS
		)
	tween.tween_callback(_open_chest_now)


func _open_chest_now() -> void:
	var state: Node = get_node_or_null("/root/GameState")
	var result: Variant = null
	if state != null and state.has_method("open_chest"):
		result = state.call("open_chest")
	loot = result
	tried_empty = loot == null
	_opening = false
	if loot == null:
		_layout()
		opened.emit(null)
		return
	_show_reveal()
	opened.emit(loot)


func _show_reveal() -> void:
	_closed.visible = false
	_reveal.visible = true
	var dictionary := loot as Dictionary
	var rarity: StringName = StringName(str(dictionary.get("rarity", "common")))
	_card.rarity = rarity
	_card.loot = dictionary
	_card.refresh_text()
	_ribbon.rarity = rarity
	_layout()
	# makePop(): the loot card springs in from small to full size.
	_card.pivot_offset = _card.size * 0.5
	_card.scale = Vector2(0.4, 0.4)
	_card.modulate.a = 0.0
	var tween: Tween = create_tween()
	tween.set_parallel(true)
	tween.tween_property(_card, "scale", Vector2.ONE, 0.35)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(_card, "modulate:a", 1.0, 0.18)


func _on_take_pressed() -> void:
	var router: Node = get_node_or_null("/root/SceneRouter")
	if router == null:
		return
	if bool(router.call("can_go_back")):
		last_navigation = "back"
		router.call("back")
	else:
		last_navigation = Routes.scene_path(Routes.START_HOME)
		router.call("dismiss_to", last_navigation)


## Loot card: the text-free card_frame sprite plus the localized item block.
class LootCard extends Control:
	const CARD_FRAME: String = "res://assets/ui/chest/card_frame.png"
	const CARD_GAP: float = 6.0

	var rarity: StringName = &"common"
	var loot: Dictionary = {}

	var _frame: TextureRect = null
	var _icon: TextureRect = null
	var _name: Label = null
	var _category: Label = null
	var _divider: Divider = null
	var _flavor: Label = null
	var _content: VBoxContainer = null
	var _locale_node: Node = null


	func _ready() -> void:
		KitTheme.apply(self)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		clip_contents = true
		_frame = TextureRect.new()
		_frame.name = "Frame"
		_frame.texture = load(CARD_FRAME) as Texture2D
		_frame.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_frame.stretch_mode = TextureRect.STRETCH_SCALE
		_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_frame)

		_content = VBoxContainer.new()
		_content.name = "Content"
		_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_content.add_theme_constant_override(&"separation", int(CARD_GAP))
		add_child(_content)

		_icon = TextureRect.new()
		_icon.name = "Icon"
		_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_content.add_child(_icon)

		_name = Label.new()
		_name.name = "ItemName"
		_name.theme_type_variation = PixelTheme.TITLE_TEXT
		_name.add_theme_color_override(&"font_color", PixelTheme.COLOR_GOLD)
		_name.add_theme_font_size_override(&"font_size", 18)
		_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_content.add_child(_name)

		_category = Label.new()
		_category.name = "ItemCategory"
		_category.theme_type_variation = PixelTheme.LABEL_TEXT
		_category.add_theme_color_override(&"font_color", PixelTheme.COLOR_TEXT_DIM)
		_category.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_content.add_child(_category)

		_divider = Divider.new()
		_divider.name = "Divider"
		_content.add_child(_divider)

		_flavor = Label.new()
		_flavor.name = "Flavor"
		_flavor.theme_type_variation = PixelTheme.LABEL_TEXT
		_flavor.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_flavor.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_content.add_child(_flavor)

		_locale_node = get_node_or_null("/root/Locale")
		if _locale_node != null and _locale_node.has_signal(&"locale_changed"):
			_locale_node.connect(&"locale_changed", _on_locale_changed)
		_refresh_text()


	func _exit_tree() -> void:
		if _locale_node != null and is_instance_valid(_locale_node):
			if _locale_node.is_connected(&"locale_changed", _on_locale_changed):
				_locale_node.disconnect(&"locale_changed", _on_locale_changed)


	func _on_locale_changed(_locale: String) -> void:
		_refresh_text()


	## Positions the item block under the frame's top padding.
	func layout_content() -> void:
		var pad_top: float = size.y * 0.17
		var pad_x: float = 12.0
		var width: float = size.x - pad_x * 2.0
		_frame.position = Vector2.ZERO
		_frame.size = size
		# The width goes first so the labels wrap at it. The height follows
		# one turn later: a block sized while its labels are still unwrapped
		# (one glyph per line at a zero width) keeps their huge height for
		# good, because a Control never shrinks back below a stale minimum.
		_content.position = Vector2(pad_x, pad_top)
		_content.size = Vector2(width, 0.0)
		_content.set_deferred(&"size", Vector2(width, size.y - pad_top - 8.0))
		var icon_w: float = size.x * 0.42
		_icon.custom_minimum_size = Vector2(icon_w, icon_w)
		_icon.size = Vector2(icon_w, icon_w)
		_divider.custom_minimum_size = Vector2(0.0, 8.0)
		_divider.size = Vector2(_content.size.x, 8.0)


	## Re-reads every localized string (used after a locale switch).
	func refresh_text() -> void:
		_refresh_text()


	func _refresh_text() -> void:
		if _name == null or loot.is_empty():
			return
		var artifact_id: Variant = loot.get("artifactId")
		var cosmetic_id: Variant = loot.get("cosmeticId")
		var id: StringName = StringName(
			str(artifact_id if artifact_id != null else cosmetic_id)
		)
		var meta: Dictionary = ArtifactsMeta.item_meta(id)
		var icon_path: String = ArtifactsMeta.icon_path(id)
		_icon.texture = load(icon_path) as Texture2D if not icon_path.is_empty() else null
		_icon.visible = _icon.texture != null
		_name.text = ArtifactsMeta.display_name(id)
		if artifact_id != null:
			_category.text = "Artifact – Utilities"
			if str(meta.get("section", "utilities")) == "armor":
				_category.text = "Artifact – Armor"
			_flavor.text = ArtifactsMeta.description(id)
		else:
			_category.text = "Cosmetic – Charm"
			_flavor.text = "Cosmetic flair — not a bag item."


## Localized rarity ribbon drawn over the card's top edge. The RN screen used
## the English-only ribbon_rare.png for Rare and a tinted stand-in for the
## other two; here every rarity is one drawn ribbon with a translated label.
class RarityRibbon extends Control:
	var rarity: StringName = &"common":
		set(value):
			rarity = value
			if is_node_ready():
				_refresh()

	var _label: Label = null
	var _locale_node: Node = null


	func _ready() -> void:
		KitTheme.apply(self)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_label = Label.new()
		_label.name = "RarityLabel"
		_label.theme_type_variation = PixelTheme.LABEL_TEXT
		_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_label)
		_locale_node = get_node_or_null("/root/Locale")
		if _locale_node != null and _locale_node.has_signal(&"locale_changed"):
			_locale_node.connect(&"locale_changed", _on_locale_changed)
		_refresh()


	func _exit_tree() -> void:
		if _locale_node != null and is_instance_valid(_locale_node):
			if _locale_node.is_connected(&"locale_changed", _on_locale_changed):
				_locale_node.disconnect(&"locale_changed", _on_locale_changed)


	func _on_locale_changed(_locale: String) -> void:
		_refresh()


	func _refresh() -> void:
		if _label == null:
			return
		var key: String = str(ChestScreen.RIBBON_KEYS.get(rarity, "Common"))
		_label.text = tr(key).to_upper()
		_label.position = Vector2.ZERO
		_label.size = size


	func _draw() -> void:
		var width: float = roundf(size.x)
		var height: float = roundf(size.y)
		if width <= 0.0 or height <= 0.0:
			return
		var fill: Color = ChestScreen.RIBBON_COLORS.get(
			rarity, PixelTheme.COLOR_PIXEL_GRAY
		)
		draw_rect(Rect2(), Color("0a0705"))
		draw_rect(Rect2(2.0, 2.0, width - 4.0, height - 4.0), fill)


	func _notification(what: int) -> void:
		if what == NOTIFICATION_RESIZED:
			if _label != null:
				_label.position = Vector2.ZERO
				_label.size = size
			queue_redraw()


## Gold diamond divider between the item type and its flavor text.
class Divider extends Control:
	func _draw() -> void:
		var mid: float = roundf(size.y * 0.5)
		var gem: float = 6.0
		var center_x: float = roundf(size.x * 0.5)
		var line_color: Color = Color("4a3520")
		draw_rect(Rect2(0.0, mid - 1.0, maxf(center_x - gem, 0.0), 2.0), line_color)
		draw_rect(
			Rect2(center_x + gem, mid - 1.0, maxf(size.x - center_x - gem, 0.0), 2.0),
			line_color
		)
		draw_colored_polygon(
			PackedVector2Array([
				Vector2(center_x, mid - gem),
				Vector2(center_x + gem, mid),
				Vector2(center_x, mid + gem),
				Vector2(center_x - gem, mid),
			]),
			PixelTheme.COLOR_GOLD
		)
