extends Node

signal changed
signal hydrated

const Storage := preload("res://state/save_service.gd")
const Files := preload("res://state/storage_file.gd")
const Clock := preload("res://core/time.gd")
const REGIONS := ["de", "cn", "ru", "i2", "sg", "us"]
const LOCALES := ["en", "ru", "zh-Hans"]

var _storage: Storage
var _fields: Dictionary = _empty()
var _loaded := false

var connected: bool:
	get: return _fields.connected
var region: Variant:
	get: return _fields.region
var saved_at: Variant:
	get: return _fields.savedAt
var last_error: Variant:
	get: return _fields.lastError
var is_hydrated: bool:
	get: return _loaded

func _init(storage: Storage = null) -> void:
	_storage = storage

func _ready() -> void:
	if _storage == null:
		_storage = get_node("/root/SaveService") as Storage
	hydrate()

func hydrate() -> void:
	if _loaded: return
	var doc: Variant = Files.read_json(_path())
	if _valid(doc):
		_fields = doc
	Files.freeze(_fields)
	_loaded = true
	hydrated.emit()

func set_connected(to_region: String, now_ms: int = -1) -> bool:
	if to_region not in REGIONS: return false
	return _update({"connected": true, "region": to_region, "savedAt": Clock.iso_stamp(_now(now_ms)), "lastError": null})

func set_last_error(message: Variant) -> bool:
	return (message == null or message is String) and _update({"lastError": message})

func disconnect_meta() -> bool:
	return _update(_empty())

func set_sleep_plan(plan: Dictionary, locale: String, now_ms: int = -1) -> bool:
	if locale not in LOCALES or not _valid_plan(plan): return false
	return _update({"sleepPlan": plan.duplicate(true), "planLocale": locale, "planFetchedAtMs": _now(now_ms)})

func get_sleep_plan(locale: String, now_ms: int = -1) -> Variant:
	if _fields.sleepPlan == null or locale != _fields.planLocale:
		return null
	# src/systems/sleepPlan.ts considers a plan exactly one day old expired.
	return _fields.sleepPlan if _now(now_ms) - int(_fields.planFetchedAtMs) < Clock.DAY_MS else null

func clear_sleep_plan() -> bool:
	return _update({"sleepPlan": null, "planLocale": null, "planFetchedAtMs": null})

func _path() -> String:
	return _storage.base_path.path_join("mifit.json")

func _update(patch: Dictionary) -> bool:
	var next := _fields.merged(patch, true)
	if next == _fields: return true
	if Files.write_json(_path(), next) != OK: return false
	Files.freeze(next)
	_fields = next
	changed.emit()
	return true

static func _now(ms: int) -> int:
	return ms if ms != -1 else floori(Time.get_unix_time_from_system() * 1000.0)

static func _empty() -> Dictionary:
	return {"connected": false, "region": null, "savedAt": null, "lastError": null,
		"sleepPlan": null, "planLocale": null, "planFetchedAtMs": null}

static func _valid(doc: Variant) -> bool:
	if not doc is Dictionary or not doc.has_all(_empty().keys()) or doc.size() != _empty().size(): return false
	if not doc.connected is bool or (doc.region != null and doc.region not in REGIONS): return false
	if (doc.savedAt != null and not doc.savedAt is String) or (doc.lastError != null and not doc.lastError is String): return false
	if doc.sleepPlan == null: return doc.planLocale == null and doc.planFetchedAtMs == null
	return (_valid_plan(doc.sleepPlan) and doc.planLocale in LOCALES
		and (doc.planFetchedAtMs is int or doc.planFetchedAtMs is float))

# src/state/mifitStore.ts persists only the response shape, never the request/session.
static func _valid_plan(value: Variant) -> bool:
	if not value is Dictionary or value.get("status") not in ["ok", "no_data"] or not value.get("lumaMessage") is String: return false
	for key: String in value:
		match key:
			"status", "lumaMessage": pass
			"fetchedAt":
				if not value[key] is String: return false
			"plan":
				var plan: Variant = value[key]
				if not plan is Dictionary or plan.size() != 4 or not plan.get("ritualSteps") is Array: return false
				for field in ["bedTime", "wakeTime", "reason"]:
					if not plan.get(field) is String: return false
				for step: Variant in plan.ritualSteps:
					if not step is String: return false
			"stats":
				var stats: Variant = value[key]
				if not stats is Dictionary or stats.size() != 6: return false
				for field in ["totalNights", "avgDurationMin", "avgDeepPct", "consistencyScore"]:
					if not (stats.get(field) is float or stats.get(field) is int): return false
				if not stats.get("avgBedTime") is String or not stats.get("avgWakeTime") is String: return false
			_: return false
	return true
