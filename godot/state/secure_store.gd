extends Node

const Files := preload("res://state/storage_file.gd")
const MIFIT_SESSION_KEY := "8bit-sleep.mifit-session.v1"
const DOT_API_KEY := "8bit-sleep.dot-api-key.v1"
const PLUGIN := "SleepKeystore"
const FILE := "session.bin"

var base_path: String

func _init(directory: String = "user://") -> void:
	base_path = directory

func put(key: String, value: String) -> bool:
	if key not in [MIFIT_SESSION_KEY, DOT_API_KEY] or value.is_empty():
		return false
	if key == MIFIT_SESSION_KEY and not _is_session_record(value):
		return false
	if OS.get_name() == "Android":
		var native := _keystore()
		return native != null and native.call("put", key, value) == true
	var fields: Variant = _desktop_values()
	if not fields is Dictionary: return false
	fields[key] = value
	return _write(fields)

# Object.get is non-virtual. Resolve the two secret keys through its property hook.
func _get(property: StringName) -> Variant:
	var key := String(property)
	if key not in [MIFIT_SESSION_KEY, DOT_API_KEY]:
		return null
	if OS.get_name() == "Android":
		var native := _keystore()
		return native.call("get", key) if native != null else null
	var fields: Variant = _desktop_values()
	return fields.get(key) if fields is Dictionary else null

func erase(key: String) -> bool:
	if key not in [MIFIT_SESSION_KEY, DOT_API_KEY]: return false
	if OS.get_name() == "Android":
		var native := _keystore()
		return native != null and native.call("erase", key) == true
	var fields: Variant = _desktop_values()
	if not fields is Dictionary: return false
	if not fields.erase(key): return true
	return _write(fields)

func _keystore() -> Object:
	return Engine.get_singleton(PLUGIN) if Engine.has_singleton(PLUGIN) else null

# WARNING: desktop obfuscation only. This application-known key cannot protect
# against a local reader. src/systems/mifit.ts requires secure storage on mobile;
# Android must fail closed until the Keystore plugin is installed.
func _passphrase() -> String:
	return "The Sleepy Knight desktop/" + OS.get_unique_id()

func _desktop_values() -> Variant:
	var path := base_path.path_join(FILE)
	return Files.read_json(path, _passphrase()) if FileAccess.file_exists(path) else {}

func _write(fields: Dictionary) -> bool:
	return Files.write_json(base_path.path_join(FILE), fields, _passphrase()) == OK

static func _is_session_record(text: String) -> bool:
	var parser := JSON.new()
	if parser.parse(text) != OK: return false
	var record: Variant = parser.data
	if not record is Dictionary or record.size() != 5 or not record.has_all(["version", "provider", "region", "savedAt", "session"]):
		return false
	var session: Variant = record.session
	return (record.version == 1 and record.provider == "mifitness" and record.region in ["de", "cn", "ru", "i2", "sg", "us"]
		and record.savedAt is String and session is Dictionary and session.size() == 2
		and session.get("security") is String and session.get("cookies") is String)
