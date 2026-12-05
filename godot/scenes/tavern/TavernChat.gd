extends "res://scenes/tavern/TavernView.gd"

var phase := "welcome"
var turns: Array[Dictionary] = []
var suggestions: Array[String] = []
var message := ""
var loading := false
var transport: Callable
var _revision := 0

func set_transport(callback: Callable) -> void:
	transport = callback

func _ready() -> void:
	super()
	Locale.locale_changed.connect(_refresh)
	for i in slots.size(): slots[i].pressed.connect(_slot_pressed.bind(i))
	answer.text_submitted.connect(_submit)
	send.pressed.connect(func() -> void: _submit(answer.text))

func _exit_tree() -> void:
	_revision += 1

func _submit(raw: String) -> void:
	if loading or phase != "chat" or SceneRouter.is_transitioning(): return
	var cleaned := raw.strip_edges().left(400)
	if cleaned.is_empty(): return
	answer.clear()
	answer.release_focus()
	turns.append({"role": "user", "text": cleaned})
	_fetch()

func _fetch() -> void:
	if loading or not is_inside_tree(): return
	_revision += 1
	var token := _revision
	phase = "chat"
	loading = true
	suggestions.clear()
	_refresh()
	var response: Dictionary = await _request(turns.duplicate(true), Locale.get_locale())
	if token != _revision or not is_inside_tree(): return
	loading = false
	var reply: Dictionary = response.get("reply", {})
	if response.get("ok", false) and reply.get("message") is String and _accept_reply(reply):
		message = reply.message
		turns.append({"role": "oracle", "text": message})
		for item: Variant in reply.get("suggestions", []):
			if item is String and not item.strip_edges().is_empty(): suggestions.append(item)
	else:
		phase = "error"
	_refresh()

func _request(_history: Array, _tag: String) -> Dictionary:
	return {}

func _accept_reply(_reply: Dictionary) -> bool:
	return true

func _refresh(_tag: String = "") -> void:
	pass

func _slot_pressed(_index: int) -> void:
	pass
