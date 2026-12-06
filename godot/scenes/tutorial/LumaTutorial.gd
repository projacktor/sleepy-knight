class_name LumaTutorial
extends Control
## The Luma tutorial: ONE continuous scene, three steps. Port of
## src/screens/TutorialScreen.tsx, which scrolled three full pre-rendered PNG
## pages — here the tavern background never moves, Luma keeps talking and only
## her line (and gesture) change while the player presses Next. Skip and the
## completion semantics of the RN screen are kept.
##
## Layout constants are source-art pixels of the 1080x1920 tavern_welcome
## painting (the fractions of src/ui/lumaTavernLayout.ts scaled to art size);
## the Stage node maps that space onto the viewport with a cover transform, so
## every layer lines up with what is baked into the art (parchment, plaque,
## the two empty wood button slots).

signal finished(skipped: bool)

const ART_SIZE := Vector2(1080, 1920)
const FONT_LATIN_PATH := "res://ui/fonts/PixelifySans_700Bold.ttf"
const FONT_CJK_PATH := "res://ui/fonts/fusion-pixel-12px-proportional-zh_hans.ttf"

# Art-space rects: the nameplate plaque (text area inpainted in the exporter,
# see tools/godot_export/export_luma.py), the parchment text-safe area and the
# two wood slots (S1_SLOTS in src/ui/lumaTavernLayout.ts).
const NAMEPLATE_RECT := Rect2(320, 866, 440, 56)
const TITLE_RECT := Rect2(170, 980, 740, 60)
const BODY_RECT := Rect2(170, 1042, 740, 212)
const DOTS_POS := Vector2(555, 1330)
const SLOT_NEXT := Rect2(75, 1360, 960, 135)
const SLOT_SKIP := Rect2(75, 1530, 960, 135)
## Room the slot buttons keep from a screen edge the cover crop moved in
## (8 logical pixels at the 1080x1920 -> 360x640 scale).
const SLOT_SIDE_MARGIN := 24.0

# Step texts are the msgids of src/ui/strings.ts (tutorial_cardN_title/body),
# written through tr() so the ru/en/zh-Hans catalogs pick them up; without a
# catalog tr() returns the English msgid.
const STEP_TITLES: Array[String] = [
	"1. Tap Sleep at night",
	"2. Wake up on time",
	"3. Survive the week",
]
const STEP_BODIES: Array[String] = [
	"Bedtime? One tap on Sleep and your hero sets off on a night adventure while you rest.",
	"Wake up near your window and the hero comes home with loot and XP. Short or late nights cost hearts.",
	"7 clean nights in a row: level up plus a loot chest. At 0 hearts your hero dies. One resurrection per 7 days.",
]
# Gesture per step: standing pose, then the tavern_question strips over the
# same welcome background, then standing again. The pose swap replaces only
# the Luma node's SpriteFrames (smoke-proven not to touch the ambients).
# Note: the two strip sets are pixel-identical in this pack (the welcome and
# question paintings differ only in the bottom UI row), so step 2 currently
# shows no visible lean — reported to the coordinator.
const STEP_POSES: Array[LumaActor.Pose] = [
	LumaActor.Pose.WELCOME,
	LumaActor.Pose.QUESTION,
	LumaActor.Pose.WELCOME,
]

@onready var _stage: Node2D = $Stage
@onready var _background: Sprite2D = $Stage/Background
@onready var _luma: LumaActor = $Stage/Luma
@onready var _nameplate: Label = $Stage/Nameplate
@onready var _title: Label = $Stage/SpeechTitle
@onready var _body: TypewriterLabel = $Stage/SpeechBody
@onready var _dots: StepDots = $Stage/StepDots
@onready var _next_button: Button = $Stage/NextButton
@onready var _skip_button: Button = $Stage/SkipButton

var _step := 0
var _done := false
var _from_onboarding := false


func _ready() -> void:
	# The router adds the new screen before removing the old one. A first-run
	# tutorial must not take Back into the Oracle that offered Adjust times.
	var previous := get_tree().current_scene
	_from_onboarding = previous != null and previous.scene_file_path in [
		Routes.scene_path(Routes.TAVERN_ORACLE), Routes.scene_path(Routes.ONBOARDING)]
	var latin_font := load(FONT_LATIN_PATH) as FontFile
	var cjk_font := load(FONT_CJK_PATH) as FontFile
	if latin_font == null or cjk_font == null:
		push_error("LumaTutorial: expected Pixelify and Fusion Pixel font resources")
		return
	var fallbacks: Array[Font] = [cjk_font]
	latin_font.fallbacks = fallbacks
	get_viewport().size_changed.connect(_fit_stage)
	_fit_stage()
	_next_button.pressed.connect(next_pressed)
	_skip_button.pressed.connect(skip_pressed)
	_body.reveal_finished.connect(_on_body_revealed)
	var locale := get_node_or_null("/root/Locale")
	if locale != null:
		locale.connect(&"locale_changed", _refresh_locale)
	_nameplate.text = _nameplate_text()
	_fit_label(_nameplate, NAMEPLATE_RECT.size.x)
	_skip_button.text = tr(&"SKIP")
	_size_button_labels()
	_show_step(0)


## The Next button's code path (also driven by the smoke test).
func next_pressed() -> void:
	if _done:
		return
	if _step == STEP_TITLES.size() - 1:
		_finish(false) # last step: the button reads "Got it" and finishes
	else:
		_show_step(_step + 1)


## The Skip button's code path: finish immediately, skipped=true.
func skip_pressed() -> void:
	if _done:
		return
	_finish(true)


func current_step() -> int:
	return _step


func is_revealing() -> bool:
	return _body.is_revealing()


## The full line currently shown (title + body), for tests and debugging.
func shown_text() -> String:
	return tr(STEP_TITLES[_step]) + "\n" + tr(STEP_BODIES[_step])


func next_label() -> String:
	return _next_button.text


## Cover transform: the art fills the viewport without ever moving or
## scrolling, cropping only on non-9:16 screens. A taller screen (20:9) crops
## the sides far enough to cut both slot buttons, so whatever the crop takes
## off is taken off the buttons too: they narrow to stay fully on screen.
func _fit_stage() -> void:
	var vp := get_viewport_rect().size
	var s := maxf(vp.x / ART_SIZE.x, vp.y / ART_SIZE.y)
	_stage.position = (vp - ART_SIZE * s) * 0.5
	_stage.scale = Vector2(s, s)
	var shown := Rect2(-_stage.position / s, vp / s) # the art that is on screen
	var left := maxf(SLOT_NEXT.position.x, shown.position.x + SLOT_SIDE_MARGIN)
	var right := minf(SLOT_NEXT.end.x, shown.end.x - SLOT_SIDE_MARGIN)
	for button: Button in [_next_button, _skip_button]:
		button.position.x = left
		button.size.x = maxf(right - left, 1.0)
	_size_button_labels()


func _show_step(index: int) -> void:
	_step = index
	_luma.set_pose(STEP_POSES[index])
	_title.text = tr(STEP_TITLES[index])
	_fit_label(_title, TITLE_RECT.size.x)
	_body.show_message(tr(STEP_BODIES[index]))
	_luma.set_talking(true) # talk while the line types itself in
	_dots.current = index
	_next_button.text = tr(&"Got it") if index == STEP_TITLES.size() - 1 else tr(&"Next")


func _on_body_revealed() -> void:
	_luma.set_talking(false) # done talking -> idle blinks again


func _finish(skipped: bool) -> void:
	_done = true
	finished.emit(skipped)
	var router := get_node_or_null("/root/SceneRouter") as SceneRouterNode
	if router == null or router.current_path() != Routes.scene_path(Routes.LUMA_TUTORIAL):
		return
	if _from_onboarding:
		router.dismiss_to(Routes.scene_path(Routes.START_HOME))
	elif router.can_go_back():
		router.back()
	else:
		router.go_to(Routes.scene_path(Routes.START_HOME))


func _refresh_locale(_locale: String) -> void:
	_nameplate.text = _nameplate_text()
	_skip_button.text = tr(&"SKIP")
	_size_button_labels()
	_show_step(_step)


# The plaque nameplate: tr("Luma") + tr("Sleep Oracle") styled like the baked
# one it replaces ("LUMA, THE SLEEPY FAIRY"): one uppercase line.
func _nameplate_text() -> String:
	return (tr(&"Luma") + ", " + tr(&"Sleep Oracle")).to_upper()


## Buttons sit on the two wood slots at fixed art size (like the RN
## SlotButton); the label shrinks to the LONGEST label the button can show
## ("Next"/"Got it"), so localization cannot overflow the slot and the label
## keeps one size across steps.
func _size_button_labels() -> void:
	_fit_button_label(_next_button, [tr(&"Next"), tr(&"Got it")])
	_fit_button_label(_skip_button, [tr(&"SKIP")])


func _fit_button_label(button: Button, labels: Array) -> void:
	var font: Font = button.get_theme_font(&"font")
	var longest := 0.0
	for label: String in labels:
		longest = maxf(longest, font.get_string_size(label).x)
	var size := 72
	while size > 24 and longest * (size / 72.0) > button.size.x * 0.8:
		size -= 2
	button.add_theme_font_size_override(&"font_size", size)


## Shrink a single-line label's font until it fits `max_width` art pixels.
func _fit_label(label: Label, max_width: float) -> void:
	var font: Font = label.get_theme_font(&"font")
	var size := 44
	while size > 16 and font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > max_width:
		size -= 2
	label.add_theme_font_size_override(&"font_size", size)
