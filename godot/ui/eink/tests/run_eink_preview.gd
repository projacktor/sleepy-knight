extends SceneTree

const Checks := preload("res://services/tests/checks.gd")
const Preview := preload("res://ui/eink/tests/render_cases.gd")
const Loopback := preload("res://services/tests/loopback.gd")

func _init() -> void:
	_run.call_deferred()

func _run() -> void:
	var suite := Checks.new(self, "")
	suite.stop_root_music()
	var mock := Loopback.new()
	root.add_child(mock)
	if suite.check(mock.start(), "bind preview loopback"):
		await Preview.new().run(suite, mock)
	mock.free()
	print("E-ink capture: %d checks, %d failed" % [suite.count, suite.failures])
	quit(int(suite.failures > 0))
