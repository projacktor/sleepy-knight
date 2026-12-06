extends SceneTree


func _initialize() -> void:
	_capture.call_deferred()


func _capture() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() not in [3, 4]:
		push_error("Usage: -- <hero_type> <hp> <absolute_output_png> [elapsed_ms]")
		quit(2)
		return
	var stage := (load("res://scenes/journey/JourneyStage.tscn") as PackedScene).instantiate() as JourneyStage
	stage.hero_type = args[0]
	stage.hp = int(args[1])
	root.add_child(stage)
	current_scene = stage
	await process_frame
	var carousel := stage.get_carousel()
	var elapsed := int(args[3]) if args.size() == 4 else 0
	carousel.set_process(false)
	carousel._scroll_to(elapsed)
	var hero := carousel.get_node("Hero") as AnimatedSprite2D
	hero.pause()
	var frames := hero.sprite_frames
	hero.frame = int(elapsed * frames.get_animation_speed(&"default") / 1000.0) % frames.get_frame_count(&"default")
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.save_png(args[2]) != OK:
		push_error("Could not capture JourneyStage to " + args[2])
		quit(1)
		return
	print("journey_screenshot %s %s elapsed=%d ms" % [args[2], image.get_size(), elapsed])
	quit(0)
