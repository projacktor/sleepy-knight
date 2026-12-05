class_name EinkService
extends Node

const Files := preload("res://state/storage_file.gd")
const Secrets := preload("res://state/secure_store.gd")
const DemoNights := preload("res://state/demo_nights.gd")
const API_BASE := "https://dot.mindreset.tech/api/authV2/open/device"
const APP_LINK := "eightbitsleep://"
const DEBOUNCE_SEC := 5.0
const REQUEST_TIMEOUT_SEC := 8.0
const LABELS := {
	"en": ["LAST NIGHT", "PERFECT WEEK", "PERFECT RATE"],
	"ru": ["ПРОШЛАЯ НОЧЬ", "ИДЕАЛЬНАЯ НЕДЕЛЯ", "ДОЛЯ ИДЕАЛЬНЫХ"],
	"zh-Hans": ["昨晚", "完美周", "完美率"]}

var _api_base := API_BASE
var _card_provider: Callable
var _icon_provider: Callable
var _debounce := Timer.new()
var _pending: Dictionary = {}

func _init() -> void:
	_debounce.one_shot = true
	_debounce.ignore_time_scale = true
	_debounce.timeout.connect(_flush)
	add_child(_debounce)

func set_api_base(url: String) -> void:
	_api_base = url.strip_edges().rstrip("/")

static func parse_device_id(input: String) -> String:
	var text := input.strip_edges()
	if not text.contains("/"): return text
	var path := text.get_slice("?", 0).get_slice("#", 0).rstrip("/")
	return path.substr(path.rfind("/") + 1)

func _secure() -> Node:
	return get_node_or_null(^"/root/SecureStore") if is_inside_tree() else null

func _path() -> String:
	var saves := get_node_or_null(^"/root/SaveService") if is_inside_tree() else null
	return str(saves.base_path).path_join("eink.json") if saves else ""

static func _valid_token(token: String) -> bool:
	return not token.is_empty() and not token.contains("\r") and not token.contains("\n")

static func _valid_config(cfg: Dictionary) -> bool:
	return (cfg.get("deviceId") is String and not cfg.deviceId.is_empty()
		and cfg.get("apiKey") is String and _valid_token(cfg.apiKey))

func get_config() -> Dictionary:
	var path := _path()
	if path.is_empty(): return {}
	var doc: Variant = Files.read_json(path)
	var secure := _secure()
	if not doc is Dictionary or secure == null: return {}
	var cfg := {"deviceId": doc.get("deviceId"), "apiKey": secure.get(Secrets.DOT_API_KEY)}
	return cfg if _valid_config(cfg) else {}

func has_config() -> bool:
	return not get_config().is_empty()

func set_config(device_id: String, api_key: String) -> bool:
	var id := parse_device_id(device_id)
	var token := api_key.strip_edges()
	var secure := _secure()
	var path := _path()
	if id.is_empty() or not _valid_token(token) or secure == null or path.is_empty(): return false
	var previous: Variant = secure.get(Secrets.DOT_API_KEY)
	if not secure.put(Secrets.DOT_API_KEY, token): return false
	if Files.write_json(path, {"deviceId": id}) == OK: return true
	if previous is String: secure.put(Secrets.DOT_API_KEY, previous)
	else: secure.erase(Secrets.DOT_API_KEY)
	return false

func clear_config() -> bool:
	_debounce.stop()
	_pending = {}
	var secure := _secure()
	var path := _path()
	if secure == null or path.is_empty(): return false
	var erased: bool = secure.erase(Secrets.DOT_API_KEY)
	var removed := not FileAccess.file_exists(path) or DirAccess.remove_absolute(path) == OK
	return erased and removed

func set_capture_providers(card_provider: Callable, icon_provider: Callable) -> void:
	_card_provider = card_provider
	_icon_provider = icon_provider

class Capture extends RefCounted:
	signal finished(image: String)

	var done := false
	var image := ""

	func run(provider: Callable, game: Dictionary) -> void:
		var value: Variant = await provider.call(game)
		if value is String: finish(value)
		else: finish()

	func finish(value: String = "") -> void:
		if done: return
		done = true
		image = value
		finished.emit(value)

func _capture(provider: Callable, game: Dictionary) -> String:
	if not is_inside_tree() or not provider.is_valid(): return ""
	var owner_node := provider.get_object() as Node
	var capture := Capture.new()
	var timeout := get_tree().create_timer(REQUEST_TIMEOUT_SEC, true, false, true)
	timeout.timeout.connect(capture.finish)
	if is_instance_valid(owner_node): owner_node.tree_exiting.connect(capture.finish)
	capture.run(provider, game)
	if not capture.done: await capture.finished
	if timeout.timeout.is_connected(capture.finish): timeout.timeout.disconnect(capture.finish)
	if is_instance_valid(owner_node) and owner_node.tree_exiting.is_connected(capture.finish):
		owner_node.tree_exiting.disconnect(capture.finish)
	return capture.image

func push_hero_card(game_dict: Dictionary, config: Dictionary = {}) -> bool:
	var cfg := get_config() if config.is_empty() else config
	if not _valid_config(cfg) or not _card_provider.is_valid(): return false
	var image := await _capture(_card_provider, game_dict)
	if image.is_empty(): return false
	return await _post(cfg, "image", {"image": image, "refreshNow": true, "link": APP_LINK, "border": 1, "ditherType": "NONE"})

func push_stats_card(game_dict: Dictionary, config: Dictionary = {}) -> bool:
	var cfg := get_config() if config.is_empty() else config
	if not _valid_config(cfg) or not _icon_provider.is_valid(): return false
	var icon := await _capture(_icon_provider, game_dict)
	if icon.is_empty(): return false
	var stats := _stats(game_dict)
	return await _post(cfg, "text", {"title": tr("The Sleepy Knight"), "message": stats.message,
		"signature": stats.date, "icon": icon, "link": APP_LINK, "styles": {"message": {"fontFamily": "FusionPixel12"}}})

func _stats(game: Dictionary) -> Dictionary:
	var locale := get_node_or_null(^"/root/Locale") if is_inside_tree() else null
	var labels: Array = LABELS.get(locale.get_locale() if locale else "en", LABELS.en)
	var nights: Array = game.nights if game.get("nights") is Array else []
	var perfect := 0
	for night: Variant in nights:
		if night is Dictionary and night.get("outcome") == "PERFECT": perfect += 1
	var rate := roundi(100.0 * perfect / nights.size()) if not nights.is_empty() else 0
	var last: Variant = nights.back() if not nights.is_empty() else null
	var outcome := "—"
	var date := Time.get_date_string_from_system(true)
	if last is Dictionary:
		outcome = "%s (%+d HP)" % [_outcome(str(last.get("outcome", ""))), int(last.get("hpDelta", 0))]
		if last.get("date") is String: date = last.date
	return {"date": date, "message": "%s   %s\n----------------------\n%s   %d / 7\n%s   %d%%" % [
		labels[0], outcome, labels[1], int(game.get("perfectWeekStreak", 0)), labels[2], rate]}

func _outcome(id: String) -> String:
	var label: String
	match id:
		"PERFECT": label = tr("Perfect")
		"GOOD": label = tr("Good")
		"BAD": label = tr("Bad")
		"TERRIBLE": label = tr("Terrible")
		"MISSED": label = tr("Missed")
		_: return "—"
	# Some catalogs only have the uppercase night-outcome key, not its display-case alias.
	return tr(id).capitalize() if label == id.capitalize() else label

func _post(cfg: Dictionary, kind: String, payload: Dictionary) -> bool:
	if not is_inside_tree() or _api_base.is_empty(): return false
	var req := HTTPRequest.new()
	req.timeout = REQUEST_TIMEOUT_SEC
	req.max_redirects = 0
	req.body_size_limit = 1024 * 1024
	add_child(req)
	var url := "%s/%s/%s" % [_api_base, cfg.deviceId.uri_encode(), kind]
	var headers := PackedStringArray(["Authorization: Bearer " + cfg.apiKey, "Content-Type: application/json"])
	if req.request(url, headers, HTTPClient.METHOD_POST, JSON.stringify(payload)) != OK:
		req.queue_free()
		return false
	var response: Array = await req.request_completed
	req.queue_free()
	return response[0] == HTTPRequest.RESULT_SUCCESS and response[1] >= 200 and response[1] < 300

func schedule_push(game_dict: Dictionary) -> void:
	if not _debounce.is_inside_tree(): return
	_pending = game_dict
	_debounce.start(DEBOUNCE_SEC)

func _flush() -> void:
	var game := _pending
	_pending = {}
	var cfg := get_config()
	if not cfg.is_empty():
		push_hero_card(game, cfg)
		push_stats_card(game, cfg)

func customize_widgets(device_id: String = "", api_key: String = "") -> Dictionary:
	var result := {"ok": false, "image_ok": false, "text_ok": false}
	if not device_id.is_empty() or not api_key.is_empty():
		if not set_config(device_id, api_key): return result
	var cfg := get_config()
	if cfg.is_empty(): return result
	var state := get_node_or_null(^"/root/GameState")
	var game: Dictionary = state.state.game if state != null and state.hero != null else DemoNights.playable_game()
	var pair := PushPair.new()
	pair.send(&"image_ok", push_hero_card.bind(game, cfg))
	pair.send(&"text_ok", push_stats_card.bind(game, cfg))
	if pair.results.size() < 2: await pair.finished
	return {"ok": pair.results.image_ok and pair.results.text_ok, "image_ok": pair.results.image_ok, "text_ok": pair.results.text_ok}

class PushPair extends RefCounted:
	signal finished
	var results := {}

	func send(key: StringName, push: Callable) -> void:
		results[key] = await push.call()
		if results.size() == 2: finished.emit()
