class_name SleepChest
extends RefCounted

const Types := preload("res://core/types.gd")
const ARTIFACT_POOL := Types.ARTIFACT_IDS
const ARTIFACT_WEIGHTS := [
	["warm_blanket", 22], ["coffee_amulet", 17], ["alarm_bell", 17], ["night_watch", 14],
	["hourglass", 14], ["second_wind", 8], ["lucky_coin", 5], ["iron_armor", 2], ["phoenix_feather", 1],
]
const COMMON_COSMETICS := ["cosmetic_ember", "cosmetic_hat", "cosmetic_aura", "cosmetic_pet", "cosmetic_frame"]
const EPIC_COSMETICS := ["cosmetic_gold"]
const BASE_COMMON := 0.7
const BASE_RARE := 0.25
const BASE_EPIC := 0.05

static func roll_chest_loot(rng: Callable, guaranteed_rare_plus: bool = false) -> Dictionary:
	var roll: float = rng.call()
	if not guaranteed_rare_plus and roll < BASE_COMMON:
		return Types.chest_loot("common", null, _pick(rng, COMMON_COSMETICS))
	var rare_limit := BASE_RARE / (BASE_RARE + BASE_EPIC) if guaranteed_rare_plus else BASE_COMMON + BASE_RARE
	if roll < rare_limit:
		return Types.chest_loot("rare", _weighted_pick(rng), null)
	return Types.chest_loot("epic", null, _pick(rng, EPIC_COSMETICS))

static func _pick(rng: Callable, pool: Array) -> String:
	return pool[mini(floori(float(rng.call()) * pool.size()), pool.size() - 1)]

static func _weighted_pick(rng: Callable) -> String:
	var total := 0
	for entry: Array in ARTIFACT_WEIGHTS:
		total += int(entry[1])
	var roll := float(rng.call()) * total
	for entry: Array in ARTIFACT_WEIGHTS:
		roll -= float(entry[1])
		if roll <= 0.0:
			return entry[0]
	return ARTIFACT_WEIGHTS.back()[0]
