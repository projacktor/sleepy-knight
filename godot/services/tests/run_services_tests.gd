extends SceneTree

const Checks := preload("res://services/tests/checks.gd")
const EinkCases := preload("res://services/tests/eink_cases.gd")
const ApiCases := preload("res://services/tests/api_cases.gd")
const Loopback := preload("res://services/tests/loopback.gd")
const AudioCases := preload("res://services/tests/audio_cases.gd")

var directory: String

func _init() -> void:
	directory = OS.get_temp_dir().path_join("sleep-services-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		printerr("Cannot create isolated test storage")
		quit(1)
		return
	root.child_entered_tree.connect(_isolate)
	_run.call_deferred()

func _isolate(node: Node) -> void:
	if node.name in [&"SaveService", &"SecureStore"]:
		node.set("base_path", directory)

func _run() -> void:
	var suite := Checks.new(self, directory)
	suite.check(root.get_node_or_null("ApiClient") is ApiClient, "ApiClient mounted at its root path")
	suite.check(root.get_node_or_null("AudioService") is AudioService, "AudioService mounted at its root path")
	_baked_origin(suite)
	suite.stop_root_music()
	await AudioCases.new().run(suite)
	var mock := Loopback.new()
	root.add_child(mock)
	if suite.check(mock.start(), "bind TCP loopback"):
		await ApiCases.new().run(suite, mock)
		await EinkCases.new().run(suite, mock)
	mock.free()
	if "--services-only" not in OS.get_cmdline_user_args(): _run_capture_suite(suite)
	for file in DirAccess.get_files_at(directory):
		DirAccess.remove_absolute(directory.path_join(file))
	DirAccess.remove_absolute(directory)
	print("Services: %d checks, %d failed" % [suite.count, suite.failures])
	quit(int(suite.failures > 0))

func _baked_origin(suite: Checks) -> void:
	var keys := ["EIGHTBITSLEEP_API_ORIGIN", "EXPO_PUBLIC_API_ORIGIN", "EXPO_PUBLIC_API_URL"]
	var saved := {}
	for key: String in keys:
		if OS.has_environment(key): saved[key] = OS.get_environment(key)
		OS.unset_environment(key)
	var setting := "eightbitsleep/api_origin"
	var had := ProjectSettings.has_setting(setting)
	var previous: Variant = ProjectSettings.get_setting(setting, null)
	var api: Node = preload("res://services/api_client.gd").new(directory.path_join("baked-origin.cfg"))
	ProjectSettings.set_setting(setting, "https://example.sslip.io/")
	suite.check(api.get_origin() == "https://example.sslip.io", "baked project setting supplies API origin")
	ProjectSettings.set_setting(setting, "   ")
	suite.check(api.get_origin() == "http://85.159.228.60:8080", "blank baked setting falls back to default origin")
	if had: ProjectSettings.set_setting(setting, previous)
	else: ProjectSettings.set_setting(setting, null)
	suite.check(ProjectSettings.get_setting(setting, null) == (previous if had else null), "baked setting restored after test")
	api.free()
	for key: String in keys:
		if saved.has(key): OS.set_environment(key, saved[key])
		else: OS.unset_environment(key)

func _run_capture_suite(suite: Checks) -> void:
	var args := PackedStringArray(["--path", ProjectSettings.globalize_path("res://"), "--audio-driver", "Dummy"])
	if DisplayServer.get_name() == "headless": args.append("--headless")
	else: args.append_array(["--display-driver", DisplayServer.get_name().to_lower()])
	args.append_array(["--script", "res://ui/eink/tests/run_eink_preview.gd"])
	if "--render" in OS.get_cmdline_user_args(): args.append_array(["--", "--render"])
	var output: Array = []
	var code := OS.execute(OS.get_executable_path(), args, output, true)
	var transcript := "".join(output)
	print(transcript.strip_edges())
	suite.check(code == 0 and transcript.contains("E-ink capture:") and not transcript.contains("ERROR:"), "off-screen capture suite")
