class_name SleepTypes
extends RefCounted

const HERO_TYPES := ["monk", "ranger", "druid", "rogue", "knight", "paladin", "ninja", "mage", "warlock"]
const NIGHT_OUTCOMES := ["PERFECT", "GOOD", "BAD", "TERRIBLE", "MISSED"]
const PIXEL_COLORS := ["GOLD", "GRAY", "BLACK"]
const ARTIFACT_IDS := ["iron_armor", "phoenix_feather", "hourglass", "coffee_amulet", "alarm_bell",
	"warm_blanket", "night_watch", "lucky_coin", "second_wind"]
const COSMETIC_IDS := ["cosmetic_ember", "cosmetic_hat", "cosmetic_aura", "cosmetic_pet", "cosmetic_frame", "cosmetic_gold"]
const CHEST_RARITIES := ["common", "rare", "epic"]
const FLAGS := {"levels": true, "chests": true, "healthSync": false, "eink": true, "selfieFace": false, "artGallery": true}

const Levels := preload("res://core/levels.gd")

static func sleep_window(bed_min: int, wake_min: int) -> Dictionary:
	return {"bedMin": bed_min, "wakeMin": wake_min}

static func hero(type: String, name: String, level: int, xp: int) -> Dictionary:
	return {"type": type, "name": name, "level": level, "xp": xp}

static func night_evaluation(bed: Variant, wake: Variant, score: float, outcome: String, hp_delta: int, xp: int, pixel: String) -> Dictionary:
	return {"bedTime": bed, "wakeTime": wake, "score": score, "outcome": outcome, "hpDelta": hp_delta, "xp": xp, "pixel": pixel}

static func night_record(date: String, bed: Variant, wake: Variant, evaluation: Dictionary) -> Dictionary:
	return {"date": date, "bedTime": bed, "wakeTime": wake, "score": evaluation.score,
		"outcome": evaluation.outcome, "hpDelta": evaluation.hpDelta, "pixel": evaluation.pixel}

static func chest_loot(rarity: String, artifact_id: Variant, cosmetic_id: Variant) -> Dictionary:
	return {"rarity": rarity, "artifactId": artifact_id, "cosmeticId": cosmetic_id}

static func empty_equipped() -> Dictionary:
	return {"armor": null, "utilities": null, "charm": null}

static func empty_game() -> Dictionary:
	return {
		"window": null, "hero": null, "hp": Levels.MAX_HP, "perfectWeekStreak": 0,
		"nights": [], "artifacts": [], "cosmetics": [], "equipped": empty_equipped(),
		"lastResurrectionAt": null, "onboardingDone": false, "demoMode": false,
	}

static func empty_meta() -> Dictionary:
	return {
		"windowChangedAt": null, "secondWindUsedAt": null, "nightWatchUsedAt": null,
		"coffeeAmuletActivatedAt": null, "alarmBellActivatedAt": null,
	}

static func initial_store() -> Dictionary:
	return {
		"game": empty_game(), "meta": empty_meta(), "pendingBedTime": null, "pendingWakeTime": null,
		"lastEvaluation": null, "pendingChest": false, "hydrated": false, "events": [],
	}
