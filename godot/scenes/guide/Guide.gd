extends Control
## "How it works" memo — the Godot port of `src/screens/GuideScreen.tsx`.
##
## Three tavern panels over the shared kit: the live sleep window, the night
## scoring rules and the reminder schedule. Headings and bodies are plain msgids, so
## they auto-translate; only the window line is assembled from parameters and is
## rebuilt when `Locale.locale_changed` fires. Opened from the Settings row or the
## home "?" button.

const COLOR_INK: Color = Color("f5e6c8")
const COLOR_GOLD: Color = Color("eab54d")
const COLOR_DIM: Color = Color("c2a176")

var _game: Node = null
var _locale: Node = null
var _window_value: Label = null
var _window_empty: Label = null
var _wrapped: Array[Label] = []
var _zh: bool = false


func _ready() -> void:
	_game = get_node_or_null("/root/GameState")
	_locale = get_node_or_null("/root/Locale")
	_build()
	if _locale != null and not _locale.is_connected(&"locale_changed", _on_locale_changed):
		_locale.connect(&"locale_changed", _on_locale_changed)
	if _game != null and not _game.is_connected(&"changed", _on_state_changed):
		_game.connect(&"changed", _on_state_changed)
	_refresh()


func _exit_tree() -> void:
	if _locale != null and is_instance_valid(_locale) and _locale.is_connected(&"locale_changed", _on_locale_changed):
		_locale.disconnect(&"locale_changed", _on_locale_changed)
	if _game != null and is_instance_valid(_game) and _game.is_connected(&"changed", _on_state_changed):
		_game.disconnect(&"changed", _on_state_changed)


func _build() -> void:
	var background := ColorRect.new()
	background.name = "Background"
	background.color = Color("221812")
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	var margin := MarginContainer.new()
	margin.name = "SafeMargin"
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for pair: Array in [["margin_left", 16], ["margin_top", 16], ["margin_right", 16], ["margin_bottom", 16]]:
		margin.add_theme_constant_override(StringName(String(pair[0])), int(pair[1]))
	add_child(margin)

	var layout := VBoxContainer.new()
	layout.name = "Layout"
	layout.add_theme_constant_override(&"separation", 14)
	margin.add_child(layout)

	var header := HBoxContainer.new()
	header.name = "Header"
	header.add_theme_constant_override(&"separation", 8)
	layout.add_child(header)
	var back := _button("BackButton", "Back")
	back.tone = "wood"
	back.compact = true
	back.pressed.connect(_go_back)
	header.add_child(back)
	var title := preload("res://ui/common/ScreenTitle.tscn").instantiate() as ScreenTitle
	title.name = "Title"
	title.translation_key = "How it works"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)

	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	layout.add_child(scroll)

	var sections := VBoxContainer.new()
	sections.name = "Sections"
	sections.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sections.add_theme_constant_override(&"separation", 12)
	scroll.add_child(sections)

	var window_panel := _panel(sections, "WindowPanel")
	window_panel.add_child(_label("WindowHeading", "Your sleep window", COLOR_GOLD, 12))
	_window_value = _label("WindowValue", "", COLOR_INK, 18)
	_window_value.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	window_panel.add_child(_window_value)
	_window_empty = _label("WindowEmpty", "-", COLOR_DIM, 18)
	_window_empty.visible = false
	window_panel.add_child(_window_empty)
	window_panel.add_child(_label("WindowBody",
		"The bed and wake times your hero judges every night by. Stay close for a perfect score.", COLOR_DIM, 12))

	var scoring := _panel(sections, "ScoringPanel")
	scoring.add_child(_label("ScoringHeading", "Night score", COLOR_GOLD, 12))
	scoring.add_child(_label("ScoringStart", "Every night starts at 100 points.", COLOR_INK, 14))
	scoring.add_child(_label("ScoringPenalties",
		"Late or early bed/wake-up: up to -30 each. Short sleep: up to -40. Oversleeping the window by 2 h or more: -10.", COLOR_DIM, 12))
	scoring.add_child(_label("ScoringBands",
		"85+ PERFECT: +1 HP, 100 XP. 60+ GOOD: 60 XP. 40+ BAD: -1 HP, 25 XP. Below 40 TERRIBLE: -2 HP.", COLOR_DIM, 12))
	scoring.add_child(_label("ScoringStreak",
		"7 clean nights in a row: level up + loot chest. At 0 HP the hero dies.", COLOR_DIM, 12))

	var reminders := _panel(sections, "RemindersPanel")
	reminders.add_child(_label("RemindersHeading", "Reminders", COLOR_GOLD, 12))
	reminders.add_child(_label("RemindersBody",
		"Bedtime push 1 h before your window. Wake reminder pinned in the shade while the hero sleeps. Morning summary 15 min after wake time. Toggle in Settings.", COLOR_DIM, 12))
	reminders.add_child(_label("AlarmBody",
		"The alarm rings on the lock screen. Dismissing it does not mark a wake-up.", COLOR_DIM, 12))

	var footer := HBoxContainer.new()
	footer.name = "Footer"
	footer.alignment = BoxContainer.ALIGNMENT_CENTER
	layout.add_child(footer)
	var done := _button("DoneButton", "Back")
	done.tone = "gold"
	done.pressed.connect(_go_back)
	footer.add_child(done)


## Adds the panel to `parent` first: PixelPanel exposes its content box only once it
## is inside the tree, and a section is always built into a live container.
func _panel(parent: Node, node_name: String) -> VBoxContainer:
	var panel := preload("res://ui/common/PixelPanel.tscn").instantiate() as PixelPanel
	panel.name = node_name
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(panel)
	return panel.get_content_box()


func _label(node_name: String, key: String, color: Color, size: int) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = key
	label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY if _zh else TextServer.AUTOWRAP_WORD_SMART
	_wrapped.append(label)
	label.add_theme_color_override(&"font_color", color)
	label.add_theme_font_size_override(&"font_size", size)
	return label


func _button(node_name: String, key: String) -> PixelButton:
	var button := preload("res://ui/common/PixelButton.tscn").instantiate() as PixelButton
	button.name = node_name
	button.translation_key = key
	return button


## `bedMin - wakeMin · duration`, straight from `GameState.window`.
## Simplified Chinese has no spaces: without arbitrary breaks the longest "word" is
## the whole sentence and the panel is pushed past the screen edge.
func _apply_wrap_modes() -> void:
	_zh = _locale != null and String(_locale.get_locale()).begins_with("zh")
	for label: Label in _wrapped:
		if is_instance_valid(label):
			label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY if _zh else TextServer.AUTOWRAP_WORD_SMART


func _refresh() -> void:
	_apply_wrap_modes()
	var window: Variant = _game.window if _game != null else null
	_window_value.visible = window != null
	_window_empty.visible = window == null
	if window == null:
		return
	_window_value.text = tr("{bed} - {wake} · {duration}").format({
		"bed": SleepWindow.format_clock(int(window.bedMin)),
		"wake": SleepWindow.format_clock(int(window.wakeMin)),
		"duration": SleepWindow.format_duration(int(window.wakeMin) - int(window.bedMin)),
	})


func _on_locale_changed(_tag: String) -> void:
	_refresh()


func _on_state_changed() -> void:
	_refresh()


func _go_back() -> void:
	var router := get_node_or_null("/root/SceneRouter")
	if router != null and bool(router.call("can_go_back")):
		router.call("back")
		return
	push_warning("Guide: nothing on the back stack; staying put.")
