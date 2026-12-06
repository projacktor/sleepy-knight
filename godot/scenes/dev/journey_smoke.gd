extends SceneTree

const HERO_TYPES: Array[String] = [
	"monk", "ranger", "druid", "rogue", "knight",
	"paladin", "ninja", "mage", "warlock",
]
const TILE_IDS := ["01", "02", "08", "04", "05"]
const SOIL_Y := 880
const GRASS_BAND := Vector2i(840, 856)

var failed := false


func _init() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> bool:
	if not condition:
		push_error(message)
		failed = true
	return condition


func _run() -> void:
	var stage := (load("res://scenes/journey/JourneyStage.tscn") as PackedScene).instantiate() as JourneyStage
	root.add_child(stage)
	var carousel := stage.get_carousel()
	carousel.set_process(false)
	var tiles := carousel.find_children("Tile_*", "TextureRect", false, false)
	if not _check(tiles.size() == 10, "Expected two complete copies of the forest"):
		quit(1)
		return
	for id: String in TILE_IDS:
		_check_terrain(id)
	for height: int in [640, 800]:
		root.size = Vector2i(360, height)
		await process_frame
		stage.size = Vector2(360, height)
		stage._layout()
		var top := stage.get_node("TopHud") as Control
		var dock := stage.get_node("Dock") as Control
		_check(top.size.y > 0 and top.position.y < carousel.position.y and carousel.position.y < dock.position.y,
			"Expected HUD, forest and dock in order at height %d" % height)
		_check(carousel.position.x == 0 and carousel.size.x == stage.size.x and carousel.clip_contents,
			"Scrolling forest must cover and clip to the viewport, including the loop wrap")
		_check_scroll(carousel, tiles)
		_check_boots(stage, tiles[0])
		carousel.size.y += 0.375
		_check_scroll(carousel, tiles)
	stage.queue_free()
	await process_frame
	print("journey_smoke ", "FAILED" if failed else "OK")
	quit(1 if failed else 0)


func _read_png(path: String) -> Image:
	var image := Image.new()
	var error := image.load_png_from_buffer(FileAccess.get_file_as_bytes(path))
	_check(error == OK, "Cannot decode " + path)
	return image


func _check_terrain(id: String) -> void:
	var tile := _read_png("res://assets/journey/tiles/tile_%s.png" % id)
	if not _check(tile.get_size() == Vector2i(1024, 1024), "Missing 1024px tile " + id): return
	var ground := tile.get_region(Rect2i(0, GRASS_BAND.x, 1024, 1024 - GRASS_BAND.x))
	_check(ground.detect_alpha() == Image.ALPHA_NONE, "Translucent grass or soil on tile " + id)
	var grass := 0
	for x: int in range(0, 1024, 4):
		var p := tile.get_pixel(x, (GRASS_BAND.x + GRASS_BAND.y) >> 1)
		if p.g8 > p.b8 + 6 and p.g8 >= p.r8 - 5: grass += 1
	_check(grass > 128, "Walking surface is not predominantly turf on tile " + id)
	var first_soil := -1
	for y: int in range(GRASS_BAND.x, SOIL_Y + 6):
		var warm := 0
		for x: int in range(0, 1024, 4):
			var p := tile.get_pixel(x, y)
			if p.r8 > p.g8 + 6 and p.g8 >= p.b8 - 4 and p.r8 > 25:
				warm += 1
		if warm > 0.35 * 256:
			first_soil = y
			break
	_check(absi(first_soil - SOIL_Y) <= 4, "Soil line not aligned on tile %s: %d" % [id, first_soil])


func _seek(carousel: JourneyCarousel, elapsed: int) -> void:
	carousel._start_ticks_msec = Time.get_ticks_msec() - elapsed
	carousel._process(0)


func _check_scroll(carousel: JourneyCarousel, tiles: Array[Node]) -> void:
	var aligned := true
	var stable := true
	var continuous := true
	for join: int in range(1, 6):
		var boundary := join * 10000
		_seek(carousel, boundary - 8)
		var crossing: TextureRect = tiles[join]
		var before := crossing.position.x
		_seek(carousel, boundary + 8)
		if join == 5: crossing = tiles[0]
		continuous = continuous and absf(before) <= 1 and absf(crossing.position.x) <= 1 \
			and absf(crossing.position.x - before) <= 2
		for i: int in tiles.size():
			var tile: TextureRect = tiles[i]
			stable = stable and tile.texture.resource_path.get_file() == "tile_%s.png" % TILE_IDS[i % 5]
			aligned = aligned and tile.position == tile.position.round() and tile.size.x == ceilf(carousel.size.y)
			if i > 0:
				var previous: TextureRect = tiles[i - 1]
				aligned = aligned and previous.get_rect().end.x == tile.position.x
	_check(stable, "Forest textures changed at a 10 second boundary")
	_check(aligned, "Tile edges are not on touching whole pixels at height %f" % carousel.size.y)
	_check(continuous, "Scroll skipped a tile or jumped across the 50 second wrap")


func _check_boots(stage: JourneyStage, tile: TextureRect) -> void:
	var hero := stage.get_carousel().get_node("Hero") as AnimatedSprite2D
	for type: String in HERO_TYPES:
		stage.hero_type = type
		var frames := hero.sprite_frames
		if not _check(frames != null and frames.get_frame_count(&"default") == 8, "Missing eight walk frames for " + type):
			continue
		var first := frames.get_frame_texture(&"default", 0) as AtlasTexture
		var sheet := _read_png(first.atlas.resource_path)
		for i: int in frames.get_frame_count(&"default"):
			var frame := frames.get_frame_texture(&"default", i) as AtlasTexture
			var boot_edge := sheet.get_region(Rect2i(frame.region)).get_used_rect().end.y
			var sole_y := hero.position.y + (boot_edge - frame.region.size.y * 0.5) * hero.scale.y
			var terrain_y := (sole_y - tile.position.y) * tile.texture.get_height() / tile.size.y
			if boot_edge != 244 or terrain_y <= GRASS_BAND.x or terrain_y >= GRASS_BAND.y:
				_check(false, "%s frame %d: boot edge %d lands at tile y=%.2f outside grass" % [type, i, boot_edge, terrain_y])
				break
