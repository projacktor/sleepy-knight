class_name SleepTurn
extends RefCounted

const Artifacts := preload("res://core/artifacts.gd")
const Levels := preload("res://core/levels.gd")
const Night := preload("res://core/night.gd")
const Types := preload("res://core/types.gd")

static func apply_night_turn(state: Dictionary, options: Dictionary) -> Dictionary:
	var watch := options.bedTime == null and options.wakeTime == null and bool(options.nightWatchAvailable)
	var evaluation := _score(state, options, watch)
	var applied := Levels.apply_night_outcome(evaluation, {
		"hp": state.hp, "graceNight": state.nights.is_empty(), "secondWindAvailable": options.secondWindAvailable,
		"ironArmorEquipped": state.equipped.armor == "iron_armor", "artifacts": state.artifacts,
	})
	var game := state.duplicate(true)
	evaluation.hpDelta = applied.hpDelta
	game.hp = applied.hp
	game.perfectWeekStreak = Levels.update_streak(state.perfectWeekStreak, applied.hpDelta, evaluation.outcome).streak
	var level_gain := 0
	if game.hero != null:
		var xp := int(game.hero.xp) + int(applied.xp)
		level_gain = Levels.level_for_xp(xp) - Levels.level_for_xp(game.hero.xp)
		game.hero.xp = xp
		game.hero.level += level_gain
	if applied.ironArmorConsumed:
		game.artifacts = Artifacts.consume_artifact(state.artifacts, "iron_armor")
		game.equipped.armor = null
	var bed: Variant = state.window.bedMin if watch and state.window != null else options.bedTime
	var wake: Variant = state.window.wakeMin if watch and state.window != null else options.wakeTime
	game.nights.append(Types.night_record(options.date, bed, wake, evaluation))
	return {
		"game": game, "evaluation": evaluation, "leveledUp": level_gain > 0, "died": applied.died,
		"ironArmorConsumed": applied.ironArmorConsumed, "secondWindUsed": applied.secondWindUsed, "nightWatchUsed": watch,
	}

static func _score(state: Dictionary, options: Dictionary, watch: bool) -> Dictionary:
	if watch:
		return Types.night_evaluation(state.window.bedMin if state.window != null else 690,
			state.window.wakeMin if state.window != null else 1140, 60, "GOOD", 0, 60, "GRAY")
	if state.window == null:
		return Night.missed_evaluation(options.bedTime, options.wakeTime)
	var mods := {}
	match state.equipped.utilities:
		"warm_blanket": mods.skipOversleepPenalty = true
		"coffee_amulet": mods.bedTolerance = 30
		"alarm_bell": mods.wakeTolerance = 30
	return Night.evaluate_night(state.window, options.bedTime, options.wakeTime, mods)
