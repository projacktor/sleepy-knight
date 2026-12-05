class_name AndroidBridge
extends RefCounted
## Device services only. Hold a reference while subscribed to native signals.

signal locale_changed(payload: Dictionary)
signal plugin_event(event_name: String, payload: Dictionary)

static var _logged_unavailable := false
var _plugin: Object


func _init() -> void:
	if Engine.has_singleton("EightBitSleep"):
		_plugin = Engine.get_singleton("EightBitSleep")
		_plugin.connect(&"locale_changed", locale_changed.emit)
		_plugin.connect(&"plugin_event", plugin_event.emit)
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


func get_pending_widget_actions() -> Array[Dictionary]:
	var actions: Array[Dictionary] = []
	if _plugin:
		actions.assign(_plugin.call(&"getPendingWidgetActions"))
	return actions
