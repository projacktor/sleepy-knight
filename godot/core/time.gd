class_name SleepTime
extends RefCounted

const DAY_MIN := 1440
const NOON_MIN := 720
const DAY_MS := 86400000
const WEEK_MS := 7 * DAY_MS

static func now_night_line(local_datetime: Dictionary) -> int:
	return posmod(int(local_datetime.hour) * 60 + int(local_datetime.minute) - NOON_MIN, DAY_MIN)

static func today_date(now_ms: int) -> String:
	return Time.get_date_string_from_unix_time(floori(now_ms / 1000.0))

static func iso_stamp(now_ms: int) -> String:
	return "%s.%03dZ" % [Time.get_datetime_string_from_unix_time(floori(now_ms / 1000.0)), posmod(now_ms, 1000)]

static func is_within_ms(iso: Variant, now_ms: int, ms: int) -> bool:
	if iso == null:
		return false
	var then: Variant = parse_iso_ms(iso)
	return then != null and now_ms - then < ms

## Godot's Time parser ignores numeric offsets and fractional seconds. Keep both
## before comparing the JS Date timestamps used in saves and weekly charges.
static func parse_iso_ms(iso: String) -> Variant:
	if iso.length() < 10 or not iso.substr(0, 10).match("????-??-??"):
		return null
	var parts := iso.trim_suffix("Z").split("T", true, 1)
	var clock := parts[1] if parts.size() > 1 else "00:00:00"
	var offset_min := 0
	var sign := maxi(clock.find("+"), clock.find("-"))
	if sign >= 0:
		var offset := clock.substr(sign + 1).replace(":", "")
		if offset.length() != 4 or not offset.is_valid_int():
			return null
		offset_min = int(offset.left(2)) * 60 + int(offset.right(2))
		if clock[sign] == "-":
			offset_min = -offset_min
		clock = clock.left(sign)
	var millis := 0
	var fraction := clock.find(".")
	if fraction >= 0:
		var digits := clock.substr(fraction + 1)
		if not digits.is_valid_int() or not digits[0] in "0123456789":
			return null
		millis = int(digits.rpad(3, "0").left(3))
		clock = clock.left(fraction)
	if clock.length() == 5:
		clock += ":00"
	var datetime := Time.get_datetime_dict_from_datetime_string(parts[0] + "T" + clock, false)
	if datetime.is_empty():
		return null
	return (Time.get_unix_time_from_datetime_dict(datetime) - offset_min * 60) * 1000 + millis
