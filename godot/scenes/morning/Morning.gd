extends "res://scenes/shared/ArtStage.gd"

const Glow := preload("res://scenes/morning/MorningGlow.gd")
const Patch := preload("res://scenes/shared/ArtPatch.gd")
const PLAQUES := {
	"PERFECT": Rect2(544,2876,1066,310), "GOOD": Rect2(536,2894,1068,320),
	"BAD": Rect2(530,2877,1080,330), "TERRIBLE": Rect2(556,2866,1040,310),
}
const CONTINUE_BTN := Rect2(304,3236,1550,410)
# Text-safe row centres on the fitted 360x640 page. The other paintings have
# two reward boards, not PERFECT's three. Keep their icons, and share the
# numerical row between HP and XP. MISSED is an uninterrupted fog painting.
const BANDS := {"PERFECT": [322, 382, 443], "GOOD": [339, 415], "BAD": [340, 408], "TERRIBLE": [365, 432]}
const FLAVOR := {
	"PERFECT": "GOLD PIXEL EARNED", "GOOD": "A solid night. The hero is content.",
	"BAD": "A rough night. The hero took damage.", "TERRIBLE": "A disastrous night. The hero barely made it.",
	"MISSED": "No check-in. The night went unrecorded.",
}

var sheet: Texture2D
var outcome := "MISSED"
var evaluation: Dictionary = {}
var title: Label
var hp: Label
var xp: Label
var flavor: Label
var flavor_box: Rect2
var streak: Label
var next: Button
var next_caption: Label

func _ready() -> void:
	super()
	if GameState.last_evaluation != null:
		evaluation = GameState.last_evaluation
		outcome = evaluation.outcome
	sheet = load("res://assets/backgrounds/night_%s.png" % outcome.to_lower()) as Texture2D
	picture(stage, "Painting", sheet, Rect2(Vector2.ZERO, PAGE))
	var glow := Glow.new()
	stage.add_child(glow)
	glow.start(outcome)
	var header := Rect2(20, 45, 320, 57) if outcome != "MISSED" else Rect2(51, 68, 258, 63)
	_plaque(header)
	title = make_label(stage, "Outcome", header.grow(-8), Color("ffd57c"), 28)
	_build_rewards()
	_build_continue()
	Locale.locale_changed.connect(_refresh)
	_refresh()
	var audio := get_node_or_null("/root/AudioService") as AudioService
	if audio != null and not evaluation.is_empty():
		if int(evaluation.hpDelta) < 0: audio.play_sfx(AudioService.SFX_DAMAGE)
		elif outcome == "PERFECT": audio.play_sfx(AudioService.SFX_VICTORY)

func _plaque(rect: Rect2) -> void:
	panel(stage, "Plaque", rect, "wood", true)

func _patch(rect: Rect2, sample_x: float, width: float) -> void:
	var patch := Patch.new()
	stage.add_child(patch)
	place(patch, rect)
	var ratio := sheet.get_size() / PAGE
	patch.paint(sheet, Rect2(Vector2(sample_x, rect.position.y) * ratio, Vector2(width, rect.size.y) * ratio), width)

func _build_rewards() -> void:
	var gold := Color("f4cd83")
	if outcome == "MISSED":
		var note := Rect2(30, 452, 300, 62)
		_plaque(note)
		_make_flavor(note.grow(-9), PixelTheme.COLOR_TEXT)
		return
	var rows: Array = BANDS[outcome]
	var art := sheet.get_image()
	for y: int in rows:
		_cover_reward_board(art, y, y == rows.back())
	var split := rows.size() == 2
	var hp_rect := Rect2(110, rows[0] - 18, 98 if split else 209, 36)
	var xp_rect := Rect2(213 if split else 110, (rows[0] if split else rows[1]) - 18, 105 if split else 209, 36)
	hp = make_label(stage, "HP", hp_rect, gold, 23)
	xp = make_label(stage, "XP", xp_rect, gold, 23)
	_make_flavor(Rect2(103, int(rows.back()) - 25, 218, 50), gold)
	var plaque: Rect2 = PLAQUES[outcome]
	streak = make_label(stage, "Streak", Rect2(plaque.position / 6, plaque.size / 6).grow_individual(-17, 0, -17, 0), Color("f4ce81"), 16)

func _cover_reward_board(art: Image, y: int, is_flavor: bool) -> void:
	var rect := Rect2(101, y - 20, 224, 40)
	# Numeric boards have clean wood on the right. Flavor boards have long
	# baked text; only the gap between the icon and first letter is clean.
	var ratio := Vector2(art.get_size()) / PAGE
	var x := 98 if is_flavor else 235
	var width := 5 if is_flavor else 64
	var sample := Rect2i(Vector2(x, rect.position.y) * ratio, Vector2(width, rect.size.y) * ratio)
	var strip := Image.create_empty(1, sample.size.y, false, Image.FORMAT_RGB8)
	for row in sample.size.y:
		var sum := Color(0, 0, 0, 0)
		for col in range(sample.position.x, sample.end.x):
			sum += art.get_pixel(col, sample.position.y + row)
		strip.set_pixel(0, row, sum / float(sample.size.x))
	picture(stage, "RewardWood%d" % y, ImageTexture.create_from_image(strip), rect)

func _make_flavor(rect: Rect2, ink: Color) -> void:
	flavor_box = rect
	flavor = make_label(stage, "Flavor", rect, ink, 18)
	flavor.clip_text = false
	flavor.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	flavor.add_theme_constant_override(&"line_spacing", 4)

func _build_continue() -> void:
	var rect := Rect2(CONTINUE_BTN.position / 6, CONTINUE_BTN.size / 6)
	_patch(Rect2(93, 555, 178, 39), 80, 11)
	next = Button.new()
	next.name = "Continue"
	next.flat = true
	next.focus_mode = Control.FOCUS_NONE
	next.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	stage.add_child(next)
	place(next, rect)
	next_caption = make_label(next, "Caption", Rect2(13, 0, rect.size.x - 26, rect.size.y), Color("3a230e"), 29)
	next.button_down.connect(func() -> void: next_caption.position.y = 2; next_caption.modulate = Color("d29c50"))
	next.button_up.connect(func() -> void: next_caption.position.y = 0; next_caption.modulate = Color.WHITE)
	next.pressed.connect(_continue)

func _refresh(_tag: String = "") -> void:
	fit_caption(title, tr(outcome + " NIGHT"), 29)
	if hp != null:
		var delta := int(evaluation.get("hpDelta", 0))
		var earned := int(evaluation.get("xp", 0))
		fit_caption(hp, tr("{delta} HP").format({"delta": _signed(delta)}), 23)
		fit_caption(xp, tr("{xp} XP").format({"xp": _signed(earned)}), 23)
		fit_caption(streak, tr("STREAK {streak}").format({"streak": int(GameState.state.game.get("perfectWeekStreak", 0))}), 17)
	flavor.text = tr(FLAVOR[outcome])
	for point in range(18, 9, -1):
		flavor.add_theme_font_size_override(&"font_size", point)
		# Label's actual wrapped minimum includes fallback glyph heights and
		# the 4px interline gap. Its current size can grow during reshaping.
		if flavor.get_minimum_size().y <= flavor_box.size.y: break
	place(flavor, flavor_box)
	fit_caption(next_caption, tr("Continue").to_upper(), 30)
	next.accessibility_name = tr("Continue")

func _signed(amount: int) -> String:
	return "+%d" % amount if amount > 0 else str(amount)

func _continue() -> void:
	if SceneRouter.is_transitioning(): return
	if GameState.last_evaluation != null and GameState.pending_chest:
		var chest := Routes.scene_path(Routes.CHEST)
		if ResourceLoader.exists(chest):
			SceneRouter.go_to(chest)
			return
		print("Morning: chest scene not installed yet; keeping the chest for later.")
	var home: bool = GameState.last_evaluation == null or GameState.last_evaluation.outcome == "MISSED"
	SceneRouter.go_to(Routes.scene_path(Routes.START_HOME if home else Routes.MORNING_CHAT), {}, true)
