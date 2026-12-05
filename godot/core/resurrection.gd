class_name SleepResurrection
extends RefCounted

const Clock := preload("res://core/time.gd")
const Hero := preload("res://core/hero.gd")
const Levels := preload("res://core/levels.gd")
const Types := preload("res://core/types.gd")
const RESURRECT_HP := 3

static func can_resurrect(last_resurrection_at: Variant, now_ms: int) -> bool:
	if last_resurrection_at == null or last_resurrection_at == "":
		return true
	var then: Variant = Clock.parse_iso_ms(last_resurrection_at)
	return then != null and now_ms - then > Clock.WEEK_MS

static func apply_resurrection(state: Dictionary, success: bool, now_ms: int) -> Dictionary:
	var next := state.duplicate(true)
	if success:
		next.hp = RESURRECT_HP
		next.lastResurrectionAt = Clock.iso_stamp(now_ms)
	else:
		next.hero = null
	return next

static func apply_death_penalty(state: Dictionary, rng: Callable) -> Dictionary:
	var next := state.duplicate(true)
	var shuffled: Array = next.artifacts
	for i in range(shuffled.size() - 1, 0, -1):
		var j := floori(float(rng.call()) * (i + 1))
		var item: String = shuffled[i]
		shuffled[i] = shuffled[j]
		shuffled[j] = item
	next.artifacts = shuffled.slice(maxi(1, roundi(shuffled.size() * 0.5)))
	for slot: String in ["armor", "utilities"]:
		if not next.artifacts.has(next.equipped[slot]):
			next.equipped[slot] = null
	next.perfectWeekStreak = 0
	return next

static func start_new_hero_with_penalty(state: Dictionary, rng: Callable) -> Dictionary:
	var next: Dictionary
	if state.window == null:
		next = state.duplicate(true)
		next.hero = null
		next.artifacts = []
		next.equipped = Types.empty_equipped()
		next.perfectWeekStreak = 0
	else:
		next = apply_death_penalty(state, rng)
		next.hero = Hero.fresh_hero(state.window)
	next.hp = Levels.MAX_HP
	return next
