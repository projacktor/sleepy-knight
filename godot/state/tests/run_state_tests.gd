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
var hydration_count := 0

func _init() -> void:
	sandbox = OS.get_cache_dir().path_join("opencode-scratch/state-save/run-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_recursive_absolute(sandbox) != OK:
		printerr("Cannot create test save root: ", sandbox)
		quit(1)
		return
	var directory := sandbox.path_join("autoloads")
	if DirAccess.make_dir_absolute(directory) != OK:
		quit(1)
		return
	root.child_entered_tree.connect(_isolate_autoload)
	_run.call_deferred()

func _isolate_autoload(node: Node) -> void:
	if node.name in [&"SaveService", &"SecureStore"]:
		node.set("base_path", sandbox.path_join("autoloads"))
	elif node.name == &"GameState":
		node.hydrated.connect(func() -> void: hydration_count += 1)

func _run() -> void:
	print("RESULT  CASE")
	await _case("autoloads: startup hydration and isolated disk", _autoloads)
	await _case("game file: six fields and schema round trip", _game_file)
	await _case("game file: corrupt, incomplete and future saves start clean", _corrupt)
	await _case("game file: failed replacement preserves last commit", _atomic)
	await _case("Mi Fitness: locale and exact 24-hour cache boundary after restart", _mifit_cache)
	await _case("Mi Fitness: unlink clears cache and metadata; no credentials in JSON", _mifit_unlink)
	await _case("desktop secret store: opaque round trip, allowed keys only and erase", _secure)
	await _case("game: save -> new instance -> deep-equal read-only snapshot", _round_trip)
	await _case("kill after sleep: wake once across taps and screen reopen", _kill_after_sleep)
	await _case("widget wake while closed: replay, tap time and stale receipt", _widget_replay)
	await _case("widget: failed save neither emits nor acknowledges; retry succeeds", _widget_retry)
	await _case("offline night: unavailable HTTP does not block the local result", _offline)
	await _case("night, item and life actions: ordered signals and silent no-ops", _action_events)
	await _case("event log: identical events still emit beyond the 100-event cap", _event_limit)
	await _case("demo: in-memory snapshot restores pending night without replay", _demo)
	_remove_tree(sandbox)
	print("%d cases passed, %d failed" % [total - failures, failures])
	quit(0 if failures == 0 else 1)

func _autoloads() -> bool:
	for singleton in ["SaveService", "SecureStore", "GameState", "MifitState"]:
		if not root.has_node(singleton):
			detail = "missing autoload: " + singleton
			return false
	var directory := sandbox.path_join("autoloads")
	var store := root.get_node("GameState")
	if not _expect([root.get_node("SaveService").base_path, root.get_node("SecureStore").base_path], [directory, directory], "isolated storage"): return false
	store.hydrate()
	if not _expect([store.is_hydrated, hydration_count, root.get_node("MifitState").is_hydrated], [true, 1, true], "single load"): return false
	return store.complete_onboarding(WINDOW, BED) and FileAccess.file_exists(directory.path_join("game.json"))

func _case(label: String, body: Callable) -> void:
	total += 1
	folder = sandbox.path_join(str(total))
	detail = ""
	var ok: bool = DirAccess.make_dir_recursive_absolute(folder) == OK and (await body.call()) == true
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

func _game(seed: Dictionary = {}) -> Node:
	var service := _new("save_service", [folder])
	if service == null: return null
	if not seed.is_empty() and service.save_game(seed) != OK:
		detail = "rejected test seed"
		return null
	var store := _new("game_state", [service])
	if store != null:
		store.hydrate()
	return store

func _events(store: Node) -> Array:
	var received := []
	store.state_changed.connect(func(event: StringName, payload: Dictionary) -> void: received.append([String(event), payload]))
	return received

func _sleep_and_mark_wake(store: Node, at_min: int) -> void:
	store.check_in("bed", 690, BED)
	store.check_in("wake", at_min, WAKE)

func _tap(id: String, kind: String, at_min: int, ms: int) -> Dictionary:
	return {"uniqueId": id, "action": kind, "atMin": at_min, "tapTimestamp": ms}

func _local_min(ms: int) -> int:
	var utc := Time.get_time_dict_from_unix_time(floori(ms / 1000.0))
	return posmod(utc.hour * 60 + utc.minute + Time.get_time_zone_from_system().bias - 720, 1440)

func _round_trip() -> bool:
	var store := _game()
	if store == null: return false
	var chosen: Dictionary = JSON.parse_string('{"bedMin":690,"wakeMin":1140}')
	store.complete_onboarding(chosen, BED)
	store.try_change_window(chosen, BED)
	for i in 7:
		store.check_in("bed", 691 if i == 0 else 690, BED)
		store.check_in("wake", 1140, WAKE)
		store.evaluate_current_night(WAKE)
	if not _expect(store.history[0].score, 99.5, "fractional score"): return false
	store.check_in("bed", 691, BED + DAY)
	store.check_in("wake", 1130, WAKE + DAY)
	var before: Dictionary = store.state
	if not _expect([store.hero.type, store.xp, store.level, store.hp, store.pending_chest], ["rogue", 700, 2, 7, true], "progress"): return false
	if not _expect([store.pending_bed_time, store.pending_wake_time, store.history.size()], [691, 1130, 7], "pending pair"): return false
	if not (before.is_read_only() and store.window.is_read_only() and store.hero.is_read_only() and store.slots.is_read_only() and store.inventory.is_read_only() and store.history[0].is_read_only() and store.last_evaluation.is_read_only()):
		detail = "a public view can mutate the live state"
		return false
	_drop(store)
	store = _game()
	return _expect(store.state, before, "all six fields") and _expect(store.events, [], "events not persisted")

func _kill_after_sleep() -> bool:
	var store := _game()
	if store == null: return false
	var local_window := {"bedMin": _local_min(BED), "wakeMin": _local_min(WAKE)}
	store.complete_onboarding(WINDOW, BED)
	store.clock = func() -> int: return BED
	store.sleep_now()
	store.sleep_now(BED + 60000)
	_drop(store)
	store = _game()
	if not _expect(store.pending_bed_time, local_window.bedMin, "sleep mark survived kill"): return false
	var received := _events(store)
	var reopened_results := []
	store.state_changed.connect(func(event: StringName, _payload: Dictionary) -> void:
		if event == &"NIGHT_EVALUATED":
			var fresh := _game()
			reopened_results.append([fresh.asleep, fresh.history.size(), fresh.last_evaluation])
			_drop(fresh)
			store.wake_now(WAKE)
	)
	store.clock = func() -> int: return WAKE
	var first: Dictionary = store.wake_now()
	var after: Dictionary = store.state
	if not _expect(reopened_results, [[false, 1, first]], "disk already committed when subscriber reopens"): return false
	if not _expect([first.bedTime, first.wakeTime], [local_window.bedMin, local_window.wakeMin], "marks from injected clock"): return false
	if not _expect(store.wake_now().outcome, "MISSED", "rapid wake returns neutral result"): return false
	if not _expect(received.count(["NIGHT_EVALUATED", {"outcome": first.outcome}]), 1, "exactly one evaluation event"): return false
	_drop(store)
	store = _game()
	store.wake_now(WAKE + DAY)
	if not _expect(store.state, after, "reopen cannot rerun the turn") or store.history.size() != 1: return false
	store.check_in("bed", 690, BED + DAY)
	store.check_in("wake", 1140, WAKE + DAY)
	_drop(store)
	store = _game()
	var recovered: Dictionary = store.wake_now(WAKE + DAY + 3 * 3600000)
	return _expect([recovered.wakeTime, store.history.size(), store.events[0].at], [1140, 2, "2026-07-16T07:00:00.123Z"], "persisted wake keeps its original minute and timestamp")

func _widget_replay() -> bool:
	var store := _game()
	if store == null: return false
	store.complete_onboarding(WINDOW, BED)
	var stale := _tap("stale-before-sleep", "wake", 900, BED - 1000)
	if not _expect(store.apply_pending_action(stale, WAKE).status, "stale", "wake while awake"): return false
	var sleep := _tap("sleep-1", "sleep", 690, BED)
	if not _expect(store.apply_pending_action(sleep, WAKE).status, "applied", "sleep receipt"): return false
	_drop(store)
	store = _game()
	if not _expect(store.apply_pending_action(stale, WAKE).status, "duplicate", "stale stays consumed"): return false
	if not _expect(store.apply_pending_action(sleep, WAKE).status, "duplicate", "sleep not replayed"): return false
	if not _expect(store.apply_pending_action(_tap("old-wake", "wake", 1000, BED - 1), WAKE).status, "stale", "late arrival from older night"): return false
	var received := _events(store)
	var wake := _tap("wake-1", "wake", 1140, WAKE)
	var result: Dictionary = store.apply_pending_action(wake, WAKE + 2 * DAY)
	if not _expect([result.status, result.evaluation.outcome, store.last_evaluation.wakeTime, store.history[0].date], ["applied", "PERFECT", 1140, "2026-07-15"], "captured local minute and UTC tap date"): return false
	if not _expect(store.events[0].at, "2026-07-15T07:00:00.123Z", "event time at tap"): return false
	if not _expect(received, [["NIGHT_EVALUATED", {"outcome": "PERFECT"}]], "widget event once"): return false
	var after: Dictionary = store.state
	_drop(store)
	store = _game()
	if not _expect(store.apply_pending_action(wake, WAKE + 3 * DAY).status, "duplicate", "replayed wake"): return false
	if not _expect(store.apply_pending_action(_tap("bad", "sleep", -1, WAKE), WAKE).status, "invalid", "malformed tap"): return false
	if not _expect(store.state, after, "deduplication survives closed game") or not _expect(store.xp, 100, "one reward"): return false
	var journal: Dictionary = store.state.meta.appliedWidgetIds
	if not journal.is_read_only(): return false
	store.reset(WAKE + DAY)
	store.check_in("bed", 690, BED + DAY)
	return _expect([store.apply_pending_action(wake, WAKE + DAY).status, store.asleep], ["duplicate", true], "reset never rearms acknowledged native taps")

func _widget_retry() -> bool:
	var store := _game()
	if store == null: return false
	store.complete_onboarding(WINDOW, BED)
	store.check_in("bed", 690, BED)
	var received := _events(store)
	var before: Dictionary = store.state
	var temp := folder.path_join("game.json.tmp")
	if DirAccess.make_dir_absolute(temp) != OK: return false
	var wake := _tap("wake-without-disk-space", "wake", 1140, WAKE)
	if not _expect(store.apply_pending_action(wake, WAKE).status, "save_failed", "must retry"): return false
	if not _expect([store.state, received], [before, []], "no partial commit"): return false
	if DirAccess.remove_absolute(temp) != OK: return false
	if not _expect(store.apply_pending_action(wake, WAKE).status, "applied", "retry after disk available"): return false
	return _expect(store.history.size(), 1, "one durable turn")

func _offline() -> bool:
	var probe := HTTPRequest.new()
	nodes.append(probe)
	root.add_child(probe)
	var port := TCPServer.new()
	if port.listen(0, "127.0.0.1") != OK: return false
	var unavailable := port.get_local_port()
	port.stop()
	probe.timeout = 2.0
	if probe.request("http://127.0.0.1:%d/healthz" % unavailable) != OK: return false
	var response: Array = await probe.request_completed
	await process_frame
	if response[0] == HTTPRequest.RESULT_SUCCESS:
		detail = "test HTTP endpoint unexpectedly available"
		return false
	var store := _game()
	if store == null: return false
	store.complete_onboarding(WINDOW, BED)
	store.apply_pending_action(_tap("offline-sleep", "sleep", 690, BED), BED)
	var turn: Dictionary = store.apply_pending_action(_tap("offline-wake", "wake", 1140, WAKE), WAKE)
	if not _expect(turn.evaluation.outcome, "PERFECT", "scored while offline"): return false
	_drop(store)
	store = _game()
	store.wake_now(WAKE + DAY)
	return _expect([store.last_evaluation.outcome, store.xp, store.asleep, store.history.size()], ["PERFECT", 100, false, 1], "offline progress on reopen")

func _action_events() -> bool:
	var fields := _initial()
	fields.game.artifacts = ["phoenix_feather", "hourglass", "warm_blanket"]
	fields.game.cosmetics = ["cosmetic_gold"]
	var store := _game(fields)
	if store == null: return false
	var received := _events(store)
	var counters := [0, 0]
	store.changed.connect(func() -> void: counters[0] += 1)
	store.hydrated.connect(func() -> void: counters[1] += 1)
	store.complete_onboarding(WINDOW, BED)
	store.equip("utilities", "warm_blanket", BED)
	store.equip_cosmetic("cosmetic_gold", BED)
	if not _expect(store.slots, {"armor": null, "utilities": "warm_blanket", "charm": "cosmetic_gold"}, "equip"): return false
	store.unequip("utilities", BED)
	if not store.try_change_window(WINDOW, BED) or store.try_change_window(WINDOW, BED): return false
	if not _expect([received, counters[0]], [[["WINDOW_CHANGED", {}]], 5], "onboard/equip/change"): return false
	received.clear()
	for i in 7:
		_sleep_and_mark_wake(store, 1140)
		store.run_night_turn(WAKE)
	var expected := []
	for i in 7: expected.append(["NIGHT_EVALUATED", {"outcome": "PERFECT"}])
	expected.append(["LEVEL_UP", {"level": 2}])
	var loot: Dictionary = store.open_chest(func() -> float: return 0.0, WAKE)
	expected.append(["CHEST_AWARDED", {"rarity": "common"}])
	if loot.rarity != "common" or store.open_chest() != null or not _expect(received, expected, "earned once and spent once"): return false
	received.clear()
	for i in 4:
		_sleep_and_mark_wake(store, 870)
		store.apply_night_turn(WAKE + DAY)
	expected.clear()
	for hp in [5, 3, 1, 0]:
		expected.append_array([["NIGHT_EVALUATED", {"outcome": "TERRIBLE"}], ["HP_CHANGED", {"hp": hp}]])
	expected.append(["DEATH", {}])
	if not store.use_phoenix_feather(WAKE) or store.use_phoenix_feather(WAKE): return false
	expected.append(["RESURRECTED", {"artifact": "phoenix_feather"}])
	if not store.use_hourglass("2026-07-16", WAKE + DAY) or store.use_hourglass("2026-07-16", WAKE + DAY): return false
	if not _expect(store.hp, 5, "hourglass restored HP"): return false
	store.try_resurrect(false, WAKE)
	if store.hero != null: return false
	store.start_new_hero(Callable(), WAKE)
	store.try_resurrect(true, WAKE)
	expected.append(["RESURRECTED", {}])
	if store.can_resurrect(WAKE + DAY) or not _expect(received, expected, "damage/feather/hourglass/life events"): return false
	store.reset(WAKE)
	store.hydrate()
	return _expect([store.hero, store.is_hydrated, store.events, counters[1]], [null, true, [], 0], "reset stays hydrated, no event replay")

func _event_limit() -> bool:
	var store := _game()
	if store == null: return false
	var received := _events(store)
	for i in 103:
		store.try_resurrect(true, WAKE)
	return _expect([received.size(), store.events.size(), received[0], received[-1]], [103, 100, ["RESURRECTED", {}], ["RESURRECTED", {}]], "identical records past rollover")

func _demo() -> bool:
	var store := _game()
	if store == null: return false
	store.run_demo_night("perfect", WAKE)
	if store.has_demo_snapshot or store.hero != null: return false
	store.toggle_demo_mode(WAKE)
	store.check_in("bed", 680, BED)
	var before: Dictionary = store.state
	var received := _events(store)
	store.run_demo_night("bad", WAKE)
	if not store.has_demo_snapshot or store.hero == null or received.is_empty(): return false
	store.run_demo_night("death", WAKE)
	if not _expect(store.hp, 0, "demo drove real nights until death"): return false
	var count := received.size()
	var reopened := _game()
	if reopened.has_demo_snapshot: return false
	store.reset_demo(WAKE)
	return _expect(store.state, before, "pre-demo snapshot restored") and _expect([store.events, received.size(), store.has_demo_snapshot], [[], count, false], "no historical signals on restore")
