class_name SleepArtifacts
extends RefCounted

const Clock := preload("res://core/time.gd")
const Levels := preload("res://core/levels.gd")

const ARTIFACTS := {
	"iron_armor": {"id": "iron_armor", "name": "Iron Armor", "kind": "equipment", "slot": "armor", "section": "armor", "implemented": true},
	"phoenix_feather": {"id": "phoenix_feather", "name": "Phoenix Feather", "kind": "consumable", "slot": null, "section": "utilities", "implemented": true},
	"hourglass": {"id": "hourglass", "name": "Hourglass", "kind": "consumable", "slot": null, "section": "utilities", "implemented": true},
	"lucky_coin": {"id": "lucky_coin", "name": "Lucky Coin", "kind": "consumable", "slot": null, "section": "utilities", "implemented": true},
	"second_wind": {"id": "second_wind", "name": "Second Wind", "kind": "equipment", "slot": "utilities", "section": "utilities", "implemented": true},
	"coffee_amulet": {"id": "coffee_amulet", "name": "Coffee Amulet", "kind": "equipment", "slot": "utilities", "section": "utilities", "implemented": true},
	"alarm_bell": {"id": "alarm_bell", "name": "Alarm Bell", "kind": "equipment", "slot": "utilities", "section": "utilities", "implemented": true},
	"warm_blanket": {"id": "warm_blanket", "name": "Warm Blanket", "kind": "equipment", "slot": "utilities", "section": "utilities", "implemented": true},
	"night_watch": {"id": "night_watch", "name": "Night Watch", "kind": "equipment", "slot": "utilities", "section": "utilities", "implemented": true},
}

static func can_equip_in_slot(id: String, slot: String) -> bool:
	return ARTIFACTS.has(id) and ARTIFACTS[id].slot == slot

static func consume_artifact(artifacts: Array, id: String) -> Array:
	var remaining := artifacts.duplicate()
	remaining.erase(id)
	return remaining

static func apply_hourglass(state: Dictionary, date: String, now_ms: int) -> Variant:
	if not state.artifacts.has("hourglass") or date < Clock.today_date(now_ms - Clock.DAY_MS):
		return null
	for i in state.nights.size():
		var night: Dictionary = state.nights[i]
		if night.date != date:
			continue
		if night.outcome in ["GOOD", "PERFECT"]:
			return null
		var next := state.duplicate(true)
		next.nights[i].merge({"outcome": "GOOD", "score": maxf(night.score, 60), "hpDelta": 0, "pixel": "GRAY"}, true)
		next.hp = clampi(int(state.hp) - int(night.hpDelta), 0, Levels.MAX_HP)
		next.perfectWeekStreak = _tail_streak(next.nights)
		next.artifacts = consume_artifact(state.artifacts, "hourglass")
		return next
	return null

static func _tail_streak(nights: Array) -> int:
	var streak := 0
	for i in range(nights.size() - 1, -1, -1):
		if nights[i].hpDelta < 0 or nights[i].outcome == "MISSED":
			break
		streak += 1
	return mini(streak, Levels.PERFECT_WEEK_NIGHTS - 1)
