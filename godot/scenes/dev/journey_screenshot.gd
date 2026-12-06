extends SceneTree


func _initialize() -> void:
	call_deferred("_capture")


func _capture() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	if arguments.size() != 3:
		push_error("Usage: -- <hero_type> <hp> <absolute_output_png>")
		quit(2)
		return

	var hero_type: String = arguments[0]
	var hp: int = int(arguments[1])
	var output_path: String = arguments[2]
	var error: Error = change_scene_to_file("res://scenes/main.tscn")
	if error != OK:
		push_error("Could not load the dev Journey launcher: %s" % error_string(error))
		quit(1)
		return

	for frame_index: int in range(10):
		await process_frame

	var launcher: Node = current_scene
	
	if launcher == null:
		push_error("Journey screenshot unavailable: the main scene routed away (a clean profile opens the Oracle).")
		quit(1)
		return
	var stage: JourneyStage = launcher.get_node_or_null("JourneyStage") as JourneyStage
	if stage == null:
		push_error("Journey screenshot unavailable: the main scene has no JourneyStage; a clean profile routes to the Oracle.")
		quit(1)
		return
	stage.hero_type = hero_type
	stage.hp = hp
	launcher.get_node("DevRow").visible = false
	for frame_index: int in range(2):
		await process_frame

	var image: Image = get_root().get_texture().get_image()
	var save_error: Error = image.save_png(output_path)
	if save_error != OK:
		push_error("Could not save screenshot %s: %s" % [output_path, error_string(save_error)])
		quit(1)
		return

	print("journey_screenshot path=%s size=%dx%d hero=%s hp=%d" % [
		output_path,
		image.get_width(),
		image.get_height(),
		hero_type,
		hp,
	])
	quit(0)
