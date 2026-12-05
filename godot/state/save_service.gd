extends Node

const Files := preload("res://state/storage_file.gd")
const Schema := preload("res://state/save_schema.gd")
const Actions := preload("res://core/actions.gd")
const Types := preload("res://core/types.gd")

var base_path: String

func _init(directory: String = "user://") -> void:
	base_path = directory

func load_game() -> Dictionary:
	var path := base_path.path_join("game.json")
	var fields := Schema.migrate(Files.read_json(path))
	if not fields.is_empty():
		return fields
	var reason := "invalid or unsupported" if FileAccess.file_exists(path) else "missing"
	print("SaveService: %s game.json; starting clean." % reason)
	return Actions.save_fields(Types.initial_store())

func save_game(state: Dictionary) -> Error:
	if not Schema.valid_fields(state):
		return ERR_INVALID_DATA
	var fields := Actions.save_fields(state)
	fields.schema_version = Schema.VERSION
	return Files.write_json(base_path.path_join("game.json"), fields)
