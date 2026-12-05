extends Node

const Bridge = preload("res://services/android_bridge.gd")
const Replay = preload("res://services/widget_replay.gd")
const PROBE_KEY := "bridge.probe"
const DEMO_SNAPSHOT := {
	"heroType": "knight",
	"heroName": "Knight",
	"level": 3,
	"hp": 5,
	"maxHp": 7,
	"streak": 2,
	"isSleeping": false,
	"pendingBedTime": null,
	"hasHero": true,
}

var bridge := Bridge.new()
var received_locale := ""
var received_event := ""
var received_nfc := ""
var received_deep_link := ""


func _ready() -> void:
	if not OS.is_debug_build():
		return
	bridge.locale_changed.connect(_on_locale_changed)
	bridge.plugin_event.connect(_on_plugin_event)
	bridge.nfc_scanned.connect(_on_nfc_scanned)
	bridge.deep_link_received.connect(_on_deep_link_received)
	if not OS.has_feature("android"):
		var fallback_ok := (bridge.get_version() == "" and bridge.get_locale() == "en"
				and not bridge.secure_put(PROBE_KEY, "probe") and bridge.secure_get(PROBE_KEY) == ""
				and not bridge.secure_erase(PROBE_KEY) and not bridge.set_locale("ru")
				and not bridge.share_text("", "probe") and not bridge.share_image("", "")
				and bridge.get_pending_widget_actions().is_empty()
				and not bridge.update_widgets("{}") and not bridge.ack_widget_actions([])
				and not bridge.are_notifications_permitted()
				and not bridge.request_notifications_permission()
				and not bridge.sync_notifications("{}") and not bridge.cancel_notifications()
				and not bridge.sync_alarm("{}") and not bridge.cancel_alarm()
				and bridge.get_next_alarm_at_ms() == 0
				and not bridge.can_schedule_exact_alarms()
				and not bridge.open_exact_alarm_settings()
				and not bridge.is_nfc_supported() and not bridge.is_nfc_enabled()
				and not bridge.start_nfc_scan() and not bridge.stop_nfc_scan()
				and bridge.consume_pending_deep_link() == "")
		print("[plugin_dev] desktop fallback=", fallback_ok)
		get_tree().quit(0 if fallback_ok else 1)
		return
	_run_android()


func _run_android() -> void:
	var version := bridge.get_version()
	var stored := bridge.secure_put(PROBE_KEY, "probe") and bridge.secure_get(PROBE_KEY) == "probe"
	var erased := bridge.secure_erase(PROBE_KEY) and bridge.secure_get(PROBE_KEY) == ""
	print("[plugin_dev] version=", version, " secure round trip=", stored, " erased=", erased)

	var original := bridge.get_locale()
	if original == "ru":
		bridge.set_locale("en")
	var changed := bridge.set_locale("ru") and bridge.get_locale() == "ru"
	for frame in 120:
		if received_locale == "ru" and received_event == "ru":
			break
		await get_tree().process_frame
	var stage_a := (not version.is_empty() and stored and erased and changed
			and received_locale == "ru" and received_event == "ru")
	print("[plugin_dev] stage A locale_changed=", received_locale, " plugin_event=", received_event,
			" pass=", stage_a)

	var widgets := bridge.update_widgets(JSON.stringify(DEMO_SNAPSHOT))
	var notifications_permitted := bridge.are_notifications_permitted()
	var notifications_requested := bridge.request_notifications_permission()
	var reminders := bridge.sync_notifications(JSON.stringify({
		"bedMin": 690, "wakeMin": 1140, "lastWakeDateUtc": "",
	}))
	var reminders_cancelled := bridge.cancel_notifications()
	var alarm_synced := bridge.sync_alarm(JSON.stringify({"enabled": false, "wakeMin": 1140}))
	var next_alarm := bridge.get_next_alarm_at_ms()
	var alarm_cancelled := bridge.cancel_alarm()
	var exact := bridge.can_schedule_exact_alarms()
	var nfc_supported := bridge.is_nfc_supported()
	var nfc_enabled := bridge.is_nfc_enabled()
	var nfc_started := bridge.start_nfc_scan()
	var nfc_stopped := bridge.stop_nfc_scan() if nfc_started else true

	var deep_link := bridge.consume_pending_deep_link()
	var replay := Replay.drain(GameState, bridge)
	var remaining := bridge.peek_pending_widget_actions()
	var replay_ok: bool = (int(replay.get("save_failed", 0)) == 0
			and bool(replay.get("acked", false)) and remaining.is_empty())
	var deep_link_ok := deep_link.is_empty() or deep_link.begins_with("eightbitsleep://")
	var stage_b: bool = (widgets and reminders and reminders_cancelled and alarm_synced
			and next_alarm == 0 and alarm_cancelled and replay_ok and deep_link_ok)
	print("[plugin_dev] stage B widgets=", widgets, " notifications=", notifications_permitted,
			"/", notifications_requested, " reminders=", reminders, "/", reminders_cancelled,
			" alarm=", alarm_synced, "/", next_alarm, "/", alarm_cancelled, " exact=", exact,
			" nfc=", nfc_supported, "/", nfc_enabled, "/", nfc_started, "/", nfc_stopped,
			" replay=", replay)
	if stage_a and stage_b and not deep_link.is_empty():
		print("[plugin_dev] Android bridge Stage B PASS deep_link=", deep_link)
	elif stage_a and stage_b:
		print("[plugin_dev] Android bridge Stage B PASS (normal launch)")
	else:
		print("[plugin_dev] Android bridge Stage B FAIL stage_a=", stage_a, " stage_b=", stage_b,
				" deep_link=", deep_link, " replay=", replay, " remaining=", remaining.size())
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
	elif event_name == "nfc_scanned":
		received_nfc = payload.get("raw", "")
	print("[plugin_dev] plugin_event name=", event_name, " payload=", payload)


func _on_nfc_scanned(payload: Dictionary) -> void:
	received_nfc = payload.get("raw", "")
	print("[plugin_dev] nfc_scanned raw=", received_nfc)


func _on_deep_link_received(payload: Dictionary) -> void:
	received_deep_link = payload.get("uri", "")
	print("[plugin_dev] deep_link_received uri=", received_deep_link)
