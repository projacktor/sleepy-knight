extends SceneTree
## Screenshot harness for the Luma tutorial. Opens the dev scene on a real
## window (Xvfb, software GL — see README.md) and saves
## get_root().get_texture().get_image() after every step and the final states.
##
##   DISPLAY=:98 LIBGL_ALWAYS_SOFTWARE=1 godot --path godot \
##       --script res://scenes/tutorial/_dev/capture_shots.gd
##
## Saves step1.png step2.png step3.png final_got_it.png final_skipped.png into
## $HOME/../Projects/hack/advx26/refs/godot_tutorial/ (outside the repository).

const DEV_SCENE: PackedScene = preload("res://scenes/tutorial/_dev/TutorialDev.tscn")
const OUT_DIR := "/home/projacktor/Projects/hack/advx26/refs/godot_tutorial"
const LANGUAGE_RUSSIAN := 1
const LANGUAGE_CHINESE := 3

var _shot := 0


func _initialize() -> void:
	_run()


func _run() -> void:
	DisplayServer.window_set_size(Vector2i(1080, 1920))
	await process_frame

	var dev := DEV_SCENE.instantiate()
	root.add_child(dev)
	await process_frame
	var tutorial := dev.get_node(^"Tutorial") as LumaTutorial

	# Walk the three steps; capture each once Luma finished typing the line
	# (she is back to her blink pose then).
	for step in 3:
		await _wait_revealed(tutorial)
		await create_timer(0.4).timeout
		_save("step%d.png" % (step + 1))
		if step < 2:
			tutorial.next_pressed() # same code path as the Next button
			await process_frame

	tutorial.next_pressed() # step 3 button reads "Got it" -> finished(false)
	await create_timer(0.5).timeout
	_save("final_got_it.png")

	# Skip path: a fresh dev scene, Skip immediately -> finished(skipped=true)
	var dev2 := DEV_SCENE.instantiate()
	root.add_child(dev2)
	await process_frame
	var tutorial2 := dev2.get_node(^"Tutorial") as LumaTutorial
	tutorial2.skip_pressed()
	await create_timer(0.5).timeout
	_save("final_skipped.png")

	var locale := root.get_node(^"Locale")
	var original_language := int(locale.call("get_language"))
	locale.call("set_language", LANGUAGE_RUSSIAN)
	var dev_ru := DEV_SCENE.instantiate()
	root.add_child(dev_ru)
	await process_frame
	var tutorial_ru := dev_ru.get_node(^"Tutorial") as LumaTutorial
	await _wait_revealed(tutorial_ru)
	await create_timer(0.4).timeout
	_save("step1_ru.png")

	locale.call("set_language", LANGUAGE_CHINESE)
	var dev_zh := DEV_SCENE.instantiate()
	root.add_child(dev_zh)
	await process_frame
	var tutorial_zh := dev_zh.get_node(^"Tutorial") as LumaTutorial
	await _wait_revealed(tutorial_zh)
	await create_timer(0.4).timeout
	_save("step1_zh_Hans.png")
	locale.call("set_language", original_language)

	print("capture_shots: wrote %d screenshots to %s" % [_shot, OUT_DIR])
	quit()


func _wait_revealed(tutorial: LumaTutorial) -> void:
	while tutorial.is_revealing():
		await create_timer(0.2).timeout


func _save(file_name: String) -> void:
	var image := root.get_texture().get_image()
	var path := OUT_DIR.path_join(file_name)
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	var err := image.save_png(path)
	if err != OK:
		push_error("capture_shots: cannot save %s (error %d)" % [path, err])
		quit(1)
	_shot += 1
	print("capture_shots: saved ", path)
