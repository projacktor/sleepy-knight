class_name SceneRouterNode
extends Node
## The one way screens travel in the Godot port.
##
## Reference: src/ui/screenTransition.tsx (React Native). There the cloud
## curtain runs a 450 ms leg in, calls router.push/replace while the screen is
## fully covered, then 450 ms out. Here the same idea is split into a shorter
## cover leg, a hold while ResourceLoader finishes a threaded preload, a short
## settle after the swap, and a reveal leg. The swap itself is synchronous:
## the new scene is added and the old one is removed inside one frame, so no
## frame is ever drawn with no scene. The curtain (res://assets/backgrounds/
## cloud_curtain.png) is the only thing the player sees move.
##
## Screens navigate through go_to(), back(), or dismiss_to(). In particular,
## change_scene_to_file() is not used for routed screens because it frees the
## old scene in its own frame and cannot preload.
##
## Why SceneRouterNode and not class_name SceneRouter: Godot rejects a global
## class that hides an autoload singleton with the same name. The autoload is
## still called SceneRouter, which is what screens use; the class name only
## exists so typed code and tests can name the type.

signal transition_started(target: String)
signal scene_changed(scene_path: String, params: Dictionary)
signal transition_finished(target: String)

const COVER_SECONDS: float = 0.14
const MIN_HOLD_SECONDS: float = 0.04
const SETTLE_SECONDS: float = 0.05
const REVEAL_SECONDS: float = 0.14

## Same geometry as WipePanel in screenTransition.tsx: the curtain is taller
## than the viewport and at least 1.75 screens wide, so it covers the whole
## display at the middle of the sweep.
const CURTAIN_ASPECT: float = 2.0
const CURTAIN_HEIGHT_FACTOR: float = 1.02
const CURTAIN_WIDTH_FACTOR: float = 1.75

enum State { IDLE, COVER, HOLD, SETTLE, REVEAL }
enum LoadStatus { PENDING, READY, FAILED }

@onready var _layer: CanvasLayer = $TransitionLayer
@onready var _curtain: TextureRect = $TransitionLayer/Curtain

var _state: State = State.IDLE
var _elapsed: float = 0.0
var _hold_elapsed: float = 0.0

var _pending_path: String = ""
var _pending_params: Dictionary = {}
var _loaded_scene: PackedScene = null
var _restore_entry: Dictionary = {}

var _viewport_size: Vector2 = Vector2(360.0, 640.0)
var _curtain_width: float = 700.0
var _curtain_height: float = 652.8
var _curtain_covered_x: float = 0.0
var _curtain_progress: float = 0.0

## Previously visited screens, newest last. go_to() pushes the screen it leaves;
## back() pops so back-from-back never grows the stack.
var _history: Array[Dictionary] = []
var _current_path: String = ""
var _current_params: Dictionary = {}
var _pending_deep_link: String = ""


func _ready() -> void:
	# A transition must keep running even if a screen pauses the tree.
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	_layer.visible = false
	_curtain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_update_layout()
	get_viewport().size_changed.connect(_update_layout)
	call_deferred("_bind_native_sync")


## Navigate to a scene path (prefer Routes.SCENES constants).
## `replace` mirrors expo-router's replace: no history entry is pushed.
func go_to(scene_path: String, params: Dictionary = {}, replace: bool = false) -> void:
	if _state != State.IDLE:
		# Double-tap guard: a second tap during the curtain is ignored.
		return
	if not _scene_exists(scene_path):
		return
	if not replace:
		var entry: Dictionary = _current_entry()
		if not entry.is_empty():
			_history.push_back(entry)
	_start_transition(scene_path, params, {})


## Navigate to `scene_path` with `replace = true` and clear back-stack history
## (mirrors expo-router's `dismissTo`).
func dismiss_to(scene_path: String, params: Dictionary = {}) -> void:
	if is_transitioning() or not _scene_exists(scene_path):
		return
	_history.clear()
	_start_transition(scene_path, params, {})


## Return to the screen the router previously left. Logs and stays put when
## there is nowhere to go back to.
func back() -> void:
	if _state != State.IDLE:
		return
	if _history.is_empty():
		push_warning("SceneRouter: back() with no history; staying on the current scene.")
		return
	var entry: Dictionary = _history.pop_back()
	var path: String = String(entry.get("path", ""))
	if not _scene_exists(path):
		_history.push_back(entry)
		return
	var params: Dictionary = entry.get("params", {}) as Dictionary
	# Replace, not push: moving back must not add another history entry. If the
	# load fails mid-transition the entry is restored in _abort().
	_start_transition(path, params, entry)


func is_transitioning() -> bool:
	return _state != State.IDLE


## Path of the scene the router last swapped in ("" until the first go_to).
func current_path() -> String:
	return _current_path


func can_go_back() -> bool:
	return not _history.is_empty()


func _scene_exists(scene_path: String) -> bool:
	if ResourceLoader.exists(scene_path):
		return true
	push_error("SceneRouter: scene not found: %s (staying on the current scene)" % scene_path)
	return false


func _current_entry() -> Dictionary:
	var path: String = _current_path
	if path.is_empty():
		var scene: Node = get_tree().current_scene
		if scene != null:
			path = scene.scene_file_path
	if path.is_empty():
		return {}
	return {"path": path, "params": _current_params.duplicate(true)}


func _start_transition(scene_path: String, params: Dictionary, restore_entry: Dictionary) -> void:
	_pending_path = scene_path
	_pending_params = params.duplicate(true)
	_restore_entry = restore_entry
	_loaded_scene = null
	var error: Error = ResourceLoader.load_threaded_request(scene_path, "PackedScene")
	if error != OK:
		push_error("SceneRouter: could not start loading %s: %s" % [scene_path, error_string(error)])
		if not restore_entry.is_empty():
			_history.push_back(restore_entry)
		_reset()
		return
	_state = State.COVER
	_elapsed = 0.0
	_hold_elapsed = 0.0
	_update_layout()
	_apply_curtain(0.0)
	_layer.visible = true
	_curtain.mouse_filter = Control.MOUSE_FILTER_STOP
	set_process(true)
	transition_started.emit(scene_path)


func _process(delta: float) -> void:
	match _state:
		State.COVER:
			_elapsed += delta
			var progress: float = clampf(_elapsed / COVER_SECONDS, 0.0, 1.0)
			_apply_curtain(progress)
			if progress >= 1.0:
				_apply_curtain(1.0)
				_state = State.HOLD
				_hold_elapsed = 0.0
		State.HOLD:
			# The current scene keeps rendering and animating here; we only poll
			# the threaded request. The swap waits for both a finished load and a
			# minimum hold, so a slow preload just keeps the curtain covered.
			_hold_elapsed += delta
			var status: LoadStatus = _poll_load()
			if status == LoadStatus.FAILED:
				_abort()
				return
			if status == LoadStatus.READY and _hold_elapsed >= MIN_HOLD_SECONDS:
				_commit_swap()
				_state = State.SETTLE
				_elapsed = 0.0
		State.SETTLE:
			# Keep the curtain fully covering for a few frames after the swap so
			# the incoming scene paints at least once before it is revealed.
			_elapsed += delta
			if _elapsed >= SETTLE_SECONDS:
				_state = State.REVEAL
				_elapsed = 0.0
		State.REVEAL:
			_elapsed += delta
			var progress: float = clampf(_elapsed / REVEAL_SECONDS, 0.0, 1.0)
			_apply_curtain(1.0 + progress)
			if progress >= 1.0:
				_finish()


func _poll_load() -> LoadStatus:
	if _loaded_scene != null:
		return LoadStatus.READY
	var status: ResourceLoader.ThreadLoadStatus = ResourceLoader.load_threaded_get_status(_pending_path)
	match status:
		ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return LoadStatus.PENDING
		ResourceLoader.THREAD_LOAD_LOADED:
			var resource: Resource = ResourceLoader.load_threaded_get(_pending_path)
			_loaded_scene = resource as PackedScene
			if _loaded_scene == null:
				return LoadStatus.FAILED
			return LoadStatus.READY
		_:
			return LoadStatus.FAILED


func _commit_swap() -> void:
	if _loaded_scene == null:
		_abort()
		return
	var instance: Node = _loaded_scene.instantiate()
	# Params are handed over before the scene enters the tree: a screen reads
	# setup(params) instead of guessing why it was opened from global state.
	if instance.has_method("setup"):
		instance.call("setup", _pending_params)
	var tree: SceneTree = get_tree()
	var root: Window = tree.root
	var old_scene: Node = tree.current_scene
	# Add and reparent inside the same frame. No await happens between these
	# lines, so the tree never renders a frame without exactly one screen.
	root.add_child(instance)
	tree.current_scene = instance
	_current_path = _pending_path
	_current_params = _pending_params.duplicate(true)
	if old_scene != null and old_scene != instance:
		root.remove_child(old_scene)
		old_scene.queue_free()
	scene_changed.emit(_current_path, _current_params.duplicate(true))


func _abort() -> void:
	push_error("SceneRouter: failed to load %s; staying on the current scene." % _pending_path)
	if not _restore_entry.is_empty():
		_history.push_back(_restore_entry)
	_finish()


func _finish() -> void:
	var target: String = _pending_path
	_reset()
	transition_finished.emit(target)
	if not _pending_deep_link.is_empty():
		var uri := _pending_deep_link
		_pending_deep_link = ""
		_on_deep_link(uri)


func _reset() -> void:
	_state = State.IDLE
	_elapsed = 0.0
	_hold_elapsed = 0.0
	_pending_path = ""
	_pending_params = {}
	_restore_entry = {}
	_loaded_scene = null
	_layer.visible = false
	_curtain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)


func _update_layout() -> void:
	_viewport_size = get_viewport().get_visible_rect().size
	if _viewport_size.x <= 0.0 or _viewport_size.y <= 0.0:
		return
	_curtain_height = _viewport_size.y * CURTAIN_HEIGHT_FACTOR
	_curtain_width = maxf(_curtain_height * CURTAIN_ASPECT, _viewport_size.x * CURTAIN_WIDTH_FACTOR)
	_curtain_covered_x = -(_curtain_width - _viewport_size.x) * 0.5
	_curtain.size = Vector2(_curtain_width, _curtain_height)
	_apply_curtain(_curtain_progress)


## progress 0 = fully offscreen left, 1 = fully covering, 2 = fully offscreen
## right. Mirrors the two linear legs of WipePanel.
func _apply_curtain(progress: float) -> void:
	_curtain_progress = progress
	var y: float = -(_curtain_height - _viewport_size.y) * 0.5
	var x: float
	if progress <= 1.0:
		x = lerpf(-_curtain_width, _curtain_covered_x, progress)
	else:
		x = lerpf(_curtain_covered_x, _viewport_size.x, progress - 1.0)
	_curtain.position = Vector2(x, y)


func _bind_native_sync() -> void:
	var sync := get_node_or_null("/root/NativeSync")
	if sync != null and not sync.is_connected(&"deep_link_requested", _on_deep_link):
		sync.connect(&"deep_link_requested", _on_deep_link)


func _on_deep_link(uri: String) -> void:
	if is_transitioning():
		_pending_deep_link = uri
		return
	var route: StringName
	match uri:
		"eightbitsleep://home", "eightbitsleep://evening":
			route = Routes.START_HOME
		"eightbitsleep://morning":
			route = Routes.MORNING
		"eightbitsleep://settings":
			route = Routes.SETTINGS
		_:
			return
	go_to(Routes.scene_path(route), {}, true)
