extends SceneTree

const Types := preload("res://core/types.gd")
const BED := 1784071800000
const WAKE := 1784098800123 # 2026-07-15T07:00:00.123Z
const DAY := 86400000
const WINDOW := {"bedMin": 690, "wakeMin": 1140}
const STATE_DIR := "res://state/"

var sandbox: String
var folder: String
var failures := 0
var total := 0
var nodes: Array[Node] = []
var detail := ""

func _init() -> void:
	sandbox = OS.get_cache_dir().path_join("opencode-scratch/state-save/run-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_recursive_absolute(sandbox) != OK:
		printerr("Cannot create test save root: ", sandbox)
		quit(1)
		return
	root.child_entered_tree.connect(_isolate_autoload)
	_run.call_deferred()

func _isolate_autoload(node: Node) -> void:
	if node.name in [&"SaveService", &"SecureStore"]:
		node.set("base_path", sandbox.path_join("autoloads"))

func _run() -> void:
	print("RESULT  CASE")
	_case("game file: six fields and schema round trip", _game_file)
	_case("game file: corrupt, incomplete and future saves start clean", _corrupt)
	_case("game file: failed replacement preserves last commit", _atomic)
	_case("Mi Fitness: locale and exact 24-hour cache boundary after restart", _mifit_cache)
	_case("Mi Fitness: unlink clears cache and metadata; no credentials in JSON", _mifit_unlink)
	_case("desktop secret store: opaque round trip, allowed keys only and erase", _secure)
	_remove_tree(sandbox)
	print("%d cases passed, %d failed" % [total - failures, failures])
	quit(0 if failures == 0 else 1)

func _case(label: String, body: Callable) -> void:
	total += 1
	folder = sandbox.path_join(str(total))
	detail = ""
	var ok: bool = DirAccess.make_dir_recursive_absolute(folder) == OK and body.call() == true
	for node in nodes:
		node.free()
	nodes.clear()
	if ok:
		print("PASS    ", label)
	else:
		failures += 1
		printerr("FAIL    ", label, " — ", detail)

func _new(file: String, args: Array = []) -> Node:
	var path := STATE_DIR + file + ".gd"
	if not ResourceLoader.exists(path):
		detail = file + " is not implemented"
		return null
	var script: Script = load(path)
	var node: Node = script.callv("new", args)
	if node != null:
		nodes.append(node)
	return node

func _drop(node: Node) -> void:
	nodes.erase(node)
	node.free()

func _remove_tree(dir: String) -> void:
	for child in DirAccess.get_directories_at(dir):
		_remove_tree(dir.path_join(child))
	for file in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(file))
	DirAccess.remove_absolute(dir)

func _expect(actual: Variant, expected: Variant, what: String) -> bool:
	if actual == expected:
		return true
	detail = what + ": expected %s, got %s" % [expected, actual]
	return false

func _initial() -> Dictionary:
	var fields := Types.initial_store()
	fields.erase("hydrated")
	fields.erase("events")
	return fields

func _write_document(text: String) -> void:
	var file := FileAccess.open(folder.path_join("game.json"), FileAccess.WRITE)
	file.store_string(text)
	file.close()

func _game_file() -> bool:
	var service := _new("save_service", [folder])
	if service == null: return false
	var fields := _initial()
	fields.pendingBedTime = 690
	if not _expect(service.save_game(fields), OK, "write"): return false
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("game.json")))
	if not _expect(doc.get("schema_version"), 1, "schema_version"): return false
	doc.erase("schema_version")
	if not _expect(doc, JSON.parse_string(JSON.stringify(fields)), "disk fields"): return false
	_drop(service)
	return _expect(_new("save_service", [folder]).load_game(), fields, "reopened save")

func _corrupt() -> bool:
	var service := _new("save_service", [folder])
	if service == null: return false
	var clean := _initial()
	if not _expect(service.load_game(), clean, "missing file"): return false
	var doc := clean.duplicate(true)
	doc.schema_version = 99
	doc.pendingBedTime = 600
	var cases := ["{truncated", "[]", JSON.stringify(doc)]
	doc.schema_version = 1
	doc.game.equipped = null
	cases.append(JSON.stringify(doc))
	doc.game = clean.game.duplicate(true)
	doc.game.nights = [{"date": "2026-07-15"}]
	cases.append(JSON.stringify(doc))
	for text: String in cases:
		_write_document(text)
		if not _expect(service.load_game(), clean, "invalid document"): return false
	return true

func _atomic() -> bool:
	var service := _new("save_service", [folder])
	if service == null: return false
	var fields := _initial()
	fields.pendingBedTime = 690
	if not _expect(service.save_game(fields), OK, "original write"): return false
	var path := folder.path_join("game.json")
	var original := FileAccess.get_file_as_bytes(path)
	if DirAccess.make_dir_absolute(path + ".tmp") != OK: return false
	fields.pendingBedTime = null
	return service.save_game(fields) != OK and _expect(FileAccess.get_file_as_bytes(path), original, "original after failed write")

func _mifit_cache() -> bool:
	var service := _new("save_service", [folder])
	if service == null: return false
	var store := _new("mifit_state", [service])
	if store == null: return false
	store.hydrate()
	var plan := {"status": "ok", "lumaMessage": "晚安", "plan": {"bedTime": "23:30", "wakeTime": "07:00", "ritualSteps": ["休息"], "reason": "规律"}}
	store.set_sleep_plan(plan, "zh-Hans", WAKE)
	_drop(store)
	store = _new("mifit_state", [service])
	store.hydrate()
	return _expect(store.get_sleep_plan("zh-Hans", WAKE + DAY - 1), plan, "fresh") and _expect(store.get_sleep_plan("ru", WAKE), null, "other locale") and _expect(store.get_sleep_plan("zh-Hans", WAKE + DAY), null, "boundary")

func _mifit_unlink() -> bool:
	var service := _new("save_service", [folder])
	if service == null: return false
	var store := _new("mifit_state", [service])
	if store == null: return false
	store.hydrate()
	store.set_connected("sg", WAKE)
	store.set_last_error("offline")
	store.set_sleep_plan({"status": "no_data", "lumaMessage": "No data"}, "en", WAKE)
	store.set_sleep_plan({"status": "ok", "lumaMessage": "", "session": {}}, "en", WAKE)
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("mifit.json")))
	if not _expect(doc.sleepPlan, {"status": "no_data", "lumaMessage": "No data"}, "cache rejects auth payload"): return false
	_drop(store)
	store = _new("mifit_state", [service])
	store.hydrate()
	if not _expect([store.connected, store.region, store.last_error], [true, "sg", "offline"], "link metadata"): return false
	store.disconnect_meta()
	_drop(store)
	store = _new("mifit_state", [service])
	store.hydrate()
	return _expect([store.connected, store.region, store.saved_at, store.last_error, store.get_sleep_plan("en", WAKE)], [false, null, null, null, null], "unlink")

func _secure() -> bool:
	var store := _new("secure_store", [folder])
	if store == null: return false
	var key: String = store.DOT_API_KEY
	var marker := Crypto.new().generate_random_bytes(24).hex_encode()
	if not store.put(key, marker) or store.put("password", marker) or store.put("emailCode", marker): return false
	_drop(store)
	store = _new("secure_store", [folder])
	if store.get(key) != marker: return false
	var files := DirAccess.get_files_at(folder)
	if files.size() != 1: return false
	var bytes := FileAccess.get_file_as_bytes(folder.path_join(files[0]))
	if bytes.hex_encode().contains(marker.to_utf8_buffer().hex_encode()): return false
	if not store.erase(key): return false
	_drop(store)
	return _new("secure_store", [folder]).get(key) == null
