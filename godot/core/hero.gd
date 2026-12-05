class_name SleepHero
extends RefCounted

const Types := preload("res://core/types.gd")
const HERO_GRID := [
	["monk", "ranger", "druid"],
	["rogue", "knight", "paladin"],
	["ninja", "mage", "warlock"],
]

static func assign_hero(window: Dictionary) -> String:
	var row := 0 if window.bedMin < 600 else (1 if window.bedMin < 720 else 2)
	var duration: float = window.wakeMin - window.bedMin
	var col := 0 if duration < 480 else (1 if duration < 540 else 2)
	return HERO_GRID[row][col]

static func hero_name(type: String) -> String:
	return type.left(1).to_upper() + type.substr(1)

static func fresh_hero(window: Dictionary) -> Dictionary:
	var type := assign_hero(window)
	return Types.hero(type, hero_name(type), 1, 0)
