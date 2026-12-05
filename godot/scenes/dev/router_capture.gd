extends SceneTree
## Records every rendered frame of one SceneRouter transition and measures how
## much of the viewport is not the empty background. If the router ever showed
## a frame with no scene, the background would fill the screen and the share
## would drop to zero.
##
## Run on a virtual X display (see godot/scenes/dev/README.md):
##   DISPLAY=:97 LIBGL_ALWAYS_SOFTWARE=1 godot --path godot --resolution 1080x1920 \
##     --script res://scenes/dev/router_capture.gd -- /absolute/output/dir
##
## Writes frame_000.png ... (full resolution), strip.png (all frames side by
## side), shares.txt and report.json. Exits non-zero when a frame dips.

const SCENE_A: String = "res://scenes/dev/router_test_a.tscn"
const SCENE_B: String = "res://scenes/dev/router_test_b.tscn"
const THUMB_WIDTH: int = 180
const THUMB_HEIGHT: int = 320
const SAMPLE_STEP: int = 2
const MIN_SHARE: float = 0.5
const SETTLE_FRAMES: int = 6

var _background: Color = Color.BLACK
var _images: Array[Image] = []
var _shares: Array[float] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	if arguments.size() != 1:
		push_error("Usage: -- <absolute_output_dir>")
		quit(2)
		return
	var output_dir: String = arguments[0]
	var mkdir_error: Error = DirAccess.make_dir_recursive_absolute(output_dir)
	if mkdir_error != OK:
		push_error("Could not create %s: %s" % [output_dir, error_string(mkdir_error)])
		quit(1)
		return

	var router: SceneRouterNode = get_root().get_node_or_null("SceneRouter") as SceneRouterNode
	if router == null:
		push_error("router_capture: SceneRouter autoload is missing")
		quit(1)
		return

	# An empty viewport is exactly what a broken transition would show. Its
	# colour is the reference for every frame's non-background share.
	await process_frame
	await RenderingServer.frame_post_draw
	var empty: Image = get_root().get_texture().get_image()
	_background = empty.get_pixel(empty.get_width() / 2, empty.get_height() / 2)
	empty.save_png(output_dir.path_join("empty_reference.png"))

	# Start on scene A and let a few normal frames render before the tap.
	var first: Node = (load(SCENE_A) as PackedScene).instantiate()
	get_root().add_child(first)
	current_scene = first
	for index: int in range(3):
		await process_frame
	await RenderingServer.frame_post_draw
	_record(get_root().get_texture().get_image(), output_dir)

	# One tap, then capture every drawn frame until the reveal is over.
	router.go_to(SCENE_B, {"proof": "capture"})
	var idle_frames: int = 0
	while idle_frames < SETTLE_FRAMES:
		await RenderingServer.frame_post_draw
		_record(get_root().get_texture().get_image(), output_dir)
		if router.is_transitioning():
			idle_frames = 0
		else:
			idle_frames += 1

	_write_strip(output_dir)
	var min_share: float = 1.0
	var first_share: float = 1.0
	var min_index: int = 0
	for index: int in range(_shares.size()):
		if _shares[index] < min_share:
			min_share = _shares[index]
			min_index = index
		if index == 0:
			first_share = _shares[index]

	var report: Dictionary = {
		"background": "#" + _background.to_html(false),
		"frame_count": _images.size(),
		"min_share": min_share,
		"min_share_frame": min_index,
		"first_share": first_share,
		"strip": output_dir.path_join("strip.png"),
		"shares": _shares,
	}
	var report_file: FileAccess = FileAccess.open(output_dir.path_join("report.json"), FileAccess.WRITE)
	if report_file != null:
		report_file.store_string(JSON.stringify(report, "  "))
		report_file.close()

	print("router_capture: frames=%d background=%s min_share=%.3f at frame %d" % [
		_images.size(),
		"#" + _background.to_html(false),
		min_share,
		min_index,
	])
	print("router_capture: strip=%s" % output_dir.path_join("strip.png"))
	if min_share < MIN_SHARE:
		push_error("router_capture: a frame dipped to %.3f non-background share (empty frame?)" % min_share)
		quit(1)
		return
	print("router_capture: PASS (no empty frame)")
	quit(0)


func _record(image: Image, output_dir: String) -> void:
	var index: int = _images.size()
	var save_error: Error = image.save_png(output_dir.path_join("frame_%03d.png" % index))
	if save_error != OK:
		push_error("Could not save frame %d: %s" % [index, error_string(save_error)])
	_images.append(image)
	var share: float = _non_background_share(image)
	_shares.append(share)
	print("frame=%02d share=%.3f" % [index, share])


## Share of sampled pixels whose colour differs from the empty viewport.
func _non_background_share(image: Image) -> float:
	var small: Image = image.duplicate() as Image
	small.resize(THUMB_WIDTH, THUMB_HEIGHT, Image.INTERPOLATE_NEAREST)
	var different: int = 0
	var total: int = 0
	for y: int in range(0, small.get_height(), SAMPLE_STEP):
		for x: int in range(0, small.get_width(), SAMPLE_STEP):
			total += 1
			var pixel: Color = small.get_pixel(x, y)
			if _color_distance(pixel, _background) > 0.06:
				different += 1
	return float(different) / float(total)


func _color_distance(a: Color, b: Color) -> float:
	return maxf(
		maxf(absf(a.r - b.r), absf(a.g - b.g)),
		maxf(absf(a.b - b.b), absf(a.a - b.a))
	)


func _write_strip(output_dir: String) -> void:
	if _images.is_empty():
		return
	var strip: Image = Image.create(_images.size() * THUMB_WIDTH, THUMB_HEIGHT, false, Image.FORMAT_RGB8)
	for index: int in range(_images.size()):
		var thumb: Image = _images[index].duplicate() as Image
		thumb.resize(THUMB_WIDTH, THUMB_HEIGHT, Image.INTERPOLATE_BILINEAR)
		thumb.convert(Image.FORMAT_RGB8)
		strip.blit_rect(thumb, Rect2i(0, 0, THUMB_WIDTH, THUMB_HEIGHT), Vector2i(index * THUMB_WIDTH, 0))
	var error: Error = strip.save_png(output_dir.path_join("strip.png"))
	if error != OK:
		push_error("Could not save strip: %s" % error_string(error))

	var lines: PackedStringArray = PackedStringArray()
	for index: int in range(_shares.size()):
		lines.append("%d %.4f" % [index, _shares[index]])
	var file: FileAccess = FileAccess.open(output_dir.path_join("shares.txt"), FileAccess.WRITE)
	if file != null:
		file.store_string("\n".join(lines) + "\n")
		file.close()
