extends "res://scenes/tavern/TavernChat.gd"

var context: Dictionary

func _ready() -> void:
	super()
	var evaluation: Dictionary = GameState.last_evaluation if GameState.last_evaluation != null else {}
	context = {"outcome": evaluation.get("outcome", "GOOD"), "hpDelta": evaluation.get("hpDelta", 0), "xp": evaluation.get("xp", 0)}
	_fetch()

func _request(history: Array, tag: String) -> Dictionary:
	if transport.is_valid(): return await transport.call(history, context, tag)
	var api := get_node_or_null("/root/ApiClient") as ApiClient
	return await api.request_morning_reply(history, context, tag) if api != null else {}

func _refresh(_tag: String = "") -> void:
	show_variant("morning")
	refresh_chrome()
	for slot: Slot in slots: slot.hide()
	show_input(phase == "chat" and not loading)
	if phase == "error":
		say(tr("The morning mist is thick") + "\n" + tr("Could not reach Luma. Skip or retry."), false)
		show_slot(0, tr("Try again"))
		show_slot(1, tr("Continue your quest"))
	elif loading:
		say(tr("Luma stirs her morning tea...") if turns.is_empty() else tr("Luma reads the embers..."), false)
	else:
		say(message, true)
		if suggestions.is_empty():
			show_slot(0, tr("Continue your quest"))
		else:
			show_slot(0, suggestions[0])
			show_slot(1, tr("Continue your quest"))

func _slot_pressed(index: int) -> void:
	if SceneRouter.is_transitioning() or loading: return
	if phase == "error" and index == 0: _fetch()
	elif phase == "chat" and index == 0 and not suggestions.is_empty(): _submit(suggestions[0])
	else: _skip_pressed()

func _skip_pressed() -> void:
	SceneRouter.dismiss_to(Routes.scene_path(Routes.START_HOME))
