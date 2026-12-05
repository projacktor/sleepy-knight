class_name StepDots
extends Node2D
## The little "which step is this" dots of the old pre-rendered tutorial art
## (assets/design/tutorial/step1.png had three dots under the picture): one
## filled dot per step, drawn at runtime so no text is baked.

@export var total := 3
@export var radius := 9.0
@export var spacing := 46.0
@export var fill_color := Color8(234, 181, 77) # theme honey gold
@export var dim_color := Color8(122, 82, 34)

var current := 0:
	set(value):
		current = clampi(value, 0, total - 1)
		queue_redraw()


func _ready() -> void:
	queue_redraw()


func _draw() -> void:
	var x0 := -(total - 1) * spacing * 0.5
	for i in total:
		var at := Vector2(x0 + i * spacing, 0.0)
		if i == current:
			draw_circle(at, radius, fill_color)
		else:
			draw_arc(at, radius - 1.5, 0.0, TAU, 16, dim_color, 3.0)
