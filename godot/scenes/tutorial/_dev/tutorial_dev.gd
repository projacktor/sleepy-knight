extends Node2D
## Dev harness for the Luma tutorial (NOT the project main scene — another
## agent owns scenes/main.tscn). Opens LumaTutorial fullscreen and prints its
## finished signal; the overlay labels the final state so screenshots can
## prove the completion path. See README.md next to this file.

@onready var _tutorial: LumaTutorial = $Tutorial
@onready var _overlay: Control = $DoneOverlay
@onready var _overlay_label: Label = $DoneOverlay/Label


func _ready() -> void:
	_tutorial.finished.connect(_on_tutorial_finished)
	get_viewport().size_changed.connect(_fit_overlay)
	_fit_overlay()
	print("TutorialDev: LumaTutorial opened at step ", _tutorial.current_step() + 1, "/3")


## The overlay's parent is a Node2D, so Control anchors and container sorting
## have nothing to resolve against (the banner collapsed to 1px wide and its
## label never got laid out) — size both explicitly.
func _fit_overlay() -> void:
	var width := get_viewport_rect().size.x
	_overlay.position = Vector2.ZERO
	_overlay.size = Vector2(width, 48.0)
	_overlay_label.position = Vector2.ZERO
	_overlay_label.size = Vector2(width, 48.0)


func _on_tutorial_finished(skipped: bool) -> void:
	print("LumaTutorial.finished(skipped=", skipped, ")")
	_overlay_label.text = "LumaTutorial.finished(skipped=%s)" % ("true" if skipped else "false")
	_overlay.visible = true
