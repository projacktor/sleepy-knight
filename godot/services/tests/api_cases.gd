extends RefCounted

const Checks := preload("res://services/tests/checks.gd")
const Loopback := preload("res://services/tests/loopback.gd")
const Secret := preload("res://state/secure_store.gd")
const Clock := preload("res://core/time.gd")
const ORACLE := "/api/oracle"
const MORNING := "/api/morning-oracle"
const LOGIN := "/api/mifit/login"
const VERIFY := "/api/mifit/verify-email"
const PLAN := "/api/sleep-plan"
const REPLY := {"message": "月亮", "suggestions": ["Понятно"], "recommendation": null}
const CONTEXT := {"outcome": "BAD", "hpDelta": -1, "xp": 25}

func run(t: Checks, mock: Loopback) -> void:
	var script := t.script_at("res://services/api_client.gd")
	if not script: return
	var file := t.directory.path_join("api.cfg")
	var api: Node = script.new(file)
	t.tree.root.add_child(api)
	_origins(t, api, script, mock.origin, file)
	await _oracles(t, api, mock)
	await _mifit(t, api, mock)
	var refused := TCPServer.new()
	if t.check(refused.listen(0, "127.0.0.1") == OK, "reserve ephemeral refused port"):
		api.set_origin("http://127.0.0.1:%d" % refused.get_local_port())
		refused.stop()
		var error: Dictionary = await api.request_oracle_reply([])
		t.check(not error.ok and error.status == 0 and error.error is String, "transport refusal is a structured error")
	await t.tree.process_frame
	t.check(api.get_child_count() == 0, "completed HTTP requests release their nodes")
	api.free()

func _origins(t: Checks, api: Node, script: Script, origin: String, file: String) -> void:
	var keys := ["EXPO_PUBLIC_API_URL", "EXPO_PUBLIC_API_ORIGIN", "EIGHTBITSLEEP_API_ORIGIN"]
	var saved := {}
	for key: String in keys:
		if OS.has_environment(key): saved[key] = OS.get_environment(key)
		OS.unset_environment(key)
	t.check(api.get_origin() == "http://85.159.228.60:8080", "default API origin")
	for key: String in keys:
		var value := "http://127.0.0.1/" + key
		OS.set_environment(key, value + "///")
		t.check(api.get_origin() == value, "origin priority: " + key)
	api.set_origin(origin + "///")
	var other: Node = script.new(file)
	t.check(api.get_origin() == origin and other.get_origin() == origin, "persisted override takes priority after restart")
	other.free()
	for key: String in keys:
		if saved.has(key): OS.set_environment(key, saved[key])
		else: OS.unset_environment(key)

func _oracles(t: Checks, api: Node, mock: Loopback) -> void:
	var locale := t.tree.root.get_node("Locale")
	var turns := [{"role": "user", "content": "你好"}]
	for path: String in [ORACLE, MORNING]:
		for tag: String in ["en", "ru", "zh-Hans", ""]:
			var reply := REPLY.duplicate()
			if path == MORNING: reply.erase("recommendation")
			var payload := {"reply": reply}
			var want := {"turns": turns}
			if path == MORNING: want.context = CONTEXT
			if tag.is_empty(): locale.name = &"DetachedLocale"
			else:
				payload.locale = tag
				want.locale = tag
			mock.answer(path, payload)
			var input := "zh_CN" if tag == "zh-Hans" else tag
			var result: Dictionary = await api.request_oracle_reply(turns, input) if path == ORACLE else await api.request_morning_reply(turns, CONTEXT, input)
			locale.name = &"Locale"
			t.check(result == {"ok": true, "status": 200, "reply": reply, "locale": tag}, "oracle reply/echo: %s %s" % [path, tag])
			if t.check(not mock.calls.is_empty(), "oracle reached loopback"):
				var call: Dictionary = mock.calls.back()
				t.check(call.path == path and call.body == JSON.parse_string(JSON.stringify(want)) and call.method == "POST" and call.headers.get("content-type") == "application/json", "oracle POST body including optional locale")
		for bad: Array in [[500, {"error": "Unavailable"}], [200, "not json"], [200, {"reply": {"message": 7, "suggestions": []}}]]:
			mock.answer(path, bad[1], bad[0])
			var err: Dictionary = await api.request_oracle_reply([]) if path == ORACLE else await api.request_morning_reply([], CONTEXT)
			t.check(not err.ok and err.status == bad[0] and err.error is String, "structured HTTP or invalid reply error")
	mock.answer(ORACLE, {"reply": REPLY.merged({"recommendation": []}, true)})
	t.check(not (await api.request_oracle_reply([])).ok, "onboarding rejects malformed recommendation")
	locale._apply("ru", true)
	mock.answer(ORACLE, {"reply": REPLY})
	mock.answer(MORNING, {"reply": {"message": "Morning", "suggestions": []}})
	var results := {}
	_collect(api.request_oracle_reply.bind([]), "first", results)
	_collect(api.request_morning_reply.bind([], CONTEXT), "second", results)
	t.check(api.find_children("*", "HTTPRequest", false, false).size() >= 2, "distinct in-flight HTTP nodes")
	var until := Time.get_ticks_msec() + 3000
	while results.size() < 2 and Time.get_ticks_msec() < until: await t.tree.process_frame
	t.check(results.get("first", {}).get("reply") == REPLY and results.get("second", {}).get("reply", {}).get("message") == "Morning", "concurrent replies reach their own caller")
	t.check(mock.calls.back().body.get("locale") == "ru" and results.get("first", {}).get("locale") == "ru", "default locale comes from active setting")

func _collect(request: Callable, key: String, results: Dictionary) -> void:
	results[key] = await request.call()

func _mifit(t: Checks, api: Node, mock: Loopback) -> void:
	var store := t.tree.root.get_node("MifitState")
	var secure := t.tree.root.get_node("SecureStore")
	var password := Crypto.new().generate_random_bytes(16).hex_encode()
	var code := Crypto.new().generate_random_bytes(6).hex_encode()
	var session := {"security": Crypto.new().generate_random_bytes(32).hex_encode(), "cookies": Crypto.new().generate_random_bytes(24).hex_encode()}
	var login := {"username": "local-fixture", "password": password, "region": "de"}
	var connected := {"status": "connected", "region": "de", "session": session}
	mock.answer(LOGIN, {"status": "email_verification_required", "region": "de", "challengeId": "fixture"})
	var auth: Dictionary = await api.mifit_login(login.username, password, "de")
	t.check(auth.ok and auth.status == "email_verification_required" and auth.challengeId == "fixture", "returns email challenge")
	t.check(mock.calls.back().body == login and not store.connected and api.load_mifit_session() == null, "challenge has no persisted credentials")
	mock.answer(VERIFY, connected)
	auth = await api.mifit_verify_email("fixture", code)
	t.check(auth.ok and auth.status == "connected" and mock.calls.back().body == {"challengeId": "fixture", "code": code}, "email verification sends only challenge and code")
	var record: Variant = api.load_mifit_session()
	t.check(record is Dictionary and record.get("session") == session and secure.get(Secret.MIFIT_SESSION_KEY) is String and store.connected and store.region == "de", "verified session/mifit metadata committed")
	t.check(api.disconnect_mifit() and not store.connected and secure.get(Secret.MIFIT_SESSION_KEY) == null, "disconnect clears both stores")
	var missing: Dictionary = await api.fetch_sleep_plan("en")
	t.check(not missing.ok and missing.session_expired and missing.error == "No Mi Fitness session", "absent session never posts a plan request")
	mock.answer(LOGIN, connected)
	api.auto_persist = false
	auth = await api.mifit_login(login.username, password, "de")
	t.check(auth.ok and auth.session == session and api.load_mifit_session() == null and not store.connected, "explicit no-persist login")
	api.auto_persist = true
	auth = await api.mifit_login(login.username, password, "de")
	record = api.load_mifit_session()
	t.check(auth.ok and record is Dictionary and record.size() == 5 and record.version == 1 and record.provider == "mifitness" and record.region == "de" and Clock.parse_iso_ms(record.savedAt) != null and record.session == session, "login saves v1 record")
	await _plans(t, api, mock, session)
	var meta := FileAccess.get_file_as_string(t.directory.path_join("mifit.json"))
	for value: String in [password, code, session.security, session.cookies]:
		t.check(not meta.contains(value), "no credentials in public Mi Fitness metadata")
	t.check(api.disconnect_mifit() and api.load_mifit_session() == null and store.get_sleep_plan("ru") == null, "disconnect invalidates plan and session")
	mock.answer(LOGIN, connected.merged({"region": "invalid"}, true))
	t.check(not (await api.mifit_login(login.username, password, "de")).ok and not store.connected, "malformed auth never persists")

func _plans(t: Checks, api: Node, mock: Loopback, session: Dictionary) -> void:
	var store := t.tree.root.get_node("MifitState")
	var plan := {"bedTime": "23:00", "wakeTime": "07:00", "reason": "Rest", "ritualSteps": ["Read"]}
	var stats := {"totalNights": 7, "avgDurationMin": 480, "avgBedTime": "23:00", "avgWakeTime": "07:00", "avgDeepPct": 20, "consistencyScore": 90}
	mock.answer(PLAN, {"status": "ok", "lumaMessage": "Hello", "locale": "en", "plan": plan, "stats": stats})
	var result: Dictionary = await api.fetch_sleep_plan("en")
	t.check(result.ok and not result.cached and result.locale == "en" and result.plan_data.plan == plan and result.plan_data.stats == JSON.parse_string(JSON.stringify(stats)) and Clock.parse_iso_ms(result.plan_data.fetchedAt) != null, "fresh plan shape")
	t.check(mock.calls.back().body == {"locale": "en", "mifitSession": session, "region": "de"}, "only session, region, locale posted for plan")
	var count := mock.calls.size()
	var again: Dictionary = await api.fetch_sleep_plan("en")
	t.check(again.ok and again.cached and again.plan_data == result.plan_data and mock.calls.size() == count, "locale-keyed cache skips HTTP")
	mock.answer(PLAN, {"status": "no_data", "lumaMessage": "Нет данных", "locale": "ru"})
	result = await api.fetch_sleep_plan("ru")
	t.check(result.ok and not result.cached and result.locale == "ru" and result.plan_data.status == "no_data" and not result.plan_data.has("plan") and mock.calls.size() == count + 1 and store.get_sleep_plan("en") == null, "language change fetches fresh no-data plan")
	result = await api.fetch_sleep_plan("en", true)
	t.check(result.ok and result.locale == "ru" and store.get_sleep_plan("ru") == result.plan_data, "server echo determines plan cache key")
	mock.answer(PLAN, {"error": "Session expired"}, 401)
	result = await api.fetch_sleep_plan("ru", true)
	t.check(not result.ok and result.status == 401 and result.session_expired and result.error == "Session expired", "401 from forced refresh")
	mock.answer(PLAN, {"status": "unknown", "lumaMessage": null})
	t.check(not (await api.fetch_sleep_plan("en")).ok and store.get_sleep_plan("en") == null, "malformed plan never cached")
