extends Node

const Bridge = preload("res://services/android_bridge.gd")
const PROBE_KEY := "bridge.probe"

var bridge := Bridge.new()
var received_locale := ""
var received_event := ""


func _ready() -> void:
	if not OS.is_debug_build():
		return
	bridge.locale_changed.connect(_on_locale_changed)
	bridge.plugin_event.connect(_on_plugin_event)
	if not OS.has_feature("android"):
		var fallback_ok := (bridge.get_version() == "" and bridge.get_locale() == "en"
				and not bridge.secure_put(PROBE_KEY, "probe") and bridge.secure_get(PROBE_KEY) == ""
				and not bridge.secure_erase(PROBE_KEY) and not bridge.set_locale("ru")
				and not bridge.share_text("", "probe") and not bridge.share_image("", "")
				and bridge.get_pending_widget_actions().is_empty())
		print("[plugin_dev] desktop fallback=", fallback_ok)
		get_tree().quit(0 if fallback_ok else 1)
		return
	var version := bridge.get_version()
	var stored := bridge.secure_put(PROBE_KEY, "probe") and bridge.secure_get(PROBE_KEY) == "probe"
	var erased := bridge.secure_erase(PROBE_KEY) and bridge.secure_get(PROBE_KEY) == ""
	print("[plugin_dev] version=", version, " secure round trip=", stored, " erased=", erased)
	var taps := bridge.get_pending_widget_actions()
	var drained := bridge.get_pending_widget_actions().is_empty()
	print("[plugin_dev] widget taps=", taps.size(), " repeat empty=", drained)
	for tap in taps:
		drained = drained and tap.get("action") in ["sleep", "wake"] and tap.get("atMin") is int \
				and tap.get("tapTimestamp") is int and tap.get("uniqueId") is String
	var original := bridge.get_locale()
	if original == "ru":
		bridge.set_locale("en")
	var changed := bridge.set_locale("ru") and bridge.get_locale() == "ru"
	for frame in 120:
		if received_locale == "ru" and received_event == "ru":
			break
		await get_tree().process_frame
	var ok := (not version.is_empty() and stored and erased and changed and drained
			and received_locale == "ru" and received_event == "ru")
	print("[plugin_dev] Android bridge PASS" if ok else "[plugin_dev] Android bridge FAIL")
	bridge.set_locale(original)
	_check_requested_share()


func _check_requested_share() -> void:
	const REQUEST := "user://plugin_dev_share"
	if not FileAccess.file_exists(REQUEST):
		return
	var mode := FileAccess.get_file_as_string(REQUEST).strip_edges()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(REQUEST))
	var queued := false
	if mode == "text":
		queued = bridge.share_text("Bridge probe", "Share sheet probe")
	elif mode == "image":
		var image := Image.create_empty(2, 2, false, Image.FORMAT_RGBA8)
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://share"))
		if image.save_png("user://share/bridge-probe.png") == OK:
			queued = bridge.share_image("user://share/bridge-probe.png", "Bridge probe")
	print("[plugin_dev] share ", mode, " queued=", queued)


func _on_locale_changed(payload: Dictionary) -> void:
	received_locale = payload.get("locale", "")
	print("[plugin_dev] locale_changed locale=", received_locale)


func _on_plugin_event(event_name: String, payload: Dictionary) -> void:
	if event_name == "locale_changed":
		received_event = payload.get("locale", "")
	print("[plugin_dev] plugin_event name=", event_name, " locale=", payload.get("locale", ""))
