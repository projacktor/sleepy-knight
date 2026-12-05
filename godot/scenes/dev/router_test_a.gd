extends Control
## Dev-only screen for the router smoke test and capture harness. It fills the
## viewport with one flat colour so an "empty" frame (no scene painted) would be
## visible as a colour change, and records whether setup() ran before the tree.

var received_params: Dictionary = {}
var setup_called: bool = false
var was_in_tree_at_setup: bool = true


func setup(params: Dictionary) -> void:
	setup_called = true
	was_in_tree_at_setup = is_inside_tree()
	received_params = params.duplicate(true)
