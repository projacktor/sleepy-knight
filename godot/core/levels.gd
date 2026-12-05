class_name SleepLevels
extends RefCounted

const MAX_HP := 7
const PERFECT_WEEK_NIGHTS := 7
const XP_PER_LEVEL := 700

static func level_for_xp(xp: int) -> int:
	return floori(float(xp) / XP_PER_LEVEL) + 1

static func apply_night_outcome(evaluation: Dictionary, ctx: Dictionary) -> Dictionary:
	var hp_delta := int(evaluation.hpDelta)
	var second_wind_used: bool = hp_delta < 0 and evaluation.outcome == "TERRIBLE" and bool(ctx.secondWindAvailable)
	if second_wind_used:
		hp_delta = -1
	var iron_armor_consumed := hp_delta < 0 and bool(ctx.ironArmorEquipped)
	if iron_armor_consumed:
		hp_delta = 0
	if ctx.graceNight:
		hp_delta = maxi(hp_delta, 1 - int(ctx.hp))
	var hp := clampi(int(ctx.hp) + hp_delta, 0, MAX_HP)
	return {"hp": hp, "hpDelta": hp_delta, "xp": evaluation.xp, "died": hp == 0,
		"ironArmorConsumed": iron_armor_consumed, "secondWindUsed": second_wind_used}

static func update_streak(streak: int, hp_delta: int, outcome: String) -> Dictionary:
	if hp_delta < 0:
		return {"streak": 0, "completedWeek": false}
	if outcome == "MISSED":
		return {"streak": streak, "completedWeek": false}
	var completed := streak + 1 >= PERFECT_WEEK_NIGHTS
	return {"streak": 0 if completed else streak + 1, "completedWeek": completed}
