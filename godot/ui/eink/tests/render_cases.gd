extends RefCounted

const Demo := preload("res://state/demo_nights.gd")
const SCENE := "res://ui/eink/EinkCard.tscn"
const CARD_SIZE := Vector2i(296, 152)
const ICON_SIZE := Vector2i(40, 40)

func run(t: RefCounted, mock: Node) -> void:
	if not t.check(ResourceLoader.exists(SCENE), "off-screen card scene exists"): return
	var packed := load(SCENE) as PackedScene
	if not t.check(packed != null and packed.can_instantiate(), "card scene loads"): return
	var service := t.tree.root.get_node_or_null("EinkService") as EinkService
	if not t.check(service != null, "root capture service is available"): return
	var host := t.tree.root.get_node_or_null("EinkCardHost") as EinkCardHost
	if not t.check(host != null, "root card host is available"): return
	var game := Demo.playable_game()
	var unmounted := packed.instantiate()
	t.check(await unmounted.render_card_png_base64(game) == "", "unmounted card returns empty without waiting for a frame")
	unmounted.free()
	t.check(await host.render_card_png_base64({}) == "", "no hero has no image")
	if DisplayServer.get_name() == "headless":
		t.check(await host.render_card_png_base64(game) == "" and await host.render_icon_png_base64() == "", "dummy renderer fails closed without hanging")
		if "--render" in OS.get_cmdline_user_args(): t.check(false, "--render requires a real renderer (use Xvfb)")
	else:
		await _proofs(t, host, service, mock, game)
	await t.tree.process_frame

func _proofs(t: RefCounted, host: Node, service: Node, mock: Node, game: Dictionary) -> void:
	var out := OS.get_environment("HOME").path_join(".cache/opencode-scratch/eink_preview")
	if not t.check(DirAccess.make_dir_recursive_absolute(out) == OK, "create PNG preview directory"): return
	var graphs: Array[String] = []
	var locale: Node = t.tree.root.get_node("Locale")
	for tag: String in ["en", "ru", "zh-Hans"]:
		locale._apply(tag, true)
		var data: String = await host.render_card_png_base64(game)
		var image := _decode(t, data, CARD_SIZE, tag)
		if image == null: continue
		t.check(not graphs.has(data), "changing language changes card pixels: " + tag)
		graphs.append(data)
		t.check(_frame(image), "2px full-bleed frame: " + tag)
		var full := _ink_count(image, Rect2i(114, 59, 16, 16))
		var empty := _ink_count(image, Rect2i(228, 59, 16, 16))
		t.check(empty >= 24 and empty < full, "empty heart outline stays visible on white paper")
		t.check(image.save_png(out.path_join("card_" + tag.replace("-", "_") + ".png")) == OK, "save card proof: " + tag)
		var icon: String = await host.render_icon_png_base64()
		var small := _decode(t, icon, ICON_SIZE, "icon " + tag)
		if small != null and tag == "en": t.check(small.save_png(out.path_join("icon_40.png")) == OK, "save icon proof")
	locale._apply("en", true)
	var changed := game.duplicate(true)
	changed.hp = 0
	changed.perfectWeekStreak = 7
	changed.hero = {"type": "warlock", "level": 12}
	var results := {}
	_capture(host, game, "first", results)
	_capture(host, changed, "second", results)
	var until := Time.get_ticks_msec() + 3000
	while results.size() < 2 and Time.get_ticks_msec() < until: await t.tree.process_frame
	t.check(results.size() == 2 and graphs.size() == 3 and results.first == graphs[0] and results.second != results.first, "concurrent captures preserve each caller's hero and stats")
	var key := Crypto.new().generate_random_bytes(16).hex_encode()
	service.set_api_base(mock.origin)
	mock.answer("/capture/image", "", 204)
	mock.answer("/capture/text", "", 204)
	var cfg := {"deviceId": "capture", "apiKey": key}
	t.check(await service.push_hero_card(game, cfg), "registered provider pushes a real card PNG over HTTP")
	if graphs.size() == 3: t.check(mock.calls.back().body.get("image") == graphs[0], "image endpoint receives exact rendered PNG")
	t.check(await service.push_stats_card(game, cfg), "registered provider pushes a real icon over HTTP")
	t.check(_decode(t, str(mock.calls.back().body.get("icon", "")), ICON_SIZE, "posted icon") != null, "text endpoint receives decodable icon")
	print("E-ink proofs: ", out)

func _capture(host: Node, game: Dictionary, key: String, results: Dictionary) -> void:
	results[key] = await host.render_card_png_base64(game)

func _decode(t: RefCounted, base64: String, size: Vector2i, label: String) -> Image:
	if not t.check(not base64.is_empty(), "nonempty PNG: " + label): return null
	var im := Image.new()
	if not t.check(im.load_png_from_buffer(Marshalls.base64_to_raw(base64)) == OK and im.get_size() == size, "PNG format and dimensions: " + label): return null
	var black := 0
	for y in im.get_height():
		for x in im.get_width():
			var pixel := im.get_pixel(x, y)
			if pixel == Color.BLACK: black += 1
			elif pixel != Color.WHITE:
				t.check(false, "non-binary pixel in " + label)
				return null
	t.check(black > 0 and black < size.x * size.y, "exactly two opaque colors: " + label)
	return im

func _ink_count(image: Image, rect: Rect2i) -> int:
	var count := 0
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			if image.get_pixel(x, y) == Color.BLACK: count += 1
	return count

func _frame(im: Image) -> bool:
	for y in im.get_height():
		for x in im.get_width():
			if (x < 2 or y < 2 or x >= im.get_width() - 2 or y >= im.get_height() - 2) and im.get_pixel(x, y) != Color.BLACK: return false
	return im.get_pixel(2, 2) == Color.WHITE
