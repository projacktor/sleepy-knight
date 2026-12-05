extends "res://scenes/shared/ArtStage.gd"

const WHEEL_PATH := "res://ui/common/WheelPicker.tscn"
const TITLE_PATH := "res://ui/common/ScreenTitle.tscn"
const BED_VALUES := [480, 720]
const WAKE_VALUES := [960, 1320]
const STEP := 15
const MIN_SLEEP_MIN := 420
const MAX_SLEEP_MIN := 720
const RULES := ["A pixel hero lives only while you sleep.", "Bad nights deal damage. 0 HP = death.", "7 clean nights = level up + loot chest."]

var params: Dictionary
var editing := false
var adjusted := false
var blocked := false
var bed: WheelPicker
var wake: WheelPicker
var wake_header: Label
var intro: Label
var intro_heading: Label
var duration: Label
var warning: Label
var confirm: PixelButton

func setup(options: Dictionary) -> void:
	params = options.duplicate()

func _ready() -> void:
	super()
	editing = params.get("mode") == "change"
	adjusted = params.get("source") == "oracle"
	var preset: Dictionary = GameState.window if editing and GameState.window != null else params
	var title := (load(TITLE_PATH) as PackedScene).instantiate() as ScreenTitle
	title.translation_key = "Change sleep window" if editing else ("Adjust your window" if adjusted else "The Sleepy Knight")
	stage.add_child(title)
	place(title, Rect2(6, 25, 348, 36))
	var rules := panel(stage, "Rules", Rect2(12, 73, 336, 180), "wood")
	var box := rules.get_content_box()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override(&"separation", 8)
	intro_heading = make_label(box, "IntroHeading", Rect2(), PixelTheme.COLOR_GOLD, 18)
	intro = make_label(box, "Intro", Rect2(), PixelTheme.COLOR_TEXT, 14)
	intro.clip_text = false
	intro.add_theme_constant_override(&"line_spacing", 0)
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bed = _wheel("Bed", 12, BED_VALUES, _minute(preset.get("bedMin"), BED_VALUES, 690))
	wake = _wheel("Wake", 184, WAKE_VALUES, _minute(preset.get("wakeMin"), WAKE_VALUES, 1140))
	wake_header = stage.find_child("WakeHeader", true, false) as Label
	duration = make_label(stage, "Duration", Rect2(12, 458, 336, 35), PixelTheme.COLOR_GOLD, 20)
	warning = make_label(stage, "Warning", Rect2(12, 493, 336, 33), PixelTheme.COLOR_HEART_FULL, 14)
	confirm = action(stage, "Confirm", "Save window" if editing else "Set window", "gold", _submit)
	place(confirm, Rect2(27, 530, 306, 49))
	if editing or adjusted:
		var back := action(stage, "Back", "Back", "wood", SceneRouter.back)
		back.compact = true
		place(back, Rect2(120, 591, 120, 32))
	Locale.locale_changed.connect(_refresh)
	_refresh()

func _wheel(prefix: String, x: int, bounds: Array, initial: int) -> WheelPicker:
	var box := panel(stage, prefix + "Panel", Rect2(x, 265, 164, 186), "inset", false).get_content_box()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override(&"separation", 5)
	make_label(box, prefix + "Header", Rect2(), PixelTheme.COLOR_GOLD, 18)
	var wheel := (load(WHEEL_PATH) as PackedScene).instantiate() as WheelPicker
	wheel.name = prefix + "Wheel"
	box.add_child(wheel)
	wheel.custom_minimum_size.x = 100
	wheel.setup(PackedInt32Array(range(int(bounds[0]), int(bounds[1]) + 1, STEP)), initial)
	wheel.value_changed.connect(func(_value: int) -> void: _refresh())
	return wheel

func _minute(value: Variant, bounds: Array, fallback: int) -> int:
	if not str(value).is_valid_int() and not (value is float and value == floor(value)): return fallback
	var minute := int(value)
	return minute if minute >= bounds[0] and minute <= bounds[1] and minute % STEP == 0 else fallback

func _refresh(_tag: String = "") -> void:
	intro_heading.visible = not (editing or adjusted)
	intro_heading.text = tr("Your hero needs sleep")
	if editing: intro.text = tr("A new rhythm summons a new hero. You can change it once every 7 days.")
	elif adjusted: intro.text = tr("Choose times that feel realistic. This is a starting point, not a test.")
	else: intro.text = "\n".join([tr(RULES[0]), tr(RULES[1]), tr(RULES[2])])
	(stage.find_child("BedHeader", true, false) as Label).text = tr("Bedtime")
	wake_header.text = tr("Wake up", "time_field")
	var minutes := wake.get_value() - bed.get_value()
	var time := tr("{hours}h {minutes}m").format({"hours": floori(minutes / 60.0), "minutes": "%02d" % (minutes % 60)})
	duration.text = "%s: %s" % [tr("Duration"), time]
	confirm.disabled = minutes < MIN_SLEEP_MIN or minutes > MAX_SLEEP_MIN
	if minutes < MIN_SLEEP_MIN: warning.text = tr("Minimum 7 hours")
	elif minutes > MAX_SLEEP_MIN: warning.text = tr("Maximum 12 hours")
	elif blocked: warning.text = tr("Your window can only change once every 7 days.")
	else: warning.text = ""

func _submit() -> void:
	if confirm.disabled or SceneRouter.is_transitioning(): return
	var target := {"bedMin": bed.get_value(), "wakeMin": wake.get_value()}
	if editing:
		if not GameState.try_change_window(target):
			blocked = true
			_refresh()
			return
		SceneRouter.go_to(Routes.scene_path(Routes.START_HOME), {}, true)
	elif GameState.complete_onboarding(target):
		SceneRouter.go_to(Routes.scene_path(Routes.LUMA_TUTORIAL), {}, true)
