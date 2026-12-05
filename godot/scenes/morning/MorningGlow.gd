extends TextureRect

const GLOWS := {
	"PERFECT": [1056, 760, 620, Color("ffd991"), 0.35],
	"GOOD": [1072, 1056, 540, Color("ffb36b"), 0.30],
	"BAD": [1080, 560, 700, Color("b9c8da"), 0.16],
	"TERRIBLE": [864, 728, 760, Color("cfd9ff"), 0.55],
	"MISSED": [1160, 2050, 620, Color("eef3f6"), 0.20],
}
var peak: float

func start(outcome: String) -> void:
	var spec: Array = GLOWS[outcome]
	texture = load("res://assets/backgrounds/glow.png") as Texture2D
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	var radius := float(spec[2]) / 6.0
	size = Vector2.ONE * (2 * radius)
	pivot_offset = size * 0.5
	position = Vector2(spec[0], spec[1]) / 6.0 - pivot_offset
	self_modulate = spec[3]
	peak = spec[4]
	_pulse(0.0)
	var loop := create_tween().set_loops()
	if outcome == "TERRIBLE":
		loop.tween_method(_pulse, 0.0, 1.0, 0.09)
		loop.tween_method(_pulse, 1.0, 0.15, 0.12)
		loop.tween_method(_pulse, 0.15, 0.7, 0.09)
		loop.tween_method(_pulse, 0.7, 0.0, 0.26)
		loop.tween_interval(2.2)
	else:
		loop.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		loop.tween_method(_pulse, 0.0, 1.0, 1.7)
		loop.tween_method(_pulse, 1.0, 0.0, 1.7)

func _pulse(value: float) -> void:
	self_modulate.a = lerpf(0.04, peak, value)
	scale = Vector2.ONE * lerpf(1.0, 1.06, value)
