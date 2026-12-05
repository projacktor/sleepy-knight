class_name SleepNight
extends RefCounted

const Types := preload("res://core/types.gd")
const MAX_DEVIATION_MIN := 120.0
const SHORTFALL_CAP_MIN := 160.0
const OVERSLEEP_GRACE_MIN := 120.0
const OVERSLEEP_PENALTY := 10.0
const SESSION_LIMIT_MIN := 18 * 60
const PENALTY_PER_MIN := 0.25
const OUTCOMES := [
	[85.0, "PERFECT", 1, 100, "GOLD"],
	[60.0, "GOOD", 0, 60, "GRAY"],
	[40.0, "BAD", -1, 25, "GRAY"],
	[0.0, "TERRIBLE", -2, 0, "BLACK"],
]

static func missed_evaluation(bed_time: Variant, wake_time: Variant) -> Dictionary:
	return Types.night_evaluation(bed_time, wake_time, 0, "MISSED", 0, 0, "BLACK")

static func clamp_value(value: float, minimum: float, maximum: float) -> float:
	return minf(maxf(value, minimum), maximum)

static func evaluate_night(window: Dictionary, bed_time: Variant, wake_time: Variant, modifiers: Dictionary = {}) -> Dictionary:
	if bed_time == null or wake_time == null:
		return missed_evaluation(bed_time, wake_time)
	var duration := float(wake_time) - float(bed_time)
	if duration <= 0 or duration > SESSION_LIMIT_MIN:
		return missed_evaluation(bed_time, wake_time)
	var target := float(window.wakeMin) - float(window.bedMin)
	var bed_dev := absf(bed_time - window.bedMin) - float(modifiers.get("bedTolerance", 0))
	var wake_dev := absf(wake_time - window.wakeMin) - float(modifiers.get("wakeTolerance", 0))
	var penalty := clampf(bed_dev, 0.0, MAX_DEVIATION_MIN) * PENALTY_PER_MIN
	penalty += clampf(wake_dev, 0.0, MAX_DEVIATION_MIN) * PENALTY_PER_MIN
	penalty += clampf(target - duration, 0.0, SHORTFALL_CAP_MIN) * PENALTY_PER_MIN
	if not modifiers.get("skipOversleepPenalty", false) and duration > target + OVERSLEEP_GRACE_MIN:
		penalty += OVERSLEEP_PENALTY
	var score := clamp_value(100.0 - penalty, 0.0, 100.0)
	for band: Array in OUTCOMES:
		if score >= band[0]:
			return Types.night_evaluation(bed_time, wake_time, score, band[1], band[2], band[3], band[4])
	return missed_evaluation(bed_time, wake_time)
