class_name DayNightBackground
extends Control
## Full-bleed animated tavern countryside, ported from
## src/ui/DayNightBackground.tsx (sky, stars, sun/moon, clouds, hills, grass).
##
## Everything is drawn in whole-pixel steps: the sky is a layered band
## gradient, clouds and grass scroll in integer steps, and the hills are
## stepped sine columns (HCOL px wide). Set `phase` explicitly, or enable
## `follow_clock` to pick the phase from the device clock once at ready.
##
## The React source documents "morning 06-11, day 11-17, evening 17-22,
## night 22-06". Its `if (h < 17) return 'day'` branch contradicts that
## comment for 00-05; this port follows the documented cutoffs.

const HCOL: int = 10
const GRASS_HEIGHT: int = 210
const GRASS_TILE: int = 384
const GRASS_SCROLL_STEP: int = 4
const GRASS_SCROLL_FPS: int = 12
const SKY_BANDS: int = 16
const ANIM_FPS: float = 12.0
const ORB_BOX: float = 150.0
const ORB_MOON: float = 110.0

## Discrete sun pulse, same six frames as the RN SceneSun.
const PULSE := [1.0, 1.08, 1.14, 1.08, 1.0, 0.94]
const TWINKLE := [1.0, 0.85, 0.5, 0.85]
const STARS := [
	Vector2(0.08, 0.06), Vector2(0.19, 0.12), Vector2(0.27, 0.04),
	Vector2(0.36, 0.15), Vector2(0.44, 0.08), Vector2(0.52, 0.03),
	Vector2(0.61, 0.13), Vector2(0.68, 0.07), Vector2(0.76, 0.16),
	Vector2(0.83, 0.05), Vector2(0.91, 0.11), Vector2(0.13, 0.2),
	Vector2(0.31, 0.23), Vector2(0.49, 0.19), Vector2(0.66, 0.25),
	Vector2(0.79, 0.21), Vector2(0.88, 0.28), Vector2(0.05, 0.3),
	Vector2(0.24, 0.32), Vector2(0.57, 0.31), Vector2(0.72, 0.34),
]
const CLOUD_WIDTHS := [190.0, 110.0, 150.0, 90.0]
const CLOUD_TOPS := [0.14, 0.26, 0.08, 0.36]
const CLOUD_STEPS := [1, 1, 2, 1]
const CLOUD_FPS := [18, 14, 16, 12]
const CLOUD_STARTS := [0.0, 0.45, 0.2, 0.7]

@export_enum("morning", "day", "evening", "night") var phase: String = "day":
	set(new_phase):
		phase = new_phase
		_visual = _visual_for(phase)
		queue_redraw()

@export var follow_clock: bool = false:
	set(new_value):
		follow_clock = new_value
		if is_node_ready() and follow_clock:
			phase = String(get_day_phase())

## When true the ground scrolls in whole-pixel steps (hero travelling).
@export var traveling: bool = false

var _visual: Dictionary = {}
var _textures: Dictionary[String, Texture2D] = {}
var _time: float = 0.0
var _accum: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	_visual = _visual_for(phase)
	if follow_clock:
		phase = String(get_day_phase())
	resized.connect(queue_redraw)
	set_process(true)


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	var step: float = 1.0 / ANIM_FPS
	_accum += delta
	if _accum < step:
		return
	var steps: int = floori(_accum / step)
	_accum -= float(steps) * step
	_time += float(steps) * step
	queue_redraw()


## Re-read the device clock into `phase`.
func refresh_phase() -> void:
	phase = String(get_day_phase())


## Morning 06-11, day 11-17, evening 17-22, night 22-06.
## Pass `hour` (0-23) for deterministic tests; -1 reads the device clock.
static func get_day_phase(hour: int = -1) -> StringName:
	var h: int = hour
	if h < 0:
		h = int(Time.get_datetime_dict_from_system()["hour"])
	if h >= 6 and h < 11:
		return &"morning"
	if h >= 11 and h < 17:
		return &"day"
	if h >= 17 and h < 22:
		return &"evening"
	return &"night"


func _visual_for(p_phase: String) -> Dictionary:
	match p_phase:
		"morning":
			return {
				"sky": [
					Color("89b2d4"), Color("b9cfe0"),
					Color("e6dcc6"), Color("f7d2a4"),
				],
				"hill_back": Color("6a8a4a"),
				"hill_front": Color("587a3a"),
				"grass": "res://assets/atmosphere/grass_morning.png",
				"orb": Color("ffe6ad"),
				"sun": "res://assets/atmosphere/sun_morning.png",
				"stars": false,
			}
		"evening":
			return {
				"sky": [
					Color("2f2f66"), Color("6f4a86"),
					Color("c96f7e"), Color("f0956a"),
				],
				"hill_back": Color("4c5a34"),
				"hill_front": Color("3f4d2c"),
				"grass": "res://assets/atmosphere/grass_evening.png",
				"orb": Color("ff9a5a"),
				"sun": "res://assets/atmosphere/sun_evening.png",
				"stars": true,
			}
		"night":
			return {
				"sky": [
					Color("0b0e2a"), Color("141a44"),
					Color("232a5e"), Color("33306a"),
				],
				"hill_back": Color("1e2a14"),
				"hill_front": Color("182310"),
				"grass": "res://assets/atmosphere/grass_night.png",
				"orb": Color("e6ecf5"),
				"sun": "res://assets/atmosphere/moon_night.png",
				"stars": true,
			}
		_:
			return {
				"sky": [
					Color("4f9fd6"), Color("74b8e6"),
					Color("a9d6f0"), Color("dff0f7"),
				],
				"hill_back": Color("6f9a48"),
				"hill_front": Color("5f8a3c"),
				"grass": "res://assets/atmosphere/grass_day.png",
				"orb": Color("ffe27a"),
				"sun": "res://assets/atmosphere/sun_day.png",
				"stars": false,
			}


func _texture(path: String) -> Texture2D:
	if path.is_empty():
		return null
	if not _textures.has(path):
		_textures[path] = load(path) as Texture2D
	return _textures[path]


func _draw() -> void:
	var width: float = roundf(size.x)
	var height: float = roundf(size.y)
	if width <= 0.0 or height <= 0.0:
		return
	if _visual.is_empty():
		_visual = _visual_for(phase)
	_draw_sky(width, height)
	if bool(_visual.get("stars", false)):
		_draw_stars(width, height)
	_draw_orb(width, height)
	_draw_clouds(width, height)
	_draw_hills(width, height)
	_draw_grass(width, height)


func _draw_sky(width: float, height: float) -> void:
	var stops: Array = _visual.get("sky", [])
	if stops.is_empty():
		return
	var last: Color = stops[stops.size() - 1]
	draw_rect(Rect2(0.0, 0.0, width, height), last)
	if stops.size() < 2:
		return
	for band: int in range(SKY_BANDS):
		var t: float = float(band) / float(SKY_BANDS - 1)
		var scaled: float = t * float(stops.size() - 1)
		var index: int = clampi(floori(scaled), 0, stops.size() - 2)
		var local: float = scaled - float(index)
		var c0: Color = stops[index]
		var c1: Color = stops[index + 1]
		var y0: float = roundf(height * float(band) / float(SKY_BANDS))
		var y1: float = roundf(height * float(band + 1) / float(SKY_BANDS))
		draw_rect(Rect2(0.0, y0, width, y1 - y0), c0.lerp(c1, local))


func _draw_stars(width: float, height: float) -> void:
	var orb: Color = _visual.get("orb", PixelTheme.COLOR_TEXT)
	var frame: int = floori(_time * 4.0)
	for index: int in range(STARS.size()):
		var star: Vector2 = STARS[index]
		var twinkle_index: int = posmod(frame + index % 3, TWINKLE.size())
		var alpha: float = TWINKLE[twinkle_index]
		var color := Color(orb.r, orb.g, orb.b, alpha)
		var star_size: float = 4.0 if index % 4 == 0 else 3.0
		draw_rect(
			Rect2(roundf(width * star.x), roundf(height * star.y), star_size, star_size),
			color
		)


func _draw_orb(width: float, height: float) -> void:
	var texture: Texture2D = _texture(str(_visual.get("sun", "")))
	if texture == null:
		return
	var center := Vector2(width * _orb_left(), height * _orb_top() + ORB_BOX * 0.5)
	var orb_size: float = ORB_MOON
	if phase != "night":
		var frame: int = posmod(floori(_time * 4.0), PULSE.size())
		var pulse: float = PULSE[frame]
		orb_size = roundf(ORB_BOX * pulse)
	var rect := Rect2(
		roundf(center.x - orb_size * 0.5),
		roundf(center.y - orb_size * 0.5),
		orb_size,
		orb_size
	)
	draw_texture_rect(texture, rect, false)


func _orb_top() -> float:
	match phase:
		"morning":
			return 0.2
		"evening":
			return 0.16
		"night":
			return 0.1
		_:
			return 0.08


func _orb_left() -> float:
	match phase:
		"morning":
			return 0.12
		"evening":
			return 0.7
		"night":
			return 0.66
		_:
			return 0.68


func _draw_clouds(width: float, height: float) -> void:
	for index: int in range(CLOUD_WIDTHS.size()):
		var cloud_width: float = CLOUD_WIDTHS[index]
		var kind: String = "a" if index % 2 == 0 else "b"
		var texture: Texture2D = _texture(
			"res://assets/atmosphere/cloud_%s_%s.png" % [kind, phase]
		)
		if texture == null:
			continue
		var texture_size: Vector2 = texture.get_size()
		if texture_size.x <= 0.0:
			continue
		var cloud_height: float = roundf(cloud_width * texture_size.y / texture_size.x)
		var speed: float = float(CLOUD_STEPS[index] * CLOUD_FPS[index])
		var span: float = width + 20.0 + cloud_width
		var x: float = fposmod(
			_time * speed + span * float(CLOUD_STARTS[index]),
			span
		) - cloud_width
		draw_texture_rect(
			texture,
			Rect2(
				roundf(x),
				roundf(height * float(CLOUD_TOPS[index])),
				cloud_width,
				cloud_height
			),
			false
		)


func _draw_hills(width: float, height: float) -> void:
	var back: Color = _visual.get("hill_back", PixelTheme.COLOR_PANEL)
	var front: Color = _visual.get("hill_front", PixelTheme.COLOR_INSET)
	_draw_hill(width, height, back, 40.0, 24.0, 2.2, 0.0, float(GRASS_HEIGHT - 12))
	_draw_hill(width, height, front, 28.0, 30.0, 3.1, 1.4, float(GRASS_HEIGHT - 4))


func _draw_hill(
	width: float,
	height: float,
	color: Color,
	base: float,
	amp: float,
	waves: float,
	phase_offset: float,
	bottom: float
) -> void:
	var feet: float = height - bottom
	if feet <= 0.0:
		return
	var columns: int = ceili(width / float(HCOL)) + 1
	for index: int in range(columns):
		var t: float = (float(index) / float(columns)) * PI * waves + phase_offset
		var column_height: float = roundf(base + amp * sin(t))
		if column_height <= 0.0:
			continue
		draw_rect(
			Rect2(
				float(index * HCOL),
				feet - column_height,
				float(HCOL),
				column_height
			),
			color
		)


func _draw_grass(width: float, height: float) -> void:
	var texture: Texture2D = _texture(str(_visual.get("grass", "")))
	if texture == null:
		return
	var grass_height: float = minf(float(GRASS_HEIGHT), height)
	var scroll: float = 0.0
	if traveling:
		var frame: int = floori(_time * float(GRASS_SCROLL_FPS))
		scroll = fposmod(
			float(frame * GRASS_SCROLL_STEP),
			float(GRASS_TILE)
		)
	var tiles: int = ceili(width / float(GRASS_TILE)) + 3
	var top: float = height - grass_height
	for index: int in range(tiles):
		var x: float = roundf(float(index * GRASS_TILE) - scroll)
		draw_texture_rect(
			texture,
			Rect2(x, top, float(GRASS_TILE), grass_height),
			false
		)
