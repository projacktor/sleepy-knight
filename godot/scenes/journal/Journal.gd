class_name JournalScreen
extends Control
## Sleep journal, ported from src/screens/JournalScreen.tsx.
##
## Every recorded night is drawn newest first. The card keeps the RN layout:
## date + pixel colour dot + outcome on top, bed/wake clock and duration in the
## middle, score and signed HP delta at the bottom. All strings come from the
## gettext catalogs, including the parameterised duration and score phrases.

const BACKGROUND := Color("150d08")
const PIXEL_COLORS := {
	"GOLD": Color("f2b63d"),
	"GRAY": Color("8c8f99"),
	"BLACK": Color("231f20"),
}
const OUTCOME_MSGIDS := {
	"PERFECT": "PERFECT",
	"GOOD": "GOOD",
	"BAD": "BAD",
	"TERRIBLE": "TERRIBLE",
	"MISSED": "MISSED",
}
const PANEL_SCENE := preload("res://ui/common/PixelPanel.tscn")
const BUTTON_SCENE := preload("res://ui/common/PixelButton.tscn")
const TITLE_SCENE := preload("res://ui/common/ScreenTitle.tscn")

const CONTENT_PADDING := 16.0

var _game: Node = null
var _locale_node: Node = null
var _cards: VBoxContainer = null
var _empty_label: Label = null
var _scroll: ScrollContainer = null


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
	_refresh()


func get_card_count() -> int:
	return _cards.get_child_count() if _cards != null else 0


func is_empty_state_visible() -> bool:
	return _empty_label != null and _empty_label.visible


func get_empty_text() -> String:
	return _empty_label.text if _empty_label != null else ""


func get_card(index: int) -> Control:
	if _cards == null or index < 0 or index >= _cards.get_child_count():
		return null
	return _cards.get_child(index) as Control


## Text of a named Label inside a card (DateLabel, OutcomeLabel, TimesLabel,
## ScoreLabel, HpLabel, Dot is a ColorRect).
func get_card_text(index: int, label_name: String) -> String:
	var card := get_card(index)
	if card == null:
		return ""
	var label := card.find_child(label_name, true, false) as Label
	return label.text if label != null else ""


func get_card_dot_color(index: int) -> Color:
	var card := get_card(index)
	if card == null:
		return Color.TRANSPARENT
	var dot := card.find_child("Dot", true, false) as ColorRect
	return dot.color if dot != null else Color.TRANSPARENT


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
	for side: String in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override(
			StringName("margin_" + side), int(CONTENT_PADDING)
		)
	add_child(margin)

	var layout := VBoxContainer.new()
	layout.name = "Layout"
	layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout.add_theme_constant_override(&"separation", 8)
	margin.add_child(layout)

	var title := TITLE_SCENE.instantiate() as ScreenTitle
	title.name = "Title"
	title.translation_key = "Sleep journal"
	layout.add_child(title)

	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(_scroll)

	_cards = VBoxContainer.new()
	_cards.name = "Cards"
	_cards.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cards.add_theme_constant_override(&"separation", 8)
	_scroll.add_child(_cards)

	_empty_label = _make_label(
		"", PixelTheme.COLOR_TEXT_DIM, PixelTheme.LABEL_TEXT
	)
	_empty_label.name = "EmptyLabel"
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	layout.add_child(_empty_label)

	var back := BUTTON_SCENE.instantiate() as PixelButton
	back.name = "BackButton"
	back.translation_key = "Back"
	back.tone = "wood"
	back.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	back.pressed.connect(_on_back_pressed)
	layout.add_child(back)


func _refresh() -> void:
	for child: Node in _cards.get_children():
		_cards.remove_child(child)
		child.queue_free()
	var nights: Array = []
	if _game != null:
		nights = (_game.state.game.get("nights", []) as Array).duplicate()
	nights.reverse()
	for index: int in range(nights.size()):
		var card := PANEL_SCENE.instantiate() as PixelPanel
		card.name = "NightCard_%d" % index
		card.variant = "wood"
		_cards.add_child(card)
		_fill_card(card, nights[index] as Dictionary, index)
	_empty_label.text = tr("No nights recorded yet. Your story starts tonight!")
	_empty_label.visible = nights.is_empty()
	_scroll.visible = not nights.is_empty()


func _fill_card(card: PixelPanel, night: Dictionary, _index: int) -> void:
	var box: VBoxContainer = card.get_content_box()
	box.add_theme_constant_override(&"separation", 8)

	var top := HBoxContainer.new()
	top.name = "TopRow"
	top.add_theme_constant_override(&"separation", 8)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(top)

	var date := _make_label(
		String(night.get("date", "")), PixelTheme.COLOR_TEXT_DIM, PixelTheme.LABEL_TEXT
	)
	date.name = "DateLabel"
	top.add_child(date)
	var filler := Control.new()
	filler.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	filler.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(filler)

	var dot := ColorRect.new()
	dot.name = "Dot"
	dot.color = PIXEL_COLORS.get(String(night.get("pixel", "BLACK")), Color("231f20"))
	dot.custom_minimum_size = Vector2(8.0, 8.0)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(dot)

	var outcome_key := String(OUTCOME_MSGIDS.get(String(night.get("outcome", "MISSED")), "MISSED"))
	var outcome := _make_label(
		tr(outcome_key), PixelTheme.COLOR_TEXT, PixelTheme.BODY_TEXT
	)
	outcome.name = "OutcomeLabel"
	top.add_child(outcome)

	var times := _make_label(
		_times_text(night), PixelTheme.COLOR_TEXT, PixelTheme.LABEL_TEXT
	)
	times.name = "TimesLabel"
	times.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(times)

	var bottom := HBoxContainer.new()
	bottom.name = "BottomRow"
	bottom.add_theme_constant_override(&"separation", 8)
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(bottom)

	var score := _make_label(
		tr("Score: {score}").format({"score": _format_score(night.get("score", 0))}),
		PixelTheme.COLOR_GOLD,
		PixelTheme.BODY_TEXT
	)
	score.name = "ScoreLabel"
	bottom.add_child(score)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.add_child(spacer)

	var hp_delta: int = int(night.get("hpDelta", 0))
	var hp := _make_label(_format_hp(hp_delta), _hp_color(hp_delta), PixelTheme.BODY_TEXT)
	hp.name = "HpLabel"
	bottom.add_child(hp)


func _times_text(night: Dictionary) -> String:
	var bed: Variant = night.get("bedTime", null)
	var wake: Variant = night.get("wakeTime", null)
	if bed == null or wake == null or int(wake) <= int(bed):
		return tr("No check-in recorded")
	var duration: int = int(wake) - int(bed)
	return tr("{bed} - {wake} · {duration}").format({
		"bed": SleepWindow.format_clock(int(bed)),
		"wake": SleepWindow.format_clock(int(wake)),
		"duration": tr("{hours}h {minutes}m").format({
			"hours": floori(duration / 60.0),
			"minutes": duration % 60,
		}),
	})


func _format_score(value: Variant) -> String:
	var score: float = float(value)
	if is_equal_approx(score, roundf(score)):
		return str(roundi(score))
	return String.num(score, 1)


func _format_hp(delta: int) -> String:
	var signed := "0"
	if delta > 0:
		signed = "+%d" % delta
	elif delta < 0:
		signed = str(delta)
	return tr("{delta} HP").format({"delta": signed})


func _hp_color(delta: int) -> Color:
	if delta > 0:
		return PixelTheme.COLOR_LEAF
	if delta < 0:
		return PixelTheme.COLOR_HEART_FULL
	return PixelTheme.COLOR_TEXT_DIM


func _make_label(text: String, color: Color, variation: StringName) -> Label:
	var label := Label.new()
	label.text = text
	label.theme_type_variation = variation
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_color_override(&"font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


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
