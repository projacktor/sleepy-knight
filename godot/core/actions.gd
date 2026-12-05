class_name SleepActions
extends RefCounted

const Artifacts := preload("res://core/artifacts.gd")
const Chest := preload("res://core/chest.gd")
const Clock := preload("res://core/time.gd")
const Hero := preload("res://core/hero.gd")
const Levels := preload("res://core/levels.gd")
const Life := preload("res://core/resurrection.gd")
const Night := preload("res://core/night.gd")
const Turn := preload("res://core/turn.gd")
const Types := preload("res://core/types.gd")

const SAVE_FIELDS := ["game", "meta", "pendingBedTime", "pendingWakeTime", "pendingChest", "lastEvaluation"]
const EVENT_LIMIT := 100

static func set_window(state: Dictionary, window: Dictionary) -> Dictionary:
	var next := state.duplicate(true)
	next.game.window = window.duplicate()
	return next

static func assign_hero_for_window(state: Dictionary) -> Dictionary:
	var next := state.duplicate(true)
	if next.game.window != null:
		next.game.hero = Hero.fresh_hero(next.game.window)
		next.game.hp = Levels.MAX_HP
		next.game.perfectWeekStreak = 0
		next.game.onboardingDone = true
	return next

static func check_in(state: Dictionary, kind: String, at_min: int) -> Dictionary:
	var next := state.duplicate(true)
	var asleep: bool = state.pendingBedTime != null
	if (kind == "bed") != asleep:
		next["pendingBedTime" if kind == "bed" else "pendingWakeTime"] = at_min
	return next

static func _event(type: String, now_ms: int, payload: Dictionary = {}) -> Dictionary:
	var event := {"type": type, "at": Clock.iso_stamp(now_ms)}
	if not payload.is_empty():
		event.payload = payload
	return event

static func _push_events(events: Array, more: Array) -> Array:
	return (events + more).slice(-EVENT_LIMIT)

static func run_night_turn(state: Dictionary, now_ms: int) -> Dictionary:
	var next := state.duplicate(true)
	if state.pendingBedTime == null and state.pendingWakeTime == null:
		return {"state": next, "value": Night.missed_evaluation(null, null)}
	var utility: Variant = state.game.equipped.utilities
	var result := Turn.apply_night_turn(state.game, {
		"bedTime": state.pendingBedTime, "wakeTime": state.pendingWakeTime, "date": Clock.today_date(now_ms),
		"secondWindAvailable": utility == "second_wind" and not Clock.is_within_ms(state.meta.secondWindUsedAt, now_ms, Clock.WEEK_MS),
		"nightWatchAvailable": utility == "night_watch" and not Clock.is_within_ms(state.meta.nightWatchUsedAt, now_ms, Clock.WEEK_MS),
	})
	next.game = result.game
	if result.secondWindUsed:
		next.meta.secondWindUsedAt = Clock.iso_stamp(now_ms)
	if result.nightWatchUsed:
		next.meta.nightWatchUsedAt = Clock.iso_stamp(now_ms)
	next.pendingBedTime = null
	next.pendingWakeTime = null
	next.pendingChest = state.pendingChest or result.leveledUp
	next.lastEvaluation = result.evaluation
	var events := [_event("NIGHT_EVALUATED", now_ms, {"outcome": result.evaluation.outcome})]
	if next.game.hp != state.game.hp:
		events.append(_event("HP_CHANGED", now_ms, {"hp": next.game.hp}))
	if result.leveledUp:
		events.append(_event("LEVEL_UP", now_ms, {"level": next.game.hero.level}))
	if result.died:
		events.append(_event("DEATH", now_ms))
	next.events = _push_events(next.events, events)
	return {"state": next, "value": result.evaluation}

static func open_granted_chest(state: Dictionary, rng: Callable, now_ms: int) -> Dictionary:
	var next := state.duplicate(true)
	if not state.pendingChest:
		return {"state": next, "value": null}
	var loot := Chest.roll_chest_loot(rng, state.game.artifacts.has("lucky_coin"))
	var artifacts: Array = next.game.artifacts.filter(func(id: String) -> bool: return id != "lucky_coin")
	if loot.artifactId != null:
		artifacts.append(loot.artifactId)
	next.game.artifacts = artifacts
	if next.game.get("cosmetics") == null:
		next.game.cosmetics = []
	if loot.cosmeticId != null and not next.game.cosmetics.has(loot.cosmeticId):
		next.game.cosmetics.append(loot.cosmeticId)
	next.pendingChest = false
	next.events = _push_events(next.events, [_event("CHEST_AWARDED", now_ms, {"rarity": loot.rarity})])
	return {"state": next, "value": loot}

static func try_use_hourglass(state: Dictionary, date: String, now_ms: int) -> Dictionary:
	var next := state.duplicate(true)
	var game: Variant = Artifacts.apply_hourglass(state.game, date, now_ms)
	if game != null:
		next.game = game
	return {"state": next, "value": game != null}

static func try_change_window(state: Dictionary, window: Dictionary, now_ms: int) -> Dictionary:
	var next := state.duplicate(true)
	if Clock.is_within_ms(state.meta.windowChangedAt, now_ms, Clock.WEEK_MS):
		return {"state": next, "value": false}
	next.game.window = window.duplicate()
	next.game.hero = Hero.fresh_hero(window)
	next.game.perfectWeekStreak = 0
	next.meta.windowChangedAt = Clock.iso_stamp(now_ms)
	next.events = _push_events(next.events, [_event("WINDOW_CHANGED", now_ms)])
	return {"state": next, "value": true}

static func try_resurrect(state: Dictionary, success: bool, now_ms: int) -> Dictionary:
	var next := state.duplicate(true)
	next.game = Life.apply_resurrection(state.game, success, now_ms)
	if success:
		next.events = _push_events(next.events, [_event("RESURRECTED", now_ms)])
	return next

static func start_new_hero(state: Dictionary, rng: Callable) -> Dictionary:
	var next := state.duplicate(true)
	next.game = Life.start_new_hero_with_penalty(state.game, rng)
	return next

static func use_phoenix_feather(state: Dictionary, now_ms: int) -> Dictionary:
	var next := state.duplicate(true)
	if state.game.hp != 0 or not state.game.artifacts.has("phoenix_feather"):
		return {"state": next, "value": false}
	next.game.artifacts = Artifacts.consume_artifact(state.game.artifacts, "phoenix_feather")
	if state.game.equipped.utilities == "phoenix_feather":
		next.game.equipped.utilities = null
	next.game.hp = Life.RESURRECT_HP
	next.events = _push_events(next.events, [_event("RESURRECTED", now_ms, {"artifact": "phoenix_feather"})])
	return {"state": next, "value": true}

static func equip(state: Dictionary, slot: String, id: String) -> Dictionary:
	var next := state.duplicate(true)
	if state.game.artifacts.has(id) and Artifacts.can_equip_in_slot(id, slot):
		next.game.equipped[slot] = id
	return next

static func unequip(state: Dictionary, slot: String) -> Dictionary:
	var next := state.duplicate(true)
	next.game.equipped[slot] = null
	return next

static func equip_cosmetic(state: Dictionary, id: String) -> Dictionary:
	var next := state.duplicate(true)
	if state.game.get("cosmetics") != null and state.game.cosmetics.has(id):
		next.game.equipped.charm = id
	return next

static func toggle_demo_mode(state: Dictionary) -> Dictionary:
	var next := state.duplicate(true)
	next.game.demoMode = not state.game.demoMode
	return next

static func reset(state: Dictionary) -> Dictionary:
	var next := Types.initial_store()
	next.hydrated = state.hydrated
	return next

static func save_fields(state: Dictionary) -> Dictionary:
	var saved := {}
	for key: String in SAVE_FIELDS:
		saved[key] = state[key]
	return saved.duplicate(true)

static func restore(state: Dictionary, saved: Dictionary) -> Dictionary:
	var next := state.duplicate()
	for key: String in SAVE_FIELDS:
		if saved.has(key):
			next[key] = saved[key]
	next.hydrated = true
	return next.duplicate(true)
