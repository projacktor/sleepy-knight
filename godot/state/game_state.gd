extends Node

signal state_changed(event: StringName, payload: Dictionary)
signal changed
signal hydrated
signal save_failed(error: Error)

const Actions := preload("res://core/actions.gd")
const Clock := preload("res://core/time.gd")
const Life := preload("res://core/resurrection.gd")
const Types := preload("res://core/types.gd")
const Demo := preload("res://state/demo_nights.gd")
const Files := preload("res://state/storage_file.gd")
const Schema := preload("res://state/save_schema.gd")
const Storage := preload("res://state/save_service.gd")

var _storage: Storage
var _state: Dictionary
var _events: Array = []
var _loaded := false
var _demo_snapshot: Dictionary = {}
var _notifications: Array[Array] = []
var _notifying := false
var clock: Callable = _system_ms

var state: Dictionary:
	get: return _state
var is_hydrated: bool:
	get: return _loaded
var hp: int:
	get: return _state.game.hp
var xp: int:
	get: return _state.game.hero.xp if hero != null else 0
var level: int:
	get: return _state.game.hero.level if hero != null else 0
var hero: Variant:
	get: return _state.game.hero
var window: Variant:
	get: return _state.game.window
var history: Array:
	get: return _state.game.nights
var inventory: Array:
	get: return _state.game.artifacts
var cosmetics: Array:
	get: return _state.game.cosmetics
var slots: Dictionary:
	get: return _state.game.equipped
var asleep: bool:
	get: return _state.pendingBedTime != null
var pending_bed_time: Variant:
	get: return _state.pendingBedTime
var pending_wake_time: Variant:
	get: return _state.pendingWakeTime
var pending_chest: bool:
	get: return _state.pendingChest
var last_evaluation: Variant:
	get: return _state.lastEvaluation
var events: Array:
	get: return _events
var has_demo_snapshot: bool:
	get: return not _demo_snapshot.is_empty()

func _init(storage: Storage = null) -> void:
	_storage = storage
	_state = Actions.save_fields(Types.initial_store())
	Files.freeze(_state)
	_events.make_read_only()

func _ready() -> void:
	if _storage == null:
		_storage = get_node("/root/SaveService") as Storage
	hydrate()

func hydrate() -> void:
	if _loaded: return
	var restored := Actions.restore(Types.initial_store(), _storage.load_game())
	_state = Actions.save_fields(restored)
	Files.freeze(_state)
	_loaded = true
	hydrated.emit()
	changed.emit()

func _for_action() -> Dictionary:
	# actions.ts appends and truncates the log. Start each pure transition with an
	# empty outbox so even 101 identical events can be delivered exactly once.
	var input := _state.duplicate()
	input.events = []
	input.hydrated = _loaded
	return input

func _commit(next: Dictionary, replace_log: bool = false) -> bool:
	if not _loaded: return false
	var batch: Array = next.events
	next.erase("events")
	next.erase("hydrated")
	if next == _state and (batch == _events if replace_log else batch.is_empty()):
		return true
	var error := _storage.save_game(next)
	if error != OK:
		save_failed.emit(error)
		return false
	Files.freeze(next)
	_state = next
	_events = batch if replace_log else (_events + batch).slice(-Actions.EVENT_LIMIT)
	Files.freeze(_events)
	_publish([] if replace_log else batch)
	return true

func _publish(batch: Array) -> void:
	_notifications.append(batch)
	if _notifying: return
	_notifying = true
	while not _notifications.is_empty():
		var records: Array = _notifications.pop_front()
		for record: Dictionary in records:
			state_changed.emit(StringName(record.type), record.get("payload", {}))
		changed.emit()
	_notifying = false

func complete_onboarding(target: Dictionary, _now_ms: int = -1) -> bool:
	if not Schema.window_valid(target): return false
	var chosen := Types.sleep_window(int(target.bedMin), int(target.wakeMin))
	return _commit(Actions.assign_hero_for_window(Actions.set_window(_for_action(), chosen)))

func sleep_now(now_ms: int = -1) -> bool:
	return check_in("bed", -1, now_ms)

func wake_now(now_ms: int = -1) -> Dictionary:
	var ms := _now(now_ms)
	var input := _for_action()
	if pending_wake_time != null:
		return _finish(input, int(_state.meta.get("lastCheckInAtMs", ms)))
	return _finish(_mark(input, "wake", _local_min(ms), ms), ms)

func check_in(kind: String, at_min: int = -1, now_ms: int = -1) -> bool:
	if kind not in ["bed", "wake"] or at_min < -1 or at_min > Clock.DAY_MIN: return false
	if (kind == "bed") == asleep: return false
	var ms := _now(now_ms)
	return _commit(_mark(_for_action(), kind, _local_min(ms) if at_min == -1 else at_min, ms))

func _mark(input: Dictionary, kind: String, at_min: int, ms: int) -> Dictionary:
	var next := Actions.check_in(input, kind, at_min)
	if next.pendingBedTime != input.pendingBedTime or next.pendingWakeTime != input.pendingWakeTime:
		next.meta.lastCheckInAtMs = ms
	return next

func evaluate_current_night(now_ms: int = -1) -> Dictionary:
	return run_night_turn(now_ms)

func apply_night_turn(now_ms: int = -1) -> Dictionary:
	return run_night_turn(now_ms)

func run_night_turn(now_ms: int = -1) -> Dictionary:
	return _finish(_for_action(), _now(now_ms))

func _finish(input: Dictionary, ms: int) -> Dictionary:
	var turn := Actions.run_night_turn(input, ms)
	return turn.value if _commit(turn.state) else {}

func try_change_window(target: Dictionary, now_ms: int = -1) -> bool:
	if not Schema.window_valid(target): return false
	var chosen := Types.sleep_window(int(target.bedMin), int(target.wakeMin))
	var result := Actions.try_change_window(_for_action(), chosen, _now(now_ms))
	return result.value and _commit(result.state)

func open_chest(rng: Callable = Callable(), now_ms: int = -1) -> Variant:
	var result := Actions.open_granted_chest(_for_action(), rng if rng.is_valid() else _roll, _now(now_ms))
	return result.value if result.value != null and _commit(result.state) else null

func use_hourglass(date: String, now_ms: int = -1) -> bool:
	var result := Actions.try_use_hourglass(_for_action(), date, _now(now_ms))
	return result.value and _commit(result.state)

func use_phoenix_feather(now_ms: int = -1) -> bool:
	var result := Actions.use_phoenix_feather(_for_action(), _now(now_ms))
	return result.value and _commit(result.state)

func can_resurrect(now_ms: int = -1) -> bool:
	return Life.can_resurrect(_state.game.lastResurrectionAt, _now(now_ms))

func try_resurrect(success: bool, now_ms: int = -1) -> bool:
	return _commit(Actions.try_resurrect(_for_action(), success, _now(now_ms)))

func start_new_hero(rng: Callable = Callable(), _now_ms: int = -1) -> bool:
	return _commit(Actions.start_new_hero(_for_action(), rng if rng.is_valid() else _roll))

func equip(slot: String, id: String, _now_ms: int = -1) -> bool:
	return _commit(Actions.equip(_for_action(), slot, id))

func unequip(slot: String, _now_ms: int = -1) -> bool:
	return slot in ["armor", "utilities", "charm"] and _commit(Actions.unequip(_for_action(), slot))

func equip_cosmetic(id: String, _now_ms: int = -1) -> bool:
	return _commit(Actions.equip_cosmetic(_for_action(), id))

func reset(_now_ms: int = -1) -> bool:
	return _replace_and_end_demo(Actions.reset(_for_action()))

func apply_pending_action(action: Dictionary, now_ms: int = -1) -> Dictionary:
	var result := {"status": "invalid", "applied": false, "processedAtMs": _now(now_ms)}
	if not _valid_tap(action): return result
	var id: String = action.uniqueId
	result.uniqueId = id
	var seen: Dictionary = _state.meta.get("appliedWidgetIds", {})
	if seen.has(id):
		result.status = "duplicate"
		return result
	var ms := int(action.tapTimestamp)
	var is_sleep: bool = action.action == "sleep"
	var stale := is_sleep == asleep or ms < int(_state.meta.get("lastCheckInAtMs", -1))
	var next := _for_action()
	var evaluation: Variant = null
	if not stale:
		next = _mark(next, "bed" if is_sleep else "wake", int(action.atMin), ms)
		if not is_sleep:
			var turn := Actions.run_night_turn(next, ms)
			next = turn.state
			evaluation = turn.value
	else:
		next.meta = next.meta.duplicate()
	# Unlike the live JS widget (sleepToggle.ts), native may redeliver until acked.
	# The receipt, the removed marks and the result must share ONE file replacement.
	next.meta.appliedWidgetIds = seen.duplicate()
	next.meta.appliedWidgetIds[id] = true
	if not _commit(next):
		result.status = "save_failed"
		return result
	result.status = "stale" if stale else "applied"
	result.applied = not stale
	if evaluation != null: result.evaluation = evaluation
	return result

static func _valid_tap(tap: Dictionary) -> bool:
	return (tap.get("uniqueId") is String and not tap.uniqueId.strip_edges().is_empty()
		and tap.get("action") in ["sleep", "wake"] and Schema.whole(tap.get("atMin"))
		and tap.atMin >= 0 and tap.atMin < Clock.DAY_MIN and Schema.whole(tap.get("tapTimestamp"))
		and tap.tapTimestamp >= 0 and tap.tapTimestamp <= 9007199254740991)

func toggle_demo_mode(_now_ms: int = -1) -> bool:
	return _commit(Actions.toggle_demo_mode(_for_action()))

func run_demo_night(kind: String, now_ms: int = -1) -> bool:
	if not _state.game.demoMode or kind not in ["perfect", "bad", "death"]: return false
	if not has_demo_snapshot:
		_demo_snapshot = {"state": _state, "events": _events}
	var next := _for_action()
	if hero == null or window == null:
		next.game = Demo.playable_game()
	var ms := _now(now_ms)
	for i in (Demo.MAX_DEATH_NIGHTS if kind == "death" else 1):
		if kind == "death" and next.game.hp == 0: break
		var target: Dictionary = next.game.window
		next = _mark(next, "bed", target.bedMin, ms)
		next = _mark(next, "wake", Demo.wake_min(target, kind), ms)
		if _finish(next, ms).is_empty(): return false
		next = _for_action()
	return true

func reset_demo(_now_ms: int = -1) -> bool:
	if not has_demo_snapshot: return false
	var next: Dictionary = _demo_snapshot.state.duplicate(true)
	next.game.demoMode = true
	next.events = _demo_snapshot.events
	return _replace_and_end_demo(next)

func _replace_and_end_demo(next: Dictionary) -> bool:
	# A progress reset restores the game, not the native delivery queue. Never
	# forget an acknowledged ID just because the hero or demo was reset.
	if _state.meta.has("appliedWidgetIds"):
		next.meta.appliedWidgetIds = _state.meta.appliedWidgetIds
	var previous := _demo_snapshot
	_demo_snapshot = {}
	if _commit(next, true): return true
	_demo_snapshot = previous
	return false

func _now(ms: int) -> int:
	return ms if ms != -1 else int(clock.call())

static func _system_ms() -> int:
	return floori(Time.get_unix_time_from_system() * 1000.0)

static func _local_min(ms: int) -> int:
	# Live check-ins use the device offset. Delayed native taps always carry the
	# captured local minute, even after a timezone change (src/engine/time.ts).
	var local_seconds := floori(ms / 1000.0) + int(Time.get_time_zone_from_system().bias) * 60
	return Clock.now_night_line(Time.get_time_dict_from_unix_time(local_seconds))

static func _roll() -> float:
	return randi() / 4294967296.0
