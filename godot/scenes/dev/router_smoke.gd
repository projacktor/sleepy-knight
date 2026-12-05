extends SceneTree
## Headless contract test for SceneRouter.
##
## Run:
##   godot --headless --path godot --script res://scenes/dev/router_smoke.gd
##
## Covers: go_to loads and swaps, a second go_to during the transition is
## ignored, params reach the target before it enters the tree, back() returns,
## dismiss_to clears history only for a valid, idle transition, a missing route
## stays put, and every sampled frame has exactly one current scene.

const SCENE_A: String = "res://scenes/dev/router_test_a.tscn"
const SCENE_B: String = "res://scenes/dev/router_test_b.tscn"
const MISSING: String = "res://scenes/dev/__missing_router_target.tscn"
const TRANSITION_TIMEOUT_MS: int = 5000

var _router: SceneRouterNode
var _checks: int = 0
var _failures: Array[String] = []
var _started: Array[String] = []
var _changed: Array[Dictionary] = []
var _samples: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_router = get_root().get_node_or_null("SceneRouter") as SceneRouterNode
	if _router == null:
		push_error("router_smoke: SceneRouter autoload is missing from project.godot")
		quit(1)
		return
	_router.transition_started.connect(_on_transition_started)
	_router.scene_changed.connect(_on_scene_changed)

	# Start from scene A, the way the real project starts from main.tscn.
	var first: Node = (load(SCENE_A) as PackedScene).instantiate()
	get_root().add_child(first)
	current_scene = first
	await process_frame

	_check(not _router.is_transitioning(), "router starts idle")
	_check(current_scene == first, "test scene A is the current scene")
	_check_route_table()

	# --- go_to preloads and swaps; params arrive before the tree ---
	_router.go_to(SCENE_B, {"from": "smoke", "hp": 5})
	_check(_router.is_transitioning(), "go_to starts a transition")
	_check(_started.size() == 1 and _started[0] == SCENE_B, "transition_started reports the target")

	# A double tap during the transition must be ignored, not queued.
	_router.go_to(SCENE_A, {"ignored": true})
	_check(_router.is_transitioning(), "router is still transitioning after a second tap")
	_check(_started.size() == 1, "a second go_to during the transition is ignored")
	_router.dismiss_to(SCENE_A)
	_check(_started.size() == 1 and _router.can_go_back(), "dismiss_to during a transition preserves history")

	var first_finished: bool = await _await_transition()
	_check(first_finished, "first transition finishes")
	await process_frame

	var second: Node = current_scene
	_check(second != null and second.scene_file_path == SCENE_B, "current scene swapped to B")
	_check(_changed.size() == 1, "scene_changed fired exactly once")
	if _changed.size() == 1:
		_check(String(_changed[0].get("path", "")) == SCENE_B, "scene_changed carries the scene path")
		var payload: Dictionary = _changed[0].get("params", {}) as Dictionary
		_check(int(payload.get("hp", 0)) == 5, "scene_changed carries the params")
	if second != null:
		_check(bool(second.get("setup_called")), "target setup() was called")
		_check(not bool(second.get("was_in_tree_at_setup")), "setup() ran before the scene entered the tree")
		var received_raw: Variant = second.get("received_params")
		var received: Dictionary = received_raw if received_raw is Dictionary else {}
		_check(String(received.get("from", "")) == "smoke", "params reached the target")
		_check(int(received.get("hp", 0)) == 5, "numeric params reached the target")
	_check(not is_instance_valid(first), "the outgoing scene was freed")
	_check(_router.current_path() == SCENE_B, "router remembers the current path")
	_check(_router.can_go_back(), "router exposes its available back history")

	# --- back() pops the history entry, and does not grow the stack ---
	var started_before_back: int = _started.size()
	_router.back()
	_check(_router.is_transitioning(), "back() starts a transition")
	var back_finished: bool = await _await_transition()
	_check(back_finished, "back transition finishes")
	await process_frame

	var back_scene: Node = current_scene
	_check(back_scene != null and back_scene.scene_file_path == SCENE_A, "back() returns to scene A")
	_check(_started.size() == started_before_back + 1, "back() emits transition_started")
	if back_scene != null:
		_check(bool(back_scene.get("setup_called")), "back() also calls setup() on the target")
		var back_raw: Variant = back_scene.get("received_params")
		var back_params: Dictionary = back_raw if back_raw is Dictionary else {}
		_check(back_params.is_empty(), "scene A receives the params it was opened with")
	_check(not _router.can_go_back(), "back() empties the router history")

	# --- a missing route logs one error and leaves the screen alone ---
	var before_missing: Node = current_scene
	var started_before_missing: int = _started.size()
	var changed_before_missing: int = _changed.size()
	_router.go_to(MISSING)
	_check(not _router.is_transitioning(), "a missing route does not start a transition")
	_check(current_scene == before_missing, "a missing route stays on the current scene")
	_check(_started.size() == started_before_missing, "a missing route emits no transition_started")
	_check(_changed.size() == changed_before_missing, "a missing route emits no scene_changed")

	_router.go_to(SCENE_B)
	_check(await _await_transition() and _router.can_go_back(), "dismiss_to starts with prior history")
	_router.dismiss_to(MISSING)
	_check(not _router.is_transitioning() and _router.can_go_back() and _router.current_path() == SCENE_B,
		"dismiss_to a missing scene preserves the current scene and history")
	_router.dismiss_to(SCENE_A, {"from": "dismiss"})
	_check(await _await_transition() and _router.current_path() == SCENE_A, "dismiss_to swaps to the target")
	_check(current_scene.get("received_params") == {"from": "dismiss"}, "dismiss_to passes params to the target")
	_check(not _router.can_go_back(), "dismiss_to clears history without pushing the replaced scene")

	# --- frame sampling happened at least once during each transition ---
	_check(_samples > 10, "sampled the scene tree across the transitions (%d frames)" % _samples)

	print("router_smoke: %d checks, %d failures" % [_checks, _failures.size()])
	if _failures.is_empty():
		print("router_smoke: PASS")
		quit(0)
	else:
		for failure: String in _failures:
			print("  FAIL: " + failure)
		print("router_smoke: FAILED")
		quit(1)


func _await_transition() -> bool:
	var deadline: int = Time.get_ticks_msec() + TRANSITION_TIMEOUT_MS
	while _router.is_transitioning() and Time.get_ticks_msec() < deadline:
		_sample_tree()
		await process_frame
	return not _router.is_transitioning()


## Every sampled frame must have exactly one screen: the router swaps old and
## new synchronously, so an in-between frame would mean a visible empty frame.
func _sample_tree() -> void:
	_samples += 1
	var scene: Node = current_scene
	_expect_silent(scene != null, "a sampled frame had no current scene")
	if scene != null:
		_expect_silent(scene.is_inside_tree(), "the current scene was outside the tree")
	var screen_count: int = 0
	for child: Node in get_root().get_children():
		if child == _router:
			continue
		if child is Control or child is Node2D:
			screen_count += 1
	_expect_silent(screen_count == 1, "a sampled frame had %d screens instead of 1" % screen_count)


func _check_route_table() -> void:
	_check(Routes.SCENES.size() == 19, "route table lists all 19 screens")
	_check(Routes.scene_path(Routes.ONBOARDING) == "res://scenes/onboarding/Onboarding.tscn", "Onboarding route resolves")
	_check(Routes.scene_path(Routes.HERO_CEREMONY) == "res://scenes/ceremony/HeroCeremony.tscn", "HeroCeremony route resolves")
	_check(Routes.scene_path(Routes.MORNING_CHAT) == "res://scenes/morning/MorningChat.tscn", "MorningChat route resolves")
	_check(Routes.scene_path(Routes.GUIDE) == "res://scenes/guide/Guide.tscn", "Guide route resolves")
	_check(Routes.scene_path(Routes.ART_GALLERY) == "res://scenes/art_gallery/ArtGallery.tscn", "ArtGallery route resolves")
	_check(Routes.scene_path(Routes.JOURNEY) == "res://scenes/journey/JourneyStage.tscn", "Journey route resolves")
	_check(Routes.scene_path(Routes.LUMA_TUTORIAL) == "res://scenes/tutorial/LumaTutorial.tscn", "LumaTutorial route resolves")
	_check(Routes.scene_path(&"no_such_route").is_empty(), "an unknown route resolves to an empty path")


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("  ok: " + message)
	elif not _failures.has(message):
		_failures.append(message)
		print("  FAIL: " + message)


func _expect_silent(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		return
	if not _failures.has(message):
		_failures.append(message)
		print("  FAIL: " + message)


func _on_transition_started(target: String) -> void:
	_started.append(target)


func _on_scene_changed(scene_path: String, params: Dictionary) -> void:
	_changed.append({"path": scene_path, "params": params.duplicate(true)})
