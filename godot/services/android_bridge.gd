class_name AndroidBridge
extends RefCounted
## Device services only. Hold a reference while subscribed to native signals.

signal locale_changed(payload: Dictionary)
signal plugin_event(event_name: String, payload: Dictionary)
signal nfc_scanned(payload: Dictionary)
signal deep_link_received(payload: Dictionary)

static var _logged_unavailable := false
var _plugin: Object


func _init() -> void:
	if Engine.has_singleton("EightBitSleep"):
		_plugin = Engine.get_singleton("EightBitSleep")
		_plugin.connect(&"locale_changed", locale_changed.emit)
		_plugin.connect(&"plugin_event", plugin_event.emit)
		_plugin.connect(&"nfc_scanned", nfc_scanned.emit)
		_plugin.connect(&"deep_link_received", deep_link_received.emit)
	elif not _logged_unavailable:
		_logged_unavailable = true
		print("[AndroidBridge] EightBitSleep unavailable; native services disabled.")


func get_version() -> String:
	return _plugin.call(&"getVersion") if _plugin else ""


func secure_put(key: String, value: String) -> bool:
	return _plugin.call(&"securePut", key, value) if _plugin else false


func secure_get(key: String) -> String:
	return _plugin.call(&"secureGet", key) if _plugin else ""


func secure_erase(key: String) -> bool:
	return _plugin.call(&"secureErase", key) if _plugin else false


func set_locale(locale: String) -> bool:
	return _plugin.call(&"setLocale", locale) if _plugin else false


func get_locale() -> String:
	return _plugin.call(&"getLocale") if _plugin else "en"


func share_text(title: String, text: String) -> bool:
	return _plugin.call(&"shareText", title, text) if _plugin else false


func share_image(path: String, title: String) -> bool:
	if not _plugin:
		return false
	return _plugin.call(&"shareImage", ProjectSettings.globalize_path(path), title)


## Non-destructive: entries stay queued until `ack_widget_actions` confirms the save.
func peek_pending_widget_actions() -> Array[Dictionary]:
	var actions: Array[Dictionary] = []
	if _plugin:
		actions.assign(_plugin.call(&"peekPendingWidgetActions"))
	return actions


## Backwards-compatible alias for the stage A name; it no longer drains.
func get_pending_widget_actions() -> Array[Dictionary]:
	return peek_pending_widget_actions()


func ack_widget_actions(ids: Array) -> bool:
	if not _plugin:
		return false
	return _plugin.call(&"ackWidgetActions", JSON.stringify(ids))


func update_widgets(snapshot_json: String) -> bool:
	return _plugin.call(&"updateWidgets", snapshot_json) if _plugin else false


func are_notifications_permitted() -> bool:
	return _plugin.call(&"areNotificationsPermitted") if _plugin else false


func request_notifications_permission() -> bool:
	return _plugin.call(&"requestNotificationsPermission") if _plugin else false


func sync_notifications(config_json: String) -> bool:
	return _plugin.call(&"syncNotifications", config_json) if _plugin else false


func cancel_notifications() -> bool:
	return _plugin.call(&"cancelNotifications") if _plugin else false


func sync_alarm(config_json: String) -> bool:
	return _plugin.call(&"syncAlarm", config_json) if _plugin else false


func cancel_alarm() -> bool:
	return _plugin.call(&"cancelAlarm") if _plugin else false


func get_next_alarm_at_ms() -> int:
	return _plugin.call(&"getNextAlarmAtMs") if _plugin else 0


func can_schedule_exact_alarms() -> bool:
	return _plugin.call(&"canScheduleExactAlarms") if _plugin else false


func open_exact_alarm_settings() -> bool:
	return _plugin.call(&"openExactAlarmSettings") if _plugin else false


func is_nfc_supported() -> bool:
	return _plugin.call(&"isNfcSupported") if _plugin else false


func is_nfc_enabled() -> bool:
	return _plugin.call(&"isNfcEnabled") if _plugin else false


func start_nfc_scan() -> bool:
	return _plugin.call(&"startNfcScan") if _plugin else false


func stop_nfc_scan() -> bool:
	return _plugin.call(&"stopNfcScan") if _plugin else false


func consume_pending_deep_link() -> String:
	return _plugin.call(&"consumePendingDeepLink") if _plugin else ""
