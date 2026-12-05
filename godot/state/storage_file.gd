extends RefCounted

static func read_json(path: String, passphrase: String = "") -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var file := _open(path, FileAccess.READ, passphrase)
	if file == null:
		return null
	var parser := JSON.new()
	var error := parser.parse(file.get_as_text())
	file.close()
	return parser.data if error == OK else null

static func write_json(path: String, fields: Dictionary, passphrase: String = "") -> Error:
	var temp := path + ".tmp"
	var file := _open(temp, FileAccess.WRITE, passphrase)
	if file == null:
		return FileAccess.get_open_error()
	var written := file.store_string(JSON.stringify(fields, "", false, true))
	file.flush()
	var error := file.get_error()
	file.close()
	if written and error == OK:
		error = DirAccess.rename_absolute(temp, path)
	elif error == OK:
		error = ERR_FILE_CANT_WRITE
	if error != OK:
		DirAccess.remove_absolute(temp)
	return error

static func _open(path: String, mode: FileAccess.ModeFlags, passphrase: String) -> FileAccess:
	if passphrase.is_empty():
		return FileAccess.open(path, mode)
	return FileAccess.open_encrypted_with_pass(path, mode, passphrase)

static func freeze(value: Variant) -> void:
	if value is Dictionary and not value.is_read_only():
		for key: Variant in value:
			freeze(value[key])
		value.make_read_only()
	elif value is Array and not value.is_read_only():
		for item: Variant in value:
			freeze(item)
		value.make_read_only()
