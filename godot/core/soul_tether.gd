class_name SleepSoulTether
extends RefCounted

const ZONE_WIDTHS := [25, 18, 12]
const ROUNDS_TO_WIN := 2
const ROUND_COUNT := 3

static func round_zone_width(round_index: int) -> Variant:
	if round_index < 0:
		return null
	return ZONE_WIDTHS[mini(round_index, ZONE_WIDTHS.size() - 1)]

static func is_hit(cursor_pct: float, zone: Dictionary) -> bool:
	return cursor_pct >= zone.startPct and cursor_pct <= zone.startPct + zone.widthPct
