class_name ApiClient
extends Node

const Locales := preload("res://state/locale.gd")
const Meta := preload("res://state/mifit_state.gd")
const Secrets := preload("res://state/secure_store.gd")
const Clock := preload("res://core/time.gd")
const DEFAULT_ORIGIN := "http://85.159.228.60:8080"
const ORIGIN_ENV := ["EIGHTBITSLEEP_API_ORIGIN", "EXPO_PUBLIC_API_ORIGIN", "EXPO_PUBLIC_API_URL"]
const ORACLE_TIMEOUT_SEC := 75.0
const AUTH_TIMEOUT_SEC := 60.0
const PLAN_TIMEOUT_SEC := 90.0

var auto_persist := true
var _config_path: String
var _origin := ""

func _init(config_path: String = "user://api.cfg") -> void:
	_config_path = config_path
	var file := ConfigFile.new()
	if file.load(config_path) == OK:
		var stored: Variant = file.get_value("api", "origin", "")
		if stored is String: _origin = stored.strip_edges().rstrip("/")

func set_origin(origin: String) -> void:
	_origin = origin.strip_edges().rstrip("/")
	var file := ConfigFile.new()
	file.set_value("api", "origin", _origin)
	file.save(_config_path)

func get_origin() -> String:
	if not _origin.is_empty(): return _origin
	for key: String in ORIGIN_ENV:
		var value := OS.get_environment(key).strip_edges().rstrip("/")
		if not value.is_empty(): return value
	var baked: Variant = ProjectSettings.get_setting("eightbitsleep/api_origin", "")
	if baked is String and not baked.strip_edges().is_empty():
		return baked.strip_edges().rstrip("/")
	return DEFAULT_ORIGIN

func _root_node(path: NodePath) -> Node:
	return get_node_or_null(path) if is_inside_tree() else null

func _locale(tag: String) -> String:
	if tag.strip_edges().is_empty():
		var active := _root_node(^"/root/Locale")
		tag = active.get_locale() if active != null else ""
	return Locales.resolve_locale(tag) if not tag.strip_edges().is_empty() else ""

static func _echo(body: Dictionary, fallback: String) -> String:
	var tag: Variant = body.get("locale")
	return Locales.resolve_locale(tag) if tag is String and not tag.is_empty() else fallback

static func _error(code: int, message: String) -> Dictionary:
	return {"ok": false, "status": code, "error": message}

func _post(path: String, data: Dictionary, timeout_sec: float) -> Dictionary:
	if not is_inside_tree(): return _error(0, "API client is not mounted")
	var req := HTTPRequest.new()
	req.timeout = timeout_sec
	req.max_redirects = 0
	req.body_size_limit = 1024 * 1024
	add_child(req)
	var err := req.request(get_origin() + path, ["Content-Type: application/json"], HTTPClient.METHOD_POST, JSON.stringify(data))
	if err != OK:
		req.queue_free()
		return _error(0, "Could not start request")
	var response: Array = await req.request_completed
	req.queue_free()
	var code := int(response[1])
	if response[0] != HTTPRequest.RESULT_SUCCESS:
		return _error(code, "Request timed out" if response[0] == HTTPRequest.RESULT_TIMEOUT else "Network request failed")
	var json := JSON.new()
	var valid := json.parse(response[3].get_string_from_utf8()) == OK and json.data is Dictionary
	if code < 200 or code >= 300:
		var msg: Variant = json.data.get("error") if valid else null
		return _error(code, msg if msg is String else "Request failed (HTTP %d)" % code)
	if not valid: return _error(code, "Invalid JSON response")
	return {"ok": true, "status": code, "data": json.data}

func request_oracle_reply(turns: Array, locale: String = "") -> Dictionary:
	return await _oracle("/api/oracle", {"turns": turns}, _locale(locale), true)

func request_morning_reply(turns: Array, context: Dictionary, locale: String = "") -> Dictionary:
	return await _oracle("/api/morning-oracle", {"turns": turns, "context": context}, _locale(locale), false)

func _oracle(path: String, payload: Dictionary, tag: String, onboarding: bool) -> Dictionary:
	if not tag.is_empty(): payload.locale = tag
	var res := await _post(path, payload, ORACLE_TIMEOUT_SEC)
	if not res.ok: return res
	var reply: Variant = res.data.get("reply")
	if not reply is Dictionary or not reply.get("message") is String or not reply.get("suggestions") is Array:
		return _error(res.status, "Invalid oracle response")
	if onboarding and (not reply.has("recommendation") or (reply.recommendation != null and not reply.recommendation is Dictionary)):
		return _error(res.status, "Invalid oracle recommendation")
	return {"ok": true, "reply": reply, "locale": _echo(res.data, tag), "status": res.status}

func mifit_login(username: String, password: String, region: String) -> Dictionary:
	return await _auth("/api/mifit/login", {"username": username, "password": password, "region": region})

func mifit_verify_email(challenge_id: String, code: String) -> Dictionary:
	return await _auth("/api/mifit/verify-email", {"challengeId": challenge_id, "code": code})

static func _session(value: Variant) -> Variant:
	if value is Dictionary and value.get("security") is String and value.get("cookies") is String:
		return {"security": value.security, "cookies": value.cookies}
	return null

func _auth(path: String, payload: Dictionary) -> Dictionary:
	var res := await _post(path, payload, AUTH_TIMEOUT_SEC)
	if not res.ok: return res
	var body: Dictionary = res.data
	if body.get("region") in Meta.REGIONS:
		match body.get("status"):
			"email_verification_required":
				if body.get("challengeId") is String:
					return {"ok": true, "status": body.status, "region": body.region, "challengeId": body.challengeId}
			"connected":
				var session: Variant = _session(body.get("session"))
				if session != null:
					if auto_persist and not _save_session(body.region, session):
						return _error(res.status, "Could not store Mi Fitness session")
					return {"ok": true, "status": body.status, "region": body.region, "session": session}
	return _error(res.status, "Invalid Mi Fitness response")

func _save_session(region: String, session: Dictionary) -> bool:
	var secure := _root_node(^"/root/SecureStore")
	var meta := _root_node(^"/root/MifitState")
	if secure == null or meta == null: return false
	var now := floori(Time.get_unix_time_from_system() * 1000.0)
	var record := {"version": 1, "provider": "mifitness", "region": region, "savedAt": Clock.iso_stamp(now), "session": session}
	var previous: Variant = secure.get(Secrets.MIFIT_SESSION_KEY)
	if not secure.put(Secrets.MIFIT_SESSION_KEY, JSON.stringify(record)): return false
	if meta.set_connected(region, now): return true
	if previous is String: secure.put(Secrets.MIFIT_SESSION_KEY, previous)
	else: secure.erase(Secrets.MIFIT_SESSION_KEY)
	return false

func load_mifit_session() -> Variant:
	var secure := _root_node(^"/root/SecureStore")
	var raw: Variant = secure.get(Secrets.MIFIT_SESSION_KEY) if secure else null
	var json := JSON.new()
	if not raw is String or json.parse(raw) != OK or not json.data is Dictionary: return null
	var doc: Dictionary = json.data
	if doc.get("version") != 1 or doc.get("provider") != "mifitness" or doc.get("region") not in Meta.REGIONS or not doc.get("savedAt") is String: return null
	var session: Variant = _session(doc.get("session"))
	if session == null: return null
	return {"version": 1, "provider": "mifitness", "region": doc.region, "savedAt": doc.savedAt, "session": session}

func disconnect_mifit() -> bool:
	var secure := _root_node(^"/root/SecureStore")
	var meta := _root_node(^"/root/MifitState")
	return secure != null and meta != null and secure.erase(Secrets.MIFIT_SESSION_KEY) and meta.disconnect_meta()

func fetch_sleep_plan(locale: String = "", force_refresh: bool = false) -> Dictionary:
	var tag := _locale(locale)
	if tag.is_empty(): tag = Locales.DEFAULT_LOCALE
	var meta := _root_node(^"/root/MifitState")
	if not force_refresh and meta != null:
		var cached: Variant = meta.get_sleep_plan(tag)
		if cached != null: return {"ok": true, "cached": true, "plan_data": cached, "locale": tag}
	var record: Variant = load_mifit_session()
	if record == null: return {"ok": false, "session_expired": true, "error": "No Mi Fitness session"}
	var res := await _post("/api/sleep-plan", {"mifitSession": record.session, "region": record.region, "locale": tag}, PLAN_TIMEOUT_SEC)
	if not res.ok:
		if res.status == 401: res.session_expired = true
		return res
	var body: Dictionary = res.data
	if res.status != 200 or body.get("status") not in ["ok", "no_data"] or not body.get("lumaMessage") is String:
		return _error(res.status, "Invalid sleep plan response")
	var now := floori(Time.get_unix_time_from_system() * 1000.0)
	var plan := {"fetchedAt": Clock.iso_stamp(now), "status": body.status, "lumaMessage": body.lumaMessage}
	for key: String in ["plan", "stats"]:
		if body.get(key) != null: plan[key] = body[key]
	tag = _echo(body, tag)
	if load_mifit_session() != record: return _error(res.status, "Mi Fitness session changed")
	if meta == null or not meta.set_sleep_plan(plan, tag, now): return _error(res.status, "Could not cache sleep plan")
	return {"ok": true, "cached": false, "plan_data": plan, "locale": tag}
