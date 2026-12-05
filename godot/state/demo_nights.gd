extends RefCounted

const Types := preload("res://core/types.gd")
const WINDOW := {"bedMin": 690, "wakeMin": 1140}
const MAX_DEATH_NIGHTS := 10

# Only the fresh-install demo uses the booth fixture from src/contracts/mock.ts.
# src/systems/demoMode.ts keeps an existing player's hero, items and pending marks.
static func playable_game() -> Dictionary:
	var game := Types.empty_game()
	game.merge({"hero": Types.hero("knight", "Knight", 2, 840), "window": WINDOW.duplicate(), "hp": 6,
		"perfectWeekStreak": 3, "artifacts": ["iron_armor"], "onboardingDone": true, "demoMode": true}, true)
	game.equipped.armor = "iron_armor"
	var scores := [100.0, 71.0, 92.0, 55.0, 88.0, 64.0, 31.0, 78.0, 95.0, 83.0]
	var bands := ["PERFECT", "GOOD", "PERFECT", "BAD", "PERFECT", "GOOD", "TERRIBLE", "GOOD", "PERFECT", "GOOD"]
	var deltas := {"PERFECT": 1, "GOOD": 0, "BAD": -1, "TERRIBLE": -2}
	var pixels := {"PERFECT": "GOLD", "GOOD": "GRAY", "BAD": "GRAY", "TERRIBLE": "BLACK"}
	for i in scores.size():
		var outcome: String = bands[i]
		game.nights.append(Types.night_record("2026-07-%02d" % (12 + i), WINDOW.bedMin, WINDOW.wakeMin,
			{"score": scores[i], "outcome": outcome, "hpDelta": deltas[outcome], "pixel": pixels[outcome]}))
	return game

static func wake_min(window: Dictionary, kind: String) -> int:
	# src/systems/demoNights.ts feeds synthetic marks through real scoring and protection.
	return int(window.wakeMin) - int({"perfect": 0, "bad": 120, "death": 200}[kind])
