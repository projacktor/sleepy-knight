extends RefCounted

var tree: SceneTree
var directory: String
var failures := 0
var count := 0

func _init(scene_tree: SceneTree, folder: String) -> void:
	tree = scene_tree
	directory = folder

func check(ok: bool, label: String) -> bool:
	count += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", label)
	return ok

func stop_root_music() -> void:
	var audio := tree.root.get_node_or_null("AudioService") as AudioService
	if audio != null:
		audio.bind_game_state(null)
		audio.stop_music()

func script_at(path: String) -> Script:
	if not check(ResourceLoader.exists(path), "service available: " + path): return null
	var script := load(path) as Script
	return script if check(script != null and script.can_instantiate(), "service loads: " + path) else null
