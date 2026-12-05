class_name ArtifactsMeta
extends RefCounted
## UI-safe artifact/cosmetic metadata, ported 1:1 from src/ui/artifactsMeta.ts.
## Screens import this instead of the engine rules: the tables are a plain copy
## with no gameplay dependencies.
##
## Strings are English msgids from godot/i18n/*.po, translated through
## TranslationServer (static code cannot call the scene-tree `tr()` helper).
## Icon lookup mirrors src/screens/bagMeta.ts: `art_<id>` first, then
## `cos_<id without cosmetic_ prefix>`. Ember Glow and Golden Skin have no
## generated icon, so icon_path() returns "" for them.

const ARTIFACT_IDS: Array[StringName] = [
	&"iron_armor",
	&"phoenix_feather",
	&"hourglass",
	&"lucky_coin",
	&"second_wind",
	&"coffee_amulet",
	&"alarm_bell",
	&"warm_blanket",
	&"night_watch",
]

const COSMETIC_IDS: Array[StringName] = [
	&"cosmetic_ember",
	&"cosmetic_hat",
	&"cosmetic_aura",
	&"cosmetic_pet",
	&"cosmetic_frame",
	&"cosmetic_gold",
]

const ARTIFACT_META: Dictionary = {
	&"iron_armor": {
		"id": &"iron_armor",
		"name": "Iron Armor",
		"kind": "equipment",
		"slot": "armor",
		"section": "armor",
	},
	&"phoenix_feather": {
		"id": &"phoenix_feather",
		"name": "Phoenix Feather",
		"kind": "consumable",
		"slot": "",
		"section": "utilities",
	},
	&"hourglass": {
		"id": &"hourglass",
		"name": "Hourglass",
		"kind": "consumable",
		"slot": "",
		"section": "utilities",
	},
	&"lucky_coin": {
		"id": &"lucky_coin",
		"name": "Lucky Coin",
		"kind": "consumable",
		"slot": "",
		"section": "utilities",
	},
	&"second_wind": {
		"id": &"second_wind",
		"name": "Second Wind",
		"kind": "equipment",
		"slot": "utilities",
		"section": "utilities",
	},
	&"coffee_amulet": {
		"id": &"coffee_amulet",
		"name": "Coffee Amulet",
		"kind": "equipment",
		"slot": "utilities",
		"section": "utilities",
	},
	&"alarm_bell": {
		"id": &"alarm_bell",
		"name": "Alarm Bell",
		"kind": "equipment",
		"slot": "utilities",
		"section": "utilities",
	},
	&"warm_blanket": {
		"id": &"warm_blanket",
		"name": "Warm Blanket",
		"kind": "equipment",
		"slot": "utilities",
		"section": "utilities",
	},
	&"night_watch": {
		"id": &"night_watch",
		"name": "Night Watch",
		"kind": "equipment",
		"slot": "utilities",
		"section": "utilities",
	},
}

const COSMETIC_META: Dictionary = {
	&"cosmetic_ember": {
		"id": &"cosmetic_ember",
		"name": "Ember Glow",
		"kind": "cosmetic",
		"slot": "",
		"section": "charm",
	},
	&"cosmetic_hat": {
		"id": &"cosmetic_hat",
		"name": "Adventurer Hat",
		"kind": "cosmetic",
		"slot": "",
		"section": "charm",
	},
	&"cosmetic_aura": {
		"id": &"cosmetic_aura",
		"name": "Mystic Aura",
		"kind": "cosmetic",
		"slot": "",
		"section": "charm",
	},
	&"cosmetic_pet": {
		"id": &"cosmetic_pet",
		"name": "Pixel Pet",
		"kind": "cosmetic",
		"slot": "",
		"section": "charm",
	},
	&"cosmetic_frame": {
		"id": &"cosmetic_frame",
		"name": "Hero Frame",
		"kind": "cosmetic",
		"slot": "",
		"section": "charm",
	},
	&"cosmetic_gold": {
		"id": &"cosmetic_gold",
		"name": "Golden Skin",
		"kind": "cosmetic",
		"slot": "",
		"section": "charm",
	},
}

const ARTIFACT_DESCRIPTIONS: Dictionary = {
	&"iron_armor": "Absorbs one HP loss, then breaks. Works automatically.",
	&"phoenix_feather": "On death, offer to rise from the ashes. One use.",
	&"hourglass": "Upgrades one bad night from the last 24 h to GOOD.",
	&"lucky_coin": "Your next chest is guaranteed Rare or better.",
	&"second_wind": "First TERRIBLE night each week: -1 HP instead of -2. Equip to activate.",
	&"coffee_amulet": "Bedtime tolerance +30 min for 7 days.",
	&"alarm_bell": "Wake-up tolerance +30 min for 7 days.",
	&"warm_blanket": "No oversleep penalty while equipped.",
	&"night_watch": "One missed check-in per week is auto-filled as GOOD. Equip to activate.",
}


## Metadata for an artifact or cosmetic; {} for unknown ids.
static func item_meta(id: StringName) -> Dictionary:
	if ARTIFACT_META.has(id):
		return ARTIFACT_META[id] as Dictionary
	if COSMETIC_META.has(id):
		return COSMETIC_META[id] as Dictionary
	return {}


## Localized name (English msgid -> TranslationServer).
static func display_name(id: StringName) -> String:
	var meta: Dictionary = item_meta(id)
	if meta.is_empty():
		return _humanize(id)
	return String(TranslationServer.translate(StringName(str(meta.get("name", "")))))


## Localized artifact description; "" for cosmetics and unknown ids.
static func description(id: StringName) -> String:
	if not ARTIFACT_DESCRIPTIONS.has(id):
		return ""
	return String(
		TranslationServer.translate(StringName(str(ARTIFACT_DESCRIPTIONS[id])))
	)


## `res://assets/icons/...` for a known item, or "" when no icon exists.
static func icon_path(id: StringName) -> String:
	var path: String = ""
	if ARTIFACT_META.has(id):
		path = "res://assets/icons/art_%s.png" % String(id)
	elif COSMETIC_META.has(id):
		var short_id: String = String(id).trim_prefix("cosmetic_")
		path = "res://assets/icons/cos_%s.png" % short_id
	if path.is_empty() or not ResourceLoader.exists(path):
		return ""
	return path


## Equipment only goes in its declared slot; unknown and consumable ids: false.
static func can_equip_in_slot(id: StringName, slot: String) -> bool:
	var meta: Dictionary = item_meta(id)
	if meta.is_empty():
		return false
	return str(meta.get("slot", "")) == slot


## Section filter used by the bag pickers ("armor", "utilities", "charm").
static func is_in_section(id: StringName, section: String) -> bool:
	var meta: Dictionary = item_meta(id)
	if meta.is_empty():
		return false
	return str(meta.get("section", "")) == section


## Group an owned-item list into id -> count, preserving every duplicate.
static func count_items(ids: Array) -> Dictionary[StringName, int]:
	var counts: Dictionary[StringName, int] = {}
	for raw: Variant in ids:
		var id := StringName(str(raw))
		counts[id] = int(counts.get(id, 0)) + 1
	return counts


## Number of copies of one id in an owned-item list.
static func count_item(ids: Array, id: StringName) -> int:
	var total: int = 0
	for raw: Variant in ids:
		if StringName(str(raw)) == id:
			total += 1
	return total


static func _humanize(id: StringName) -> String:
	var parts: PackedStringArray = String(id).split("_")
	for index: int in range(parts.size()):
		if not parts[index].is_empty():
			parts[index] = parts[index].substr(0, 1).to_upper() + parts[index].substr(1)
	return " ".join(parts)
