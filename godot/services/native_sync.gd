class_name NativeSync
extends Node
## Services-layer coordinator between Godot state and the Kotlin plugin.
##
## `AndroidBridge` is a `RefCounted`, so the bridge lives here for as long as the
## app does: native signals (`deep_link_received`, `plugin_event`) only reach
## Godot while something holds the instance that subscribed to them.
##
## One direction per input: game state flows out to widgets, reminders and the
## alarm; a widget tap or a deep link flows back in as data that `GameState`
## alone decides about. Opening a link never marks a check-in, and this file
## never touches `ui/` or `scenes/` (AGENTS.md layer rule) — screens drive it
## through the methods below and listen to its signals.
##
## Either mount it as an autoload or add it as a child of a screen and call
## nothing else: `_ready()` binds `/root/GameState` and `/root/Locale`, drains the
## crash-safe widget queue, consumes the cold-start link and syncs everything.

signal deep_link_requested(uri: String)
signal widget_actions_drained(summary: Dictionary)
signal settings_changed(settings: Dictionary)

const Bridge := preload("res://services/android_bridge.gd")
const Replay := preload("res://services/widget_replay.gd")
const TimeMod := preload("res://core/time.gd")
const Levels := preload("res://core/levels.gd")

## Whitelist from `godot/android_plugin/README.md`. An unlisted host is logged and
## dropped: a link must never name a scene path.
const DEEP_LINKS: PackedStringArray = [
	"eightbitsleep://morning",
	"eightbitsleep://evening",
	"eightbitsleep://home",
	"eightbitsleep://settings",
]

## Native defaults: `alarm_wake_min` -1 means "follow the sleep window".
const SETTINGS_FILE := "user://settings.cfg"
const NOTIFICATIONS_SECTION := "notifications"
const ALARM_SECTION := "alarm"
const ENABLED_KEY := "enabled"
const WAKE_MIN_KEY := "wake_min"
const FALLBACK_WAKE_MIN := 1140 # 07:00, AlarmConfig.DEFAULT_WAKE_MIN

var settings_path: String = SETTINGS_FILE
var _bridge: Object = null
var _game: Node = null
var _locale: Node = null
var _notifications_enabled := true
var _alarm_enabled := false
var _alarm_wake_min := -1


func _init(bridge: Object = null, path: String = SETTINGS_FILE) -> void:
	settings_path = path
	_load_settings()
	set_bridge(bridge if bridge != null else Bridge.new())


func _ready() -> void:
	attach()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED:
		on_foreground()


## The one live coordinator, wherever this node is mounted. `project.godot` may or
## may not autoload it yet, so a screen asks for the shared instance instead of
## stacking a second bridge on the same native queue. Mounting it under /root also
## keeps widget replay and reminder sync running between screens.
static func ensure_instance() -> Node:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	var shared: Node = tree.root.get_node_or_null(^"NativeSync")
	if shared != null:
		return shared
	var created := NativeSync.new()
	created.name = &"NativeSync"
	tree.root.add_child(created)
	return created


## The live bridge. Screens pass NFC / notification events through it.
func get_bridge() -> Object:
	return _bridge


## Swap the bridge (tests inject a recorder). Keeps exactly one signal subscription.
func set_bridge(bridge: Object) -> void:
	if bridge == _bridge:
		return
	if _bridge != null and is_instance_valid(_bridge):
		if _bridge.has_signal(&"deep_link_received"):
			_bridge.disconnect(&"deep_link_received", _on_deep_link)
		if _bridge.has_signal(&"locale_changed"):
			_bridge.disconnect(&"locale_changed", _on_native_locale)
	_bridge = bridge
	if _bridge == null:
		return
	if _bridge.has_signal(&"deep_link_received"):
		_bridge.connect(&"deep_link_received", _on_deep_link)
	if _bridge.has_signal(&"locale_changed"):
		_bridge.connect(&"locale_changed", _on_native_locale)


## Bind game state and the locale service, then run the startup pass. Idempotent,
## so a host that constructs this node by hand can pass its own instances.
func attach(game: Node = null, locale: Node = null) -> void:
	_game = game if game != null else get_node_or_null("/root/GameState") as Node
	_locale = locale if locale != null else get_node_or_null("/root/Locale") as Node
	if _game != null and not _game.is_connected(&"changed", _on_state_changed):
		_game.connect(&"changed", _on_state_changed)
	if _locale != null and not _locale.is_connected(&"locale_changed", _on_locale_changed):
		_locale.connect(&"locale_changed", _on_locale_changed)
	if _game != null and not bool(_game.get("is_hydrated")):
		# Wait for the restore: draining before it would only report save_failed.
		if not _game.is_connected(&"hydrated", _on_hydrated):
			_game.connect(&"hydrated", _on_hydrated)
		return
	on_foreground()


## Startup and every Android resume: replay widget taps, take the cold-start link,
## hand the saved locale to Android and push the whole snapshot out.
func on_foreground() -> void:
	drain_widget_actions()
	consume_deep_link()
	apply_locale(current_locale())
	sync_now()


## Applies queued `SleepToggle` taps exactly once, using each tap's own time.
func drain_widget_actions() -> Dictionary:
	var summary: Dictionary = Replay.drain(_game, _bridge)
	if int(summary.get("peeked", 0)) > 0:
		widget_actions_drained.emit(summary)
	return summary


## Reads the cold-start link once; warm links arrive through `deep_link_received`.
func consume_deep_link() -> String:
	var uri: String = String(_bridge.consume_pending_deep_link()) if _bridge != null else ""
	return uri if _emit_deep_link(uri) else ""


## Route a whitelisted link. Returns false and logs for anything else.
func _emit_deep_link(uri: String) -> bool:
	if uri.is_empty():
		return false
	if uri not in DEEP_LINKS:
		push_warning("NativeSync: ignoring unknown deep link %s" % uri)
		return false
	deep_link_requested.emit(uri)
	return true


func current_locale() -> String:
	return String(_locale.get_locale()) if _locale != null else ""


## Push the canonical locale so widgets, reminders and the alarm screen switch too.
func apply_locale(locale: String) -> bool:
	if _bridge == null or locale.is_empty():
		return false
	return bool(_bridge.set_locale(locale))


func sync_now() -> bool:
	if _bridge == null:
		return false
	var synced := true
	if _game != null:
		synced = bool(_bridge.update_widgets(JSON.stringify(widget_snapshot(_game.state)))) and synced
	synced = sync_reminders() and synced
	return sync_alarm() and synced


func sync_reminders() -> bool:
	if _bridge == null:
		return false
	var window: Variant = _game.window if _game != null else null
	if not _notifications_enabled or window == null:
		return bool(_bridge.cancel_notifications())
	return bool(_bridge.sync_notifications(JSON.stringify({
		"bedMin": int(window.bedMin),
		"wakeMin": int(window.wakeMin),
		"lastWakeDateUtc": last_wake_date(_game.history),
	})))


## The alarm is off until the player opts in (`PLAN.md` stage 6) and dismissing a
## ring never writes a check-in, so syncing it can never change HP or XP.
func sync_alarm() -> bool:
	if _bridge == null:
		return false
	return bool(_bridge.sync_alarm(JSON.stringify({
		"enabled": _alarm_enabled,
		"wakeMin": effective_alarm_wake_min(),
	})))


func cancel_alarm() -> bool:
	return bool(_bridge.cancel_alarm()) if _bridge != null else false


## Home-screen widget payload, exactly the keys `widget_snapshot_json` documents.
static func widget_snapshot(store: Dictionary) -> Dictionary:
	var game: Variant = store.get("game")
	var hero: Variant = game.get("hero") if game is Dictionary else null
	var has_hero := hero is Dictionary
	var bed: Variant = store.get("pendingBedTime")
	return {
		"heroType": String(hero.type) if has_hero else "",
		"heroName": String(hero.name) if has_hero else "",
		"level": int(hero.level) if has_hero else 0,
		"hp": int(game.hp) if game is Dictionary else 0,
		"maxHp": Levels.MAX_HP,
		"streak": int(game.perfectWeekStreak) if game is Dictionary else 0,
		"isSleeping": bed != null,
		"pendingBedTime": bed,
		"hasHero": has_hero,
	}


## The UTC date of the newest recorded wake-up; "" when there is none. Only that
## day's morning reminder is suppressed, so a stale date cannot skip the push.
static func last_wake_date(nights: Array) -> String:
	for index: int in range(nights.size() - 1, -1, -1):
		var night: Variant = nights[index]
		if night is Dictionary and night.get("wakeTime") != null and night.get("date") is String:
			return String(night.date)
	return ""


func notifications_enabled() -> bool:
	return _notifications_enabled


func alarm_enabled() -> bool:
	return _alarm_enabled


## -1 while the alarm follows the sleep window, otherwise the player's own minute.
func alarm_wake_min_choice() -> int:
	return _alarm_wake_min


func effective_alarm_wake_min() -> int:
	var window: Variant = _game.window if _game != null else null
	if _alarm_wake_min >= 0:
		return _alarm_wake_min
	return int(window.wakeMin) if window != null else FALLBACK_WAKE_MIN


func set_notifications_enabled(enabled: bool) -> bool:
	if enabled == _notifications_enabled:
		return persist_settings()
	_notifications_enabled = enabled
	return _apply_settings()


func set_alarm_enabled(enabled: bool) -> bool:
	if enabled == _alarm_enabled:
		return persist_settings()
	_alarm_enabled = enabled
	return _apply_settings()


## `minutes` -1 returns the alarm to the sleep window; a negative other than -1 is
## rejected, as is a minute outside one day.
func set_alarm_wake_min(minutes: int) -> bool:
	if minutes != -1 and (minutes < 0 or minutes >= TimeMod.DAY_MIN):
		push_warning("NativeSync: rejected alarm minute %d" % minutes)
		return false
	if minutes == _alarm_wake_min:
		return persist_settings()
	_alarm_wake_min = minutes
	return _apply_settings()


func are_notifications_permitted() -> bool:
	return bool(_bridge.are_notifications_permitted()) if _bridge != null else false


func request_notifications_permission() -> bool:
	return bool(_bridge.request_notifications_permission()) if _bridge != null else false


func can_schedule_exact_alarms() -> bool:
	return bool(_bridge.can_schedule_exact_alarms()) if _bridge != null else false


func open_exact_alarm_settings() -> bool:
	return bool(_bridge.open_exact_alarm_settings()) if _bridge != null else false


func next_alarm_at_ms() -> int:
	return int(_bridge.get_next_alarm_at_ms()) if _bridge != null else 0


## True only when the Kotlin plugin answers: off Android every bridge call returns a
## default, so `can_schedule_exact_alarms()` would be false without anything to fix.
func has_native_plugin() -> bool:
	return _bridge != null and not String(_bridge.get_version()).is_empty()


## Stage 6 gate: an enabled alarm on Android 12+ without `SCHEDULE_EXACT_ALARM`
## rings late, so Settings offers the system screen. Never shown on desktop.
func needs_exact_alarm_prompt() -> bool:
	return _alarm_enabled and has_native_plugin() and not bool(_bridge.can_schedule_exact_alarms())


func settings() -> Dictionary:
	return {
		"notifications": _notifications_enabled,
		"alarm": _alarm_enabled,
		"alarm_wake_min": _alarm_wake_min,
		"effective_wake_min": effective_alarm_wake_min(),
	}


## The `[notifications]` / `[alarm]` sections only: AudioService owns `[audio]` in
## the same file, so the ConfigFile is read before it is written back.
func persist_settings() -> bool:
	var file := ConfigFile.new()
	file.load(settings_path)
	file.set_value(NOTIFICATIONS_SECTION, ENABLED_KEY, _notifications_enabled)
	file.set_value(ALARM_SECTION, ENABLED_KEY, _alarm_enabled)
	file.set_value(ALARM_SECTION, WAKE_MIN_KEY, _alarm_wake_min)
	return file.save(settings_path) == OK


func _apply_settings() -> bool:
	var saved := persist_settings()
	sync_reminders()
	sync_alarm()
	settings_changed.emit(settings())
	return saved


func _load_settings() -> void:
	var file := ConfigFile.new()
	if file.load(settings_path) != OK:
		return
	_notifications_enabled = file.get_value(NOTIFICATIONS_SECTION, ENABLED_KEY, true) != false
	_alarm_enabled = file.get_value(ALARM_SECTION, ENABLED_KEY, false) == true
	var stored: Variant = file.get_value(ALARM_SECTION, WAKE_MIN_KEY, -1)
	if (stored is int or stored is float) and int(stored) >= -1 and int(stored) < TimeMod.DAY_MIN:
		_alarm_wake_min = int(stored)


func _on_state_changed() -> void:
	sync_now()


func _on_hydrated() -> void:
	if _game != null and _game.is_connected(&"hydrated", _on_hydrated):
		_game.disconnect(&"hydrated", _on_hydrated)
	on_foreground()


func _on_locale_changed(locale: String) -> void:
	apply_locale(locale)


func _on_native_locale(payload: Dictionary) -> void:
	# Android answered a locale we asked for; the service is the single writer, so
	# the round trip ends here instead of re-applying a stale tag.
	if _locale != null and _locale.has_method("refresh_system_locale"):
		_locale.call("refresh_system_locale")


func _on_deep_link(payload: Dictionary) -> void:
	_emit_deep_link(String(payload.get("uri", "")))
