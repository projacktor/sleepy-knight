extends Control
## Dev-only screen for the router smoke test and capture harness. Same contract
## as router_test_a.gd, different flat colour.

var received_params: Dictionary = {}
var setup_called: bool = false
var was_in_tree_at_setup: bool = true


func setup(params: Dictionary) -> void:
	setup_called = true
	was_in_tree_at_setup = is_inside_tree()
	received_params = params.duplicate(true)
