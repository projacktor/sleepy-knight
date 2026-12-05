extends "res://scenes/shared/ArtStage.gd"

const Slot := preload("res://scenes/tavern/TavernSlot.gd")
const Patch := preload("res://scenes/shared/ArtPatch.gd")
const S1_PARCHMENT := Rect2(0.1574, 0.5156, 0.6852, 0.1354)
const S1_INPUT := Rect2(0.1111, 0.901, 0.662, 0.0573)
const S1_SEND := Rect2(0.8148, 0.888, 0.1435, 0.0833)
const S1_SLOTS := [Rect2(0.0694, 0.7083, 0.8889, 0.0703), Rect2(0.0694, 0.7969, 0.8889, 0.0703)]
const S2_PARCHMENT := Rect2(0.1528, 0.5885, 0.7222, 0.0964)
const S2_STRIP := Rect2(0.0694, 0.7188, 0.8611, 0.0729)
const S2_ACCEPT := Rect2(0.1991, 0.8073, 0.6019, 0.078)
const S2_ADJUST := Rect2(0.2963, 0.8958, 0.4074, 0.0623)
const MORNING_PARCHMENT := Rect2(0.1375, 0.5102, 0.7361, 0.1445)
const MORNING_INPUT := Rect2(0.113, 0.7393, 0.6157, 0.062)
const MORNING_SEND := Rect2(0.7824, 0.7271, 0.1676, 0.0865)
const MORNING_SLOTS := [Rect2(0.0694, 0.8271, 0.8889, 0.0673), Rect2(0.0694, 0.9124, 0.8889, 0.0673)]
# Origins on each exported variant's native grid (fire, candle, Luma).
const ORIGINS := {
	"tavern_welcome": [Vector2(775,385), Vector2(25,540), Vector2(150,215)],
	"tavern_question": [Vector2(775,385), Vector2(25,540), Vector2(150,215)],
	"tavern_result": [Vector2(715,580), Vector2(35,645), Vector2(200,150)],
	"morning": [Vector2(1590,890), Vector2(25,1095), Vector2(520,540)],
}

var variant := ""
var illustration := Node2D.new()
var actor: LumaActor
var plaque := Patch.new()
var nameplate: Label
var slots: Array[Slot] = []
var parchment := ScrollContainer.new()
var speech := TypewriterLabel.new()
var strip: Label
var answer := LineEdit.new()
var send := Button.new()
var skip: PixelButton
var paper_size := Vector2.ZERO

func _ready() -> void:
	super()
	stage.add_child(illustration)
	stage.add_child(plaque)
	nameplate = make_label(stage, "Nameplate", Rect2(), Color("eda94f"), 13)
	stage.add_child(parchment)
	parchment.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parchment.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	speech.name = "Speech"
	speech.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	speech.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	speech.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	speech.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	speech.add_theme_color_override(&"font_color", Color("392310"))
	speech.add_theme_constant_override(&"line_spacing", 0)
	speech.max_font_size = 21
	speech.min_font_size = 13
	parchment.add_child(speech)
	speech.reveal_finished.connect(_end_speech)
	parchment.get_v_scroll_bar().changed.connect(_follow_speech)
	strip = make_label(stage, "WindowStrip", _page_rect(S2_STRIP), Color("f3c771"), 16)
	for i in 2:
		var slot := Slot.new()
		slot.name = "Slot%d" % (i + 1)
		stage.add_child(slot)
		slots.append(slot)
	_build_input()
	skip = action(stage, "Skip", "SKIP", "wood", _skip_pressed)
	skip.compact = true

func _build_input() -> void:
	answer.name = "Answer"
	answer.max_length = 400
	answer.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	answer.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_DEFAULT
	answer.add_theme_stylebox_override(&"normal", StyleBoxEmpty.new())
	answer.add_theme_stylebox_override(&"focus", StyleBoxEmpty.new())
	answer.add_theme_color_override(&"font_color", PixelTheme.COLOR_TEXT)
	answer.add_theme_color_override(&"font_placeholder_color", Color("c1a27f"))
	stage.add_child(answer)
	send.name = "Send"
	send.flat = true
	send.focus_mode = Control.FOCUS_NONE
	send.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	stage.add_child(send)
	answer.text_changed.connect(func(draft: String) -> void: send.disabled = draft.strip_edges().is_empty())

func show_variant(key: String) -> void:
	if key == variant: return
	variant = key
	for child: Node in illustration.get_children():
		illustration.remove_child(child)
		child.queue_free()
	var path := "res://assets/luma/%s/" % key
	var painting := Sprite2D.new()
	painting.texture = load(path + "background.png") as Texture2D
	painting.centered = false
	illustration.add_child(painting)
	var art_scale := PAGE.x / painting.texture.get_width()
	illustration.scale = Vector2.ONE * art_scale
	var origins: Array = ORIGINS[key]
	var layers := ["env_fire", "env_candle"]
	for i in layers.size():
		var ambient := AnimatedSprite2D.new()
		ambient.centered = false
		ambient.position = origins[i]
		ambient.sprite_frames = load(path + layers[i] + ".tres") as SpriteFrames
		illustration.add_child(ambient)
		ambient.play(&"default")
	actor = LumaActor.new()
	actor.centered = false
	actor.welcome_blink = load(path + "luma_blink.tres") as SpriteFrames
	if key != "tavern_result": actor.welcome_talk = load(path + "luma_talk.tres") as SpriteFrames
	actor.position = origins[2]
	illustration.add_child(actor)
	var face := Rect2(106, 290, 148, 17)
	if key == "tavern_result": face = Rect2(106, 337, 145, 15)
	if key == "morning": face.position.y += 1
	place(plaque, face)
	place(nameplate, face)
	plaque.visible = key != "tavern_welcome"
	if plaque.visible:
		var clean := Rect2(face.position / art_scale, Vector2(face.size.x, 1.2) / art_scale)
		plaque.paint(painting.texture, clean, face.size.x)
	var is_morning := key == "morning"
	var is_result := key == "tavern_result"
	var paper := MORNING_PARCHMENT if is_morning else (S2_PARCHMENT if is_result else S1_PARCHMENT)
	var rect := _page_rect(paper)
	paper_size = rect.size
	place(parchment, rect)
	place(answer, _page_rect(MORNING_INPUT if is_morning else S1_INPUT))
	place(send, _page_rect(MORNING_SEND if is_morning else S1_SEND))
	var boxes: Array = MORNING_SLOTS if is_morning else ([S2_ACCEPT, S2_ADJUST] if is_result else S1_SLOTS)
	for i in 2: place(slots[i], _page_rect(boxes[i]))
	strip.visible = is_result
	skip.visible = not is_result
	answer.add_theme_font_size_override(&"font_size", 15 if is_morning else 14)

func refresh_chrome() -> void:
	fit_caption(nameplate, (tr("Luma") + ", " + tr("Sleep Oracle")).to_upper(), 14)
	answer.placeholder_text = tr("Write your answer...") if variant == "morning" else tr("Speak or type your answer...")
	send.accessibility_name = tr("Send")
	answer.accessibility_name = answer.placeholder_text
	send.tooltip_text = tr("Send")
	# Align from the right edge independently of the translated caption's length.
	skip.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	skip.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	skip.position = Vector2(PAGE.x - skip.size.x - 8, 8)

func say(message: String, animate: bool) -> void:
	if speech.full_text() == message: return
	parchment.scroll_vertical = 0
	speech.custom_minimum_size = paper_size
	speech.size = paper_size
	speech.show_message(message)
	if animate and actor.welcome_talk != null: actor.set_talking(true)
	if not animate: speech.finish_reveal()

func _follow_speech() -> void:
	if speech.is_revealing(): parchment.set_deferred("scroll_vertical", int(parchment.get_v_scroll_bar().max_value))

func _end_speech() -> void:
	if actor != null: actor.set_talking(false)

func show_slot(index: int, text: String, kind := "empty") -> void:
	slots[index].show()
	slots[index].configure(kind, text)

func show_input(on: bool) -> void:
	answer.visible = on
	send.visible = on
	send.disabled = answer.text.strip_edges().is_empty()

func _skip_pressed() -> void:
	pass

func _page_rect(fraction: Rect2) -> Rect2:
	return Rect2(fraction.position * PAGE, fraction.size * PAGE)
