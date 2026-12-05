extends RefCounted

const Actions := preload("res://core/actions.gd")
const Types := preload("res://core/types.gd")
const Clock := preload("res://core/time.gd")
const Levels := preload("res://core/levels.gd")
const VERSION := 1

# src/state/store.ts projects six fields; do not pass partial/damaged JSON to the typed core.
static func migrate(doc: Variant) -> Dictionary:
	if not doc is Dictionary or doc.get("schema_version") != VERSION:
		return {}
	if not valid_fields(doc):
		return {}
	var fields := Actions.save_fields(doc)
	# JSON.parse uses float for every number. Only score is fractional in types.ts.
	_ints(fields, ["pendingBedTime", "pendingWakeTime"])
	_ints(fields.meta, ["lastCheckInAtMs"])
	_ints(fields.game, ["hp", "perfectWeekStreak"])
	_ints(fields.game.window, ["bedMin", "wakeMin"])
	_ints(fields.game.hero, ["xp", "level"])
	_ints(fields.lastEvaluation, ["bedTime", "wakeTime", "hpDelta", "xp"])
	for record: Dictionary in fields.game.nights:
		_ints(record, ["bedTime", "wakeTime", "hpDelta"])
	return fields

static func _ints(record: Variant, keys: Array) -> void:
	if record == null: return
	for key: String in keys:
		if record.get(key) != null:
			record[key] = int(record[key])

static func valid_fields(fields: Dictionary) -> bool:
	if not fields.has_all(Actions.SAVE_FIELDS) or not fields.pendingChest is bool:
		return false
	return (_game(fields.game) and _meta(fields.meta) and _minute(fields.pendingBedTime)
		and _minute(fields.pendingWakeTime) and (fields.lastEvaluation == null or _night(fields.lastEvaluation, true)))

static func whole(value: Variant) -> bool:
	return value is int or (value is float and is_finite(value) and value == floor(value))

static func _minute(value: Variant) -> bool:
	return value == null or (whole(value) and value >= 0 and value <= Clock.DAY_MIN)

static func window_valid(value: Variant) -> bool:
	return (value is Dictionary and value.has_all(["bedMin", "wakeMin"])
		and whole(value.bedMin) and whole(value.wakeMin) and value.bedMin >= 0
		and value.bedMin < value.wakeMin and value.wakeMin <= Clock.DAY_MIN)

static func _game(g: Variant) -> bool:
	if not g is Dictionary or not g.has_all(Types.empty_game().keys()): return false
	if g.window != null and not window_valid(g.window): return false
	if g.hero != null:
		var h: Variant = g.hero
		if not h is Dictionary or not h.has_all(["type", "name", "level", "xp"]): return false
		if h.type not in Types.HERO_TYPES or not h.name is String or not whole(h.level) or not whole(h.xp): return false
	if not whole(g.hp) or g.hp < 0 or g.hp > Levels.MAX_HP or not whole(g.perfectWeekStreak): return false
	if not g.onboardingDone is bool or not g.demoMode is bool or not _nullable_string(g.lastResurrectionAt): return false
	if not g.nights is Array: return false
	for record: Variant in g.nights:
		if not _night(record, false): return false
	if not _ids(g.artifacts, Types.ARTIFACT_IDS) or not _ids(g.cosmetics, Types.COSMETIC_IDS): return false
	var slots: Variant = g.equipped
	if not slots is Dictionary or not slots.has_all(["armor", "utilities", "charm"]): return false
	return ((slots.armor == null or slots.armor in Types.ARTIFACT_IDS)
		and (slots.utilities == null or slots.utilities in Types.ARTIFACT_IDS)
		and (slots.charm == null or slots.charm in Types.COSMETIC_IDS))

static func _night(n: Variant, evaluation: bool) -> bool:
	if not n is Dictionary or not n.has_all(["bedTime", "wakeTime", "score", "outcome", "hpDelta", "pixel"]): return false
	if not _minute(n.bedTime) or not _minute(n.wakeTime) or not whole(n.hpDelta): return false
	if not (n.score is int or n.score is float) or not is_finite(n.score): return false
	if n.outcome not in Types.NIGHT_OUTCOMES or n.pixel not in Types.PIXEL_COLORS: return false
	return whole(n.get("xp")) if evaluation else n.get("date") is String

static func _meta(meta: Variant) -> bool:
	if not meta is Dictionary: return false
	for key: String in Types.empty_meta():
		if not meta.has(key) or not _nullable_string(meta[key]): return false
	if meta.has("lastCheckInAtMs") and not whole(meta.lastCheckInAtMs): return false
	if meta.has("appliedWidgetIds"):
		if not meta.appliedWidgetIds is Dictionary: return false
		for id: Variant in meta.appliedWidgetIds:
			if not id is String or meta.appliedWidgetIds[id] != true: return false
	return true

static func _ids(list: Variant, allowed: Array) -> bool:
	if not list is Array: return false
	for item: Variant in list:
		if item not in allowed: return false
	return true

static func _nullable_string(value: Variant) -> bool:
	return value == null or value is String
