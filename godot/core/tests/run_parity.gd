extends SceneTree

const FIXTURES := "res://core/tests/fixtures/"
const DISPATCH := "res://core/tests/dispatch.gd"
var passed := 0
var failed := 0
var summary: Dictionary = {}

func _init() -> void:
	var manifest: Variant = _json("manifest.json")
	if not manifest is Dictionary or manifest.get("differential.json", 0) < 300:
		push_error("Missing fixture manifest or fewer than 300 differential cases")
		quit(1)
		return
	var adapter: Script = load(DISPATCH) if ResourceLoader.exists(DISPATCH) else null
	print("RESULT  FIXTURE / CASE / OPERATION")
	for file: String in manifest:
		var before := Vector2i(passed, failed)
		var cases: Variant = _json(file)
		if not cases is Array or cases.is_empty() or cases.size() != int(manifest[file]):
			failed += 1
			printerr("FAIL    %s: missing, malformed or incomplete group" % file)
		else:
			for i in cases.size():
				var row: Variant = cases[i]
				if not row is Dictionary or not row.has_all(["op", "args", "want", "name"]) or not row.args is Array:
					failed += 1
					printerr("FAIL    %s:%d: malformed case" % [file, i + 1])
				else:
					_run_case(adapter, file, i, row)
		summary[file] = Vector2i(passed, failed) - before
	print("\nSUITE                 PASS  FAIL")
	for file: String in summary:
		var counts: Vector2i = summary[file]
		print("%-20s %5d %5d" % [file.get_basename(), counts.x, counts.y])
	print("%d cases passed, %d failed" % [passed, failed])
	quit(0 if failed == 0 else 1)

func _json(file: String) -> Variant:
	var stream := FileAccess.open(FIXTURES + file, FileAccess.READ)
	if stream == null:
		return null
	var parser := JSON.new()
	if parser.parse(stream.get_as_text()) != OK:
		printerr("%s:%s: %s" % [file, parser.get_error_line(), parser.get_error_message()])
		return null
	return parser.data

func _run_case(adapter: Script, file: String, index: int, row: Dictionary) -> void:
	var label := "%s:%d / %s / %s" % [file, index + 1, row.name, row.op]
	var error := ""
	if adapter == null or not adapter.has_method("execute"):
		error = "rules adapter is not implemented"
	else:
		var args: Array = row.args.duplicate(true)
		var rolls: Array = row.get("rolls", [])
		var calls := [0]
		var rng := func() -> float:
			var i: int = calls[0]
			calls[0] += 1
			return float(rolls[i]) if i < rolls.size() else 0.0
		var got: Variant = adapter.execute(row.op, args, rng)
		error = _difference(row.want, got, "result")
		if error.is_empty():
			error = _difference(row.args, args, "mutated input")
		if error.is_empty() and calls[0] != rolls.size():
			error = "RNG draws: expected %d, got %d" % [rolls.size(), calls[0]]
	if error.is_empty():
		passed += 1
		print("PASS    " + label)
	else:
		failed += 1
		printerr("FAIL    %s: %s" % [label, error])

func _difference(want: Variant, got: Variant, path: String) -> String:
	if want is Dictionary and got is Dictionary:
		for key: String in want:
			if not got.has(key):
				return path + "." + key + " is missing"
			var error := _difference(want[key], got[key], path + "." + key)
			if not error.is_empty():
				return error
		for key: String in got:
			if not want.has(key):
				return path + "." + key + " is unexpected"
		return ""
	if want is Array and got is Array:
		if want.size() != got.size():
			return "%s.length: expected %d, got %d" % [path, want.size(), got.size()]
		for i in want.size():
			var error := _difference(want[i], got[i], "%s[%d]" % [path, i])
			if not error.is_empty():
				return error
		return ""
	if typeof(want) == typeof(got) or ((want is float or want is int) and (got is float or got is int)):
		if want == got:
			return ""
	return "%s: expected %s, got %s" % [path, JSON.stringify(want), JSON.stringify(got)]
