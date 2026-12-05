class_name SleepWindow
extends RefCounted

const Clock := preload("res://core/time.gd")
const MIN_SLEEP_MIN := 7 * 60
const MAX_SLEEP_MIN := 12 * 60

static func is_valid_window(window: Dictionary) -> bool:
	var duration: float = window.wakeMin - window.bedMin
	return duration >= MIN_SLEEP_MIN and duration <= MAX_SLEEP_MIN

static func format_clock(night_line_min: int) -> String:
	var clock_min := posmod(Clock.NOON_MIN + night_line_min, Clock.DAY_MIN)
	return "%02d:%02d" % [floori(clock_min / 60.0), clock_min % 60]

static func format_duration(minutes: int) -> String:
	return "%dh %02dm" % [floori(minutes / 60.0), minutes % 60]

static func now_night_line(local_datetime: Dictionary) -> int:
	return Clock.now_night_line(local_datetime)
