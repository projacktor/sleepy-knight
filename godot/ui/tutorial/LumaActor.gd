class_name LumaActor
extends AnimatedSprite2D
## The single Luma of the tutorial scene: rest pose, random blinks and a talk
## loop while her line is being typed. Mirrors the RN behaviour of
## src/ui/LumaTavernScene.tsx: a random blink flash (frame 1 for ~220 ms every
## 3-6 s, per godot_assets/README.md) and the talk strip cycling while she
## speaks.
##
## The node owns two SpriteFrames strips per pose (blink = rest + blink frame,
## talk = the closed/half/open mouth cycle). Changing gesture swaps only this
## node's `sprite_frames` — the background and the ambient flames are never
## touched, so their animations keep running (see LumaTutorial.gd).

enum Pose { WELCOME, QUESTION }

const BLINK_TICK := 0.22 # seconds the blink frame stays visible
const BLINK_GAP_MIN := 3.0 # random seconds between blinks ...
const BLINK_GAP_MAX := 6.0 # ... like the RN interval

@export var welcome_blink: SpriteFrames
@export var welcome_talk: SpriteFrames
@export var question_blink: SpriteFrames
@export var question_talk: SpriteFrames

var _pose: Pose = Pose.WELCOME
var _talking := false
var _rng := RandomNumberGenerator.new()
var _blink_gap: Timer
var _blink_tick: Timer


func _init() -> void:
	# One-shots created in code: the scene file only describes the art layers.
	_blink_gap = Timer.new()
	_blink_gap.one_shot = true
	add_child(_blink_gap)
	_blink_gap.timeout.connect(_on_blink_gap_timeout)
	_blink_tick = Timer.new()
	_blink_tick.one_shot = true
	add_child(_blink_tick)
	_blink_tick.timeout.connect(_on_blink_tick_timeout)


func _ready() -> void:
	_apply_rest()
	_arm_blink_gap()


## Swap the gesture strip pair. Only this node's SpriteFrames change; playback
## state follows the pose so Luma never freezes mid-sentence.
func set_pose(pose: Pose) -> void:
	if pose == _pose:
		return
	_pose = pose
	if _talking:
		_play_talk()
	else:
		_apply_rest()


## Talk (looping mouth cycle) while `on`, back to rest + blinks when false.
func set_talking(on: bool) -> void:
	if on == _talking:
		return
	_talking = on
	if _talking:
		_blink_gap.stop()
		_blink_tick.stop()
		_play_talk()
	else:
		_apply_rest()
		_arm_blink_gap()


func is_talking() -> bool:
	return _talking


func _play_talk() -> void:
	sprite_frames = welcome_talk if _pose == Pose.WELCOME else question_talk
	play(&"default")


func _apply_rest() -> void:
	sprite_frames = welcome_blink if _pose == Pose.WELCOME else question_blink
	stop()
	frame = 0


func _arm_blink_gap() -> void:
	_blink_gap.wait_time = _rng.randf_range(BLINK_GAP_MIN, BLINK_GAP_MAX)
	_blink_gap.start()


func _on_blink_gap_timeout() -> void:
	# frame 0 = rest, frame 1 = closed eyes (frame 0 is the base state in the
	# pack, see godot_assets/README.md "Playback notes")
	frame = 1
	_blink_tick.wait_time = BLINK_TICK
	_blink_tick.start()


func _on_blink_tick_timeout() -> void:
	frame = 0
	_arm_blink_gap()
