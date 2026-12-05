extends RefCounted

const Checks := preload("res://services/tests/checks.gd")
const Loopback := preload("res://services/tests/loopback.gd")
const Secret := preload("res://state/secure_store.gd")
const DEMO := preload("res://state/demo_nights.gd")
const IMAGE := "/quote/image"
const TEXT := "/quote/text"
const LINK := "eightbitsleep://"
const STYLE := {"message": {"fontFamily": "FusionPixel12"}}
const LABELS := {
	"en": ["The Sleepy Knight", "LAST NIGHT   Good (+0 HP)", "PERFECT WEEK", "PERFECT RATE"],
	"ru": ["Сонный рыцарь", "ПРОШЛАЯ НОЧЬ   Хорошо (+0 HP)", "ИДЕАЛЬНАЯ НЕДЕЛЯ", "ДОЛЯ ИДЕАЛЬНЫХ"],
	"zh-Hans": ["瞌睡骑士", "昨晚   良好 (+0 HP)", "完美周", "完美率"]}

var _tree: SceneTree
var _captures: Array[Dictionary] = []
var _card_png: String
var _icon_png: String

func run(t: Checks, mock: Loopback) -> void:
	_tree = t.tree
	var script := t.script_at("res://services/eink_service.gd")
	if not script: return
	for row: Array in [["https://dot.mindreset.tech/clip/quote/0/2/7CE8B17A3FCC", "7CE8B17A3FCC"],
		["https://dot.mindreset.tech/clip/quote/0/2/ABC123/?x=1", "ABC123"], ["  7CE8B17A3FCC  ", "7CE8B17A3FCC"],
		[" /clip/ABC////#hash?x=1 ", "ABC"], ["id?not-a-url", "id?not-a-url"], ["   ", ""], ["///?path=/x", ""], ["path/0", "0"]]:
		t.check(script.parse_device_id(row[0]) == row[1], "parse_device_id: " + row[0])
	var eink := t.tree.root.get_node_or_null("EinkService") as EinkService
	if not t.check(eink != null, "EinkService mounted at its root path"): return
	eink.set_api_base(mock.origin + "///")
	var token := Crypto.new().generate_random_bytes(24).hex_encode()
	var cfg := {"deviceId": "quote", "apiKey": token}
	var path := t.directory.path_join("eink.json")
	var secure := t.tree.root.get_node("SecureStore")
	t.check(not eink.has_config() and eink.get_config().is_empty(), "fresh Dot install is unconfigured")
	t.check(eink.set_config(" https://example.invalid/clip/quote/?q=1 ", " " + token + " "), "split config saved")
	t.check(JSON.parse_string(FileAccess.get_file_as_string(path)) == {"deviceId": "quote"}, "eink.json only stores deviceId")
	t.check(secure.get(Secret.DOT_API_KEY) == token, "Dot key stored in secure slot")
	var copy: Node = script.new()
	t.tree.root.add_child(copy)
	t.check(copy.get_config() == cfg and copy.has_config(), "config reloads on new instance")
	copy.free()
	t.check(eink.clear_config() and not eink.has_config() and not FileAccess.file_exists(path) and secure.get(Secret.DOT_API_KEY) == null, "clear removes both credentials and device file")
	var count := mock.calls.size()
	var gate := CaptureGate.new()
	t.tree.root.add_child(gate)
	eink.set_capture_providers(_card, gate.capture)
	var barrier_result := {}
	_request_stats(eink, cfg, barrier_result)
	gate.queue_free()
	await t.tree.create_timer(0.12).timeout
	t.check(barrier_result.get("value") == false, "provider removed mid-capture returns false rather than stranding caller")
	eink.set_capture_providers(Callable(), Callable())
	t.check(not await eink.push_hero_card({}) and not await eink.push_stats_card({}), "no config skips both pushes")
	t.check(not await eink.push_hero_card({}, cfg) and not await eink.push_stats_card({}, cfg) and mock.calls.size() == count, "no providers skips HTTP")
	_card_png = _png(296, 152)
	_icon_png = _png(40, 40)
	mock.answer(IMAGE, "", 204)
	mock.answer(TEXT, "", 204)
	gate = CaptureGate.new()
	t.tree.root.add_child(gate)
	eink.set_capture_providers(_card, gate.capture)
	_request_stats(eink, cfg, barrier_result)
	gate.capture_ready.emit(_icon_png)
	await t.tree.create_timer(0.15).timeout
	t.check(barrier_result.value == true and mock.calls.back().body.icon == _icon_png, "signal provider forwards emitted PNG")
	gate.free()
	eink.set_capture_providers(_card, _icon)
	var locale := t.tree.root.get_node("Locale")
	for tag: String in LABELS:
		locale._apply(tag, true)
		count = mock.calls.size()
		var result: Dictionary = await eink.customize_widgets("quote", token) if tag == "en" else await eink.customize_widgets()
		t.check(result == {"ok": true, "image_ok": true, "text_ok": true}, "both demo cards pushed: " + tag)
		if not t.check(mock.calls.size() == count + 2, "exactly two Dot requests"): continue
		var parts: Array = LABELS[tag]
		var message := "%s\n----------------------\n%s   3 / 7\n%s   40%%" % [parts[1], parts[2], parts[3]]
		for call: Dictionary in mock.calls.slice(count):
			t.check(call.method == "POST" and call.headers.get("authorization") == "Bearer " + token and call.headers.get("content-type") == "application/json", "Dot JSON and bearer headers")
			if call.path == IMAGE:
				t.check(call.body == {"image": _card_png, "refreshNow": true, "link": LINK, "border": 1.0, "ditherType": "NONE"}, "exact image payload")
			else:
				t.check(call.path == TEXT and call.body == {"title": parts[0], "message": message, "signature": "2026-07-21", "icon": _icon_png, "link": LINK, "styles": STYLE}, "exact localized text payload: " + tag)
		t.check(_captures.back() == DEMO.playable_game(), "fresh install uses demo state")
	await _outcomes(t, eink, mock)
	gate = CaptureGate.new()
	t.tree.root.add_child(gate)
	eink.set_capture_providers(gate.capture, _icon)
	var unblock := t.tree.create_timer(0.3)
	var release := gate.capture_ready.emit.bind(_card_png)
	unblock.timeout.connect(release, CONNECT_ONE_SHOT)
	mock.on_call = func(path_seen: String) -> void:
		if path_seen == TEXT: gate.capture_ready.emit(_card_png)
	count = mock.calls.size()
	await eink.customize_widgets()
	t.check(mock.calls[count].path == TEXT, "text reaches device even while image capture waits")
	mock.on_call = Callable()
	if unblock.timeout.is_connected(release): unblock.timeout.disconnect(release)
	gate.queue_free()
	eink.set_capture_providers(_card, _icon)
	locale._apply("en", true)
	var state := t.tree.root.get_node("GameState")
	await _debounce(t, eink, mock, state)
	await eink.customize_widgets()
	t.check(_captures.back() == state.state.game, "customize uses real hero once onboarded")
	mock.answer(IMAGE, {}, 500)
	t.check(await eink.customize_widgets() == {"ok": false, "image_ok": false, "text_ok": true}, "image 500 does not suppress text card")
	mock.answer(TEXT, {}, 500)
	t.check(not await eink.push_stats_card(state.state.game), "text 500 returns false")
	eink.set_capture_providers(func(_game: Dictionary) -> String: return "", func(_game: Dictionary) -> Variant: return null)
	count = mock.calls.size()
	t.check(not await eink.push_hero_card({}) and not await eink.push_stats_card({}) and mock.calls.size() == count, "empty/failed capture never posts")
	eink.set_capture_providers(_card, _icon)
	mock.server.stop()
	t.check(not await eink.push_hero_card(state.state.game), "connection refusal is a silent false")
	eink.clear_config()
	await t.tree.process_frame

func _outcomes(t: Checks, eink: Node, mock: Loopback) -> void:
	var locale := t.tree.root.get_node("Locale")
	var outcomes := ["PERFECT", "GOOD", "BAD", "TERRIBLE", "MISSED"]
	var strings := {"en": ["Perfect", "Good", "Bad", "Terrible", "Missed"],
		"ru": ["Идеально", "Хорошо", "Плохо", "Ужасно", "Пропущено"], "zh-Hans": ["完美", "良好", "糟糕", "极差", "未记录"]}
	for tag: String in strings:
		locale._apply(tag, true)
		for i in outcomes.size():
			var ok: bool = await eink.push_stats_card({"nights": [{"outcome": outcomes[i], "hpDelta": -1}]})
			t.check(ok and mock.calls.back().body.message.contains(strings[tag][i] + " (-1 HP)"), "localized signed outcome: %s %s" % [tag, outcomes[i]])
	var ok: bool = await eink.push_stats_card({"nights": []})
	t.check(ok and mock.calls.back().body.message.begins_with("昨晚   —\n") and mock.calls.back().body.message.ends_with("0%") and mock.calls.back().body.signature == Time.get_date_string_from_system(true), "empty history renders placeholder, zero rate and UTC date")

func _debounce(t: Checks, eink: Node, mock: Loopback, state: Node) -> void:
	var count := mock.calls.size()
	var cfg: Dictionary = eink.get_config()
	eink.clear_config()
	state.complete_onboarding({"bedMin": 760, "wakeMin": 1210})
	eink.set_config(cfg.deviceId, cfg.apiKey)
	await t.tree.create_timer(5.2).timeout
	t.check(mock.calls.size() == count, "an unconfigured state change does not queue a push")
	state.toggle_demo_mode()
	await t.tree.create_timer(1.1).timeout
	state.toggle_demo_mode()
	await t.tree.create_timer(4.1).timeout
	t.check(mock.calls.size() == count, "trailing timer restarts on last state change (no leading pair)")
	await t.tree.create_timer(1.2).timeout
	t.check(mock.calls.size() == count + 2 and _captures.back() == state.state.game, "one pair after five seconds with the latest GameState snapshot")

class CaptureGate extends Node:
	signal capture_ready(image: String)

	func capture(_game: Dictionary) -> Signal:
		return capture_ready

func _request_stats(eink: Node, cfg: Dictionary, result: Dictionary) -> void:
	result.value = await eink.push_stats_card({}, cfg)

func _card(game: Dictionary) -> String:
	_captures.append(game)
	return _card_png

func _icon(_game: Dictionary) -> String:
	await _tree.process_frame
	return _icon_png

func _png(w: int, h: int) -> String:
	var image := Image.create_empty(w, h, false, Image.FORMAT_RGB8)
	image.fill(Color.WHITE)
	image.set_pixel(0, 0, Color.BLACK)
	return Marshalls.raw_to_base64(image.save_png_to_buffer())
