extends Control
## Sleep plan screen — the Godot port of `src/screens/SleepPlanScreen.tsx` and
## `SleepPlanResult.tsx`.
##
## Night sky, a dim scrim, one compact Luma and four phases: `loading`, `result`,
## `expired` (the Mi Fitness session is gone) and `error` (the oracle is unreachable).
## A plan cached for the active language is shown without a request; anything older
## than a day is refetched. `set_transport()` swaps the network call out for tests.
##
## The ✕ closes the flow with `dismiss_to`, mirroring `router.dismissTo('/')`: the
## plan is an exit, not a step on the back stack.

const SCRIM: Color = Color(0.04, 0.03, 0.13, 0.27)
const COLOR_INK: Color = Color("f5e6c8")
const COLOR_DIM: Color = Color("c2a176")
const COLOR_GOLD: Color = Color("eab54d")
const LUMA_REST: String = "res://assets/luma/tavern_question/luma_blink.tres"
const LUMA_TALK: String = "res://assets/luma/tavern_question/luma_talk.tres"
const LUMA_FRAME: float = 585.0
const LUMA_FRAME_WIDTH: float = 620.0
const STAGE_HEIGHT: float = 118.0
const LUMA_SCALE: float = STAGE_HEIGHT / LUMA_FRAME
const LUMA_WIDTH: float = LUMA_FRAME_WIDTH * LUMA_SCALE

var _phase: String = "loading"
var _plan: Dictionary = {}
var _expanded: bool = false
var _busy: bool = false
var _force: bool = false
var _api: Node = null
var _mifit: Node = null
var _locale: Node = null
var _transport: Callable = Callable()

var _top_label: Label = null
var _stage: Control = null
var _stats_panel: PixelPanel = null
var _luma: AnimatedSprite2D = null
var _body: VBoxContainer = null
var _box_loading: VBoxContainer = null
var _box_result: VBoxContainer = null
var _box_expired: VBoxContainer = null
var _box_error: VBoxContainer = null
var _luma_message: Label = null
var _times: Label = null
var _toggle_button: PixelButton = null
var _ritual_box: VBoxContainer = null
var _reason_box: VBoxContainer = null
var _stats_box: VBoxContainer = null
var _chips: Array = []
var _wrapped: Array[Label] = []
var _zh: bool = false


## Optional params: `{"refresh": true}` forces a refetch even on a fresh cache.
func setup(params: Dictionary) -> void:
	_expanded = bool(params.get("expanded", false))
	_force = bool(params.get("refresh", false))


## Injectable transport for headless tests: `fn(locale: String, force: bool) -> Dictionary`
## returning the ApiClient shape (`ok` / `cached` / `plan_data` / `session_expired`).
func set_transport(callable: Callable) -> void:
	_transport = callable


func phase() -> String:
	return _phase


func plan() -> Dictionary:
	return _plan


func set_plan_for_test(plan: Dictionary) -> void:
	_plan = plan


func _ready() -> void:
	_api = get_node_or_null("/root/ApiClient")
	_mifit = get_node_or_null("/root/MifitState")
	_locale = get_node_or_null("/root/Locale")
	_build()
	_start(_force)


func _exit_tree() -> void:
	if _locale != null and is_instance_valid(_locale) and _locale.is_connected(&"locale_changed", _on_locale_changed):
		_locale.disconnect(&"locale_changed", _on_locale_changed)


func _build() -> void:
	var sky := preload("res://ui/common/DayNightBackground.tscn").instantiate() as DayNightBackground
	sky.name = "Sky"
	sky.phase = "night"
	sky.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(sky)

	var scrim := ColorRect.new()
	scrim.name = "Scrim"
	scrim.color = SCRIM
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(scrim)

	var margin := MarginContainer.new()
	margin.name = "SafeMargin"
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for pair: Array in [["margin_left", 16], ["margin_top", 14], ["margin_right", 16], ["margin_bottom", 16]]:
		margin.add_theme_constant_override(StringName(String(pair[0])), int(pair[1]))
	add_child(margin)

	var layout := VBoxContainer.new()
	layout.name = "Layout"
	layout.add_theme_constant_override(&"separation", 10)
	margin.add_child(layout)

	var bar := HBoxContainer.new()
	bar.name = "TopBar"
	bar.add_theme_constant_override(&"separation", 8)
	layout.add_child(bar)
	var label := Label.new()
	label.name = "TopLabel"
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_color_override(&"font_color", COLOR_DIM)
	label.add_theme_font_size_override(&"font_size", 12)
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_child(label)
	_top_label = label
	_paint_top_label()
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(spacer)
	var close := Button.new()
	close.name = "CloseButton"
	close.text = "✕"
	close.flat = true
	close.add_theme_color_override(&"font_color", COLOR_DIM)
	close.add_theme_font_size_override(&"font_size", 18)
	close.pressed.connect(_close)
	bar.add_child(close)

	# A fixed-size, centred box: the strip is placed at the origin, so no
	# measure-then-reposition pass runs and the art can never drift past the right
	# edge when the scroll column is narrower than the frame.
	_stage = Control.new()
	_stage.name = "Stage"
	_stage.custom_minimum_size = Vector2(LUMA_WIDTH, STAGE_HEIGHT)
	_stage.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout.add_child(_stage)
	_luma = AnimatedSprite2D.new()
	_luma.name = "Luma"
	_luma.centered = false
	_luma.sprite_frames = load(LUMA_REST)
	_luma.frame = 0
	_stage.add_child(_luma)

	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	layout.add_child(scroll)
	_body = VBoxContainer.new()
	_body.name = "Body"
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override(&"separation", 12)
	scroll.add_child(_body)

	_box_loading = _block("Loading")
	_box_loading.add_child(_label("LoadingText", "Luma reads the stars...", COLOR_DIM, 14))
	_body.add_child(_box_loading)

	_box_result = _block("Result")
	_body.add_child(_box_result)
	_build_result()

	_box_expired = _block("Expired")
	_box_expired.add_child(_label("ExpiredTitle", "The mirror has clouded", COLOR_INK, 16))
	_box_expired.add_child(_label("ExpiredBody",
		"Reconnect your Xiaomi account to read the stars again.", COLOR_DIM, 13))
	_box_expired.add_child(_button("ReconnectButton", "Reconnect", "gold", _reconnect))
	_box_expired.add_child(_button("ExpiredDone", "Return to camp", "wood", _close))
	_body.add_child(_box_expired)

	_box_error = _block("Error")
	_box_error.add_child(_label("ErrorTitle", "The stars went quiet", COLOR_INK, 16))
	_box_error.add_child(_label("ErrorBody", "Could not reach the oracle. Try again later.", COLOR_DIM, 13))
	_box_error.add_child(_button("RetryButton", "Try again", "gold", _retry))
	_box_error.add_child(_button("ErrorDone", "Return to camp", "wood", _close))
	_body.add_child(_box_error)

	if _locale != null and not _locale.is_connected(&"locale_changed", _on_locale_changed):
		_locale.connect(&"locale_changed", _on_locale_changed)
	_layout_luma()


func _build_result() -> void:
	var bubble := _panel(_box_result, "LumaBubble", "wood")
	var bubble_box := bubble.get_content_box()
	bubble_box.add_child(_label("LumaName", "Luma", COLOR_GOLD, 12))
	_luma_message = _label("LumaMessage", "", COLOR_INK, 14)
	_luma_message.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	bubble_box.add_child(_luma_message)

	var card := _panel(_box_result, "PlanCard", "parchment")
	var box := card.get_content_box()
	_times = Label.new()
	_times.name = "PlanTimes"
	_times.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_times.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_times.add_theme_color_override(&"font_color", Color("3a2408"))
	_times.add_theme_font_size_override(&"font_size", 22)
	box.add_child(_times)
	_toggle_button = _button("ExpandToggle", "Show full plan", "wood", _toggle_details)
	_toggle_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_toggle_button)
	_ritual_box = _block("RitualSteps")
	box.add_child(_ritual_box)
	_reason_box = _block("ReasonBlock")
	box.add_child(_reason_box)

	_stats_panel = _panel(_box_result, "StatsCard", "wood")
	var stats_box := _stats_panel.get_content_box()
	stats_box.add_child(_label("StatsTitle", "Your month", COLOR_GOLD, 12))
	# one chip per row: a Russian caption like "средняя длительность" is wider than
	# the screen when three of them share a row
	_stats_box = VBoxContainer.new()
	_stats_box.name = "StatChips"
	_stats_box.add_theme_constant_override(&"separation", 6)
	stats_box.add_child(_stats_box)
	for index: int in range(3):
		var chip := preload("res://ui/common/StatChip.tscn").instantiate() as StatChip
		chip.name = "Stat%d" % index
		chip.tone = ["gold", "leaf", "text"][index]
		chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_stats_box.add_child(chip)
		_chips.append(chip)
	_box_result.add_child(_button("RefreshButton", "Refresh", "gold", _retry))
	_box_result.add_child(_button("DoneButton", "Return to camp", "wood", _close))


func _panel(parent: Node, node_name: String, variant: String) -> PixelPanel:
	var panel := preload("res://ui/common/PixelPanel.tscn").instantiate() as PixelPanel
	panel.name = node_name
	panel.variant = variant
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(panel)
	return panel


func _block(node_name: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = node_name
	box.visible = false
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override(&"separation", 8)
	return box


func _label(node_name: String, key: String, color: Color, size: int) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = key
	label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY if _zh else TextServer.AUTOWRAP_WORD_SMART
	_wrapped.append(label)
	label.add_theme_color_override(&"font_color", color)
	label.add_theme_font_size_override(&"font_size", size)
	return label


func _button(node_name: String, key: String, tone: String, handler: Callable) -> PixelButton:
	var button := preload("res://ui/common/PixelButton.tscn").instantiate() as PixelButton
	button.name = node_name
	button.translation_key = key
	button.tone = tone
	button.pressed.connect(handler)
	return button


# ---------------------------------------------------------------------------------
# Phases


func _start(force: bool) -> void:
	if not force and _fill_from_cache():
		return
	_fetch(force)


func _fill_from_cache() -> bool:
	if _mifit == null:
		return false
	var cached: Variant = _mifit.get_sleep_plan(_tag())
	if not cached is Dictionary:
		return false
	_show(cached)
	return true


func _fetch(force: bool) -> void:
	if _busy:
		return
	_busy = true
	_phase = "loading"
	_render()
	var result: Variant = await _request(force)
	_busy = false
	var payload: Dictionary = result if result is Dictionary else {}
	if bool(payload.get("ok", false)):
		var stored: Variant = payload.get("plan_data")
		var plan: Dictionary = stored if stored is Dictionary else {}
		if plan.is_empty():
			_phase = "error"
		else:
			_show(plan)
	elif bool(payload.get("session_expired", false)):
		_phase = "expired"
	else:
		_phase = "error"
	_render()


func _request(force: bool) -> Variant:
	if _transport.is_valid():
		return await _transport.call(_tag(), force)
	if _api == null:
		return {"ok": false, "session_expired": true, "error": "ApiClient is not mounted"}
	return await _api.fetch_sleep_plan(_tag(), force)


func _show(plan: Dictionary) -> void:
	_plan = plan
	_phase = "result"
	_render()


func _tag() -> String:
	return String(_locale.get_locale()) if _locale != null else "en"


func _apply_wrap_modes() -> void:
	_zh = _locale != null and String(_locale.get_locale()).begins_with("zh")
	for label: Label in _wrapped:
		if is_instance_valid(label):
			label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY if _zh else TextServer.AUTOWRAP_WORD_SMART


func _render() -> void:
	_apply_wrap_modes()
	_box_loading.visible = _phase == "loading"
	_box_result.visible = _phase == "result"
	_box_expired.visible = _phase == "expired"
	_box_error.visible = _phase == "error"
	if _luma != null:
		if _phase == "loading":
			_play_luma(LUMA_TALK)
		else:
			_play_luma(LUMA_REST)
	if _phase == "result":
		_paint_result()


func _paint_result() -> void:
	_luma_message.text = String(_plan.get("lumaMessage", ""))
	var stored: Variant = _plan.get("plan")
	var has_plan := stored is Dictionary
	var plan: Dictionary = stored if has_plan else {}
	_times.text = "— → —"
	_toggle_button.visible = has_plan
	_ritual_box.visible = false
	_reason_box.visible = false
	if has_plan:
		_times.text = "%s → %s" % [String(plan.get("bedTime", "")), String(plan.get("wakeTime", ""))]
		if _expanded:
			_paint_ritual(plan)
			_reason_box.visible = String(plan.get("reason", "")) != ""
	_toggle_button.translation_key = "Hide details" if _expanded else "Show full plan"
	var stats: Variant = _plan.get("stats")
	var has_stats: bool = stats is Dictionary
	if _stats_panel != null:
		_stats_panel.visible = has_stats and _expanded
	if has_stats:
		_paint_stats(stats)


func _paint_ritual(plan: Dictionary) -> void:
	_ritual_box.visible = true
	for child: Node in _ritual_box.get_children():
		child.free()
	_ritual_box.add_child(_label("RitualHeading", "Pre-sleep ritual", COLOR_GOLD, 12))
	var steps: Variant = plan.get("ritualSteps")
	if steps is Array:
		for index: int in range(steps.size()):
			_ritual_box.add_child(_label("Step%d" % index,
				"%d. %s" % [index + 1, String(steps[index])], Color("4a3520"), 13))
	for child: Node in _reason_box.get_children():
		child.free()
	_reason_box.add_child(_label("ReasonHeading", "Why this window", COLOR_GOLD, 12))
	_reason_box.add_child(_label("ReasonBody", String(plan.get("reason", "")), COLOR_DIM, 13))


func _paint_stats(stats: Variant) -> void:
	if not stats is Dictionary:
		return
	var nights: int = int(stats.get("totalNights", 0))
	var average: int = int(stats.get("avgDurationMin", 0))
	var consistency: int = int(stats.get("consistencyScore", 0))
	var duration: String = tr("{hours}h {minutes}m").format({
		"hours": int(average / 60.0), "minutes": average % 60})
	(_chips[0] as StatChip).label_text = tr("nights")
	(_chips[0] as StatChip).set_value(nights)
	(_chips[1] as StatChip).label_text = tr("avg duration")
	(_chips[1] as StatChip).set_value(duration)
	(_chips[2] as StatChip).label_text = tr("consistency")
	(_chips[2] as StatChip).set_value("%d%%" % consistency)


func _play_luma(path: String) -> void:
	var frames: SpriteFrames = load(path)
	if frames == null:
		return
	_luma.sprite_frames = frames
	_luma.frame = 0
	if path == LUMA_TALK:
		_luma.play(&"default")
	else:
		_luma.stop()
	_layout_luma()


func _layout_luma() -> void:
	if _luma == null:
		return
	_luma.scale = Vector2(LUMA_SCALE, LUMA_SCALE)
	_luma.position = Vector2.ZERO


func _toggle_details() -> void:
	_expanded = not _expanded
	_render()


func _retry() -> void:
	_start(true)


func _reconnect() -> void:
	_goto(Routes.SETTINGS, {"open": "mifit"})


func _goto(route: StringName, params: Dictionary = {}) -> void:
	var path := Routes.scene_path(route)
	if path.is_empty() or not ResourceLoader.exists(path):
		push_warning("SleepPlan: route %s has no scene yet; staying put." % String(route))
		return
	SceneRouter.go_to(path, params)


func _close() -> void:
	var path := Routes.scene_path(Routes.START_HOME)
	if ResourceLoader.exists(path):
		SceneRouter.dismiss_to(path)
		return
	push_warning("SleepPlan: Home is not ported yet; the ✕ cannot dismiss.")


func _on_locale_changed(_tag: String) -> void:
	_paint_top_label()
	if _phase == "result" and not _plan.is_empty():
		_paint_result()


## The top caption is the RN `textTransform: uppercase` of a translated msgid.
func _paint_top_label() -> void:
	if _top_label != null:
		_top_label.text = tr("Sleep plan").to_upper()
