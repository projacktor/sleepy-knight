extends "res://scenes/tavern/TavernChat.gd"

const Schema := preload("res://state/save_schema.gd")
var recommendation: Dictionary

func _ready() -> void:
	super()
	_refresh()

func _request(history: Array, tag: String) -> Dictionary:
	if transport.is_valid(): return await transport.call(history, tag)
	var api := get_node_or_null("/root/ApiClient") as ApiClient
	return await api.request_oracle_reply(history, tag) if api != null else {}

func _accept_reply(reply: Dictionary) -> bool:
	if reply.get("recommendation") == null: return true
	var rec: Variant = reply.recommendation
	if not Schema.window_valid(rec): return false
	var bed := int(rec.bedMin)
	var wake := int(rec.wakeMin)
	if bed < 480 or bed > 720 or wake < 960 or wake > 1320 or bed % 15 or wake % 15: return false
	if wake - bed < 420 or wake - bed > 720: return false
	recommendation = rec.duplicate()
	phase = "result"
	return true

func _refresh(_tag: String = "") -> void:
	show_variant("tavern_result" if phase == "result" else ("tavern_welcome" if phase == "welcome" else "tavern_question"))
	refresh_chrome()
	for slot: Slot in slots: slot.hide()
	show_input(phase == "chat" and not loading)
	match phase:
		"welcome":
			say(tr("Sit a moment, traveler. Tell me of your days, and I will read the window of night that fits your life."), false)
			show_slot(0, tr("Sit with Luma"))
			show_slot(1, tr("Set it myself"))
		"error":
			say(tr("The stars went quiet") + "\n" + tr("No connection right now. You can retry or set the times yourself."), false)
			show_slot(0, tr("Try again"))
			show_slot(1, tr("Set it myself"))
		"chat":
			say(tr("Luma reads the embers...") if loading else message, not loading)
			for i in mini(2, suggestions.size()): show_slot(i, suggestions[i])
		"result":
			var reason := String(recommendation.get("reason", ""))
			say(message + ("\n\n" + reason if not reason.is_empty() else ""), true)
			fit_caption(strip, tr("Your window {bed} - {wake}").format({
				"bed": WheelPicker.format_minutes(int(recommendation.bedMin)),
				"wake": WheelPicker.format_minutes(int(recommendation.wakeMin)),
			}), 18)
			show_slot(0, tr("Keep this window"), "accept")
			show_slot(1, tr("Adjust times"), "adjust")

func _slot_pressed(index: int) -> void:
	if loading or SceneRouter.is_transitioning(): return
	match phase:
		"welcome", "error":
			if index == 0: _fetch()
			else: _skip_pressed()
		"chat":
			if index < suggestions.size(): _submit(suggestions[index])
		"result":
			var target := {"bedMin": int(recommendation.bedMin), "wakeMin": int(recommendation.wakeMin)}
			if index == 1:
				SceneRouter.go_to(Routes.scene_path(Routes.ONBOARDING), target.merged({"source": "oracle"}))
			elif GameState.complete_onboarding(target):
				SceneRouter.go_to(Routes.scene_path(Routes.LUMA_TUTORIAL), {}, true)

func _skip_pressed() -> void:
	SceneRouter.go_to(Routes.scene_path(Routes.ONBOARDING), {}, true)
