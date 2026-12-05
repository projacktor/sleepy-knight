extends RefCounted

const Artifacts := preload("res://core/artifacts.gd")
const Chest := preload("res://core/chest.gd")
const Clock := preload("res://core/time.gd")
const Hero := preload("res://core/hero.gd")
const Levels := preload("res://core/levels.gd")
const Life := preload("res://core/resurrection.gd")
const Night := preload("res://core/night.gd")
const Store := preload("res://core/actions.gd")
const Tether := preload("res://core/soul_tether.gd")
const Turn := preload("res://core/turn.gd")
const Types := preload("res://core/types.gd")
const Windows := preload("res://core/window.gd")

static func execute(op: String, a: Array, rng: Callable) -> Variant:
	if op.begins_with("store."):
		return _store(op.trim_prefix("store."), a, rng)
	match op:
		"evaluateNight": return Night.evaluate_night(a[0], a[1], a[2], a[3] if a.size() > 3 else {})
		"levelForXp": return Levels.level_for_xp(a[0])
		"updateStreak": return Levels.update_streak(a[0], a[1], a[2])
		"applyNightOutcome": return Levels.apply_night_outcome(a[0], a[1])
		"applyNightTurn": return Turn.apply_night_turn(a[0], a[1])
		"assignHero": return Hero.assign_hero(a[0])
		"heroName": return Hero.hero_name(a[0])
		"consumeArtifact": return Artifacts.consume_artifact(a[0], a[1])
		"canEquipInSlot": return Artifacts.can_equip_in_slot(a[0], a[1])
		"applyHourglass": return Artifacts.apply_hourglass(a[0], a[1], a[2])
		"rollChestLoot": return Chest.roll_chest_loot(rng, a[0] if not a.is_empty() else false)
		"applyDeathPenalty": return Life.apply_death_penalty(a[0], rng)
		"applyResurrection": return Life.apply_resurrection(a[0], a[1], a[2])
		"canResurrect": return Life.can_resurrect(a[0], a[1])
		"startNewHeroWithPenalty": return Life.start_new_hero_with_penalty(a[0], rng)
		"formatClock": return Windows.format_clock(a[0])
		"formatDuration": return Windows.format_duration(a[0])
		"isValidWindow": return Windows.is_valid_window(a[0])
		"nowNightLine": return Windows.now_night_line(a[0])
		"todayDate": return Clock.today_date(a[0])
		"isWithinMs": return Clock.is_within_ms(a[0], a[1], a[2])
		"roundZoneWidth": return Tether.round_zone_width(a[0])
		"isHit": return Tether.is_hit(a[0], a[1])
		"flags": return Types.FLAGS
		"windowShape": return Types.sleep_window(a[0], a[1])
		"clamp": return Night.clamp_value(a[0], a[1], a[2])
		"catalog.artifacts": return Artifacts.ARTIFACTS
		"catalog.chest-weights": return Chest.ARTIFACT_WEIGHTS
		"catalog.inventory-ux": return {"registry": Artifacts.ARTIFACTS, "pool": Chest.ARTIFACT_POOL, "weights": Chest.ARTIFACT_WEIGHTS}
		"differential": return _differential(a[0], a[1], a[2])
		"saveFields": return Store.save_fields(a[0])
		"sleepReloadWake": return _sleep_reload_wake(a[0], a[1], a[2], a[3], a[4], a[5])
	return {"unknownOperation": op}

static func _store(op: String, a: Array, rng: Callable) -> Dictionary:
	var s: Dictionary = a[0]
	var next: Dictionary
	match op:
		"setWindow": next = Store.set_window(s, a[1])
		"assignHeroForWindow": next = Store.assign_hero_for_window(s)
		"checkIn": next = Store.check_in(s, a[1], a[2])
		"reset": next = Store.reset(s)
		"restore": next = Store.restore(s, a[1])
		"toggleDemoMode": next = Store.toggle_demo_mode(s)
		"applyResurrection": next = Store.try_resurrect(s, a[1], a[2])
		"startNewHero": next = Store.start_new_hero(s, rng)
		"equip": next = Store.equip(s, a[1], a[2])
		"unequip": next = Store.unequip(s, a[1])
		"equipCosmetic": next = Store.equip_cosmetic(s, a[1])
		"canResurrect": return {"state": s, "value": Life.can_resurrect(s.game.lastResurrectionAt, a[1])}
		"evaluateCurrentNight": return Store.run_night_turn(s, a[1])
		"openChest": return Store.open_granted_chest(s, rng, a[1])
		"usePhoenix": return Store.use_phoenix_feather(s, a[1])
		"useHourglass": return Store.try_use_hourglass(s, a[1], a[2])
		"changeWindow": return Store.try_change_window(s, a[1], a[2])
		_: return {"unknownStoreOperation": op}
	return {"state": next, "value": null}

static func _differential(state: Dictionary, options: Dictionary, rng_seed: int) -> Dictionary:
	var cursor := [rng_seed]
	var rng := func() -> float:
		cursor[0] = (int(cursor[0]) * 48271) % 2147483647
		return float(cursor[0]) / 2147483647.0
	var evaluation := Night.evaluate_night(state.window, options.bedTime, options.wakeTime)
	var turn := Turn.apply_night_turn(state, options)
	var loot := Chest.roll_chest_loot(rng, state.artifacts.has("lucky_coin"))
	var penalty := Life.apply_death_penalty(state, rng)
	rng.call()
	return {"evaluation": evaluation, "turn": turn, "loot": loot, "penalty": penalty, "nextRngState": cursor[0]}

static func _sleep_reload_wake(initial: Dictionary, window: Dictionary, bed: int, wake: int, now_ms: int, stale: int) -> Dictionary:
	var onboarded := Store.assign_hero_for_window(Store.set_window(initial, window))
	var asleep := Store.check_in(onboarded, "bed", bed)
	var saved := Store.save_fields(asleep)
	var restored := Store.restore(Store.reset(asleep), saved)
	var evaluation := Store.run_night_turn(Store.check_in(restored, "wake", wake), now_ms)
	var repeated := Store.run_night_turn(Store.check_in(evaluation.state, "wake", stale), now_ms)
	return {"saved": saved, "restored": restored, "evaluation": evaluation.value,
		"repeated": repeated.value, "state": repeated.state}
