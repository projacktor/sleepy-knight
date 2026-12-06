extends Control
## Settings screen — the Godot port of `src/screens/SettingsScreen.tsx`,
## `SettingsRows.tsx`, `EinkLinkPanel.tsx`, `MiFitnessPanel.tsx` plus the
## `PLAN.md` stage 4-6 additions (language picker, sound, native alarm, guide).
##
## Every row is the text-free plank slice with a real localized Label on top, and
## every drawer is painted from the dropdown slices, so one PNG set serves `en`,
## `ru` and `zh-Hans` (AGENTS.md: no per-language art). Captions that are plain
## msgids ride Godot's auto translation; values and parameterised strings are
## rebuilt in `_refresh_text()` when `Locale.locale_changed` fires, so switching
## language here never reloads the scene.
##
## Native work is delegated to `NativeSync`: this screen asks it to enable the
## alarm or the reminders and reads back what it scheduled. Opening a deep link
## routes; it never marks a check-in.

const DEFAULT_WAKE_MIN: int = 1140 # 07:00, AlarmConfig.DEFAULT_WAKE_MIN
const DEMO_TAP_COUNT: int = 5
const DEMO_TAP_WINDOW_MS: int = 1500
const PLUGIN_DEV_SCENE: String = "res://scenes/dev/plugin_dev/plugin_dev.tscn"
const REGIONS: PackedStringArray = ["de", "cn", "ru", "i2", "sg", "us"]
const REGION_KEYS: Dictionary = {
	"de": "de - Europe",
	"cn": "cn - China Mainland",
	"ru": "ru - Russia",
	"i2": "i2 - India",
	"sg": "sg - Singapore / international",
	"us": "us - United States",
}
const LANGUAGE_CODES: PackedStringArray = ["AUTO", "ru", "en", "zh-Hans"]
const COLOR_INK: Color = Color("f2e2ba")
const COLOR_TAN: Color = Color("c9a877")
const COLOR_GOLD: Color = Color("efb33f")
const COLOR_LEAF: Color = Color("8fc46a")
const COLOR_CRIMSON: Color = Color("d6503c")
const COLOR_GOLD_LIGHT: Color = Color("ffd970")
# Text fields: a dark input well with a lit edge, a bright caret and a clear
# selection, so a field is obviously tappable and editable on a phone.
const FIELD_HEIGHT: float = 38.0
const COLOR_FIELD: Color = Color("140d07")
const COLOR_FIELD_EDGE: Color = Color("8a6234")
const COLOR_FIELD_FOCUS: Color = Color("efb33f")
const COLOR_FIELD_CARET: Color = Color("ffd970")
const COLOR_FIELD_SELECTION: Color = Color("6b4423")
const COLOR_FIELD_PLACEHOLDER: Color = Color("8f7653")

var _sync: Node = null
var _api: Node = null
var _eink: Node = null
var _mifit: Node = null
var _game: Node = null
var _audio: Node = null
var _locale: Node = null
var _bridge: Object = null

var _rows: VBoxContainer = null
var _plank_window: SettingsPlank = null
var _plank_language: SettingsPlank = null
var _plank_sound: SettingsPlank = null
var _plank_notifications: SettingsPlank = null
var _plank_alarm: SettingsPlank = null
var _plank_mifit: SettingsPlank = null
var _plank_eink: SettingsPlank = null
var _drawer_language: SettingsDrawer = null
var _drawer_alarm: SettingsDrawer = null
var _drawer_mifit: SettingsDrawer = null
var _drawer_eink: SettingsDrawer = null
var _toggle_sound: SettingsToggle = null
var _toggle_notifications: SettingsToggle = null
var _toggle_alarm: SettingsToggle = null
var _wheel: WheelPicker = null
var _alarm_hint: Label = null
var _exact_hint: Label = null
var _exact_button: PixelButton = null
var _language_buttons: Array[PixelButton] = []
var _mifit_connected_box: VBoxContainer = null
var _mifit_form_box: VBoxContainer = null
var _mifit_email_box: VBoxContainer = null
var _mifit_login_button: PixelButton = null
var _mifit_region_hint: Label = null
var _region_buttons: Dictionary = {}
var _username: LineEdit = null
var _password: LineEdit = null
var _email_code: LineEdit = null
var _mifit_connect: PixelButton = null
var _mifit_verify: PixelButton = null
var _mifit_error: Label = null
var _device_id: LineEdit = null
var _api_key: LineEdit = null
var _scan_button: PixelButton = null
var _eink_status: Label = null
var _modal: Control = null
var _version: PixelButton = null
var _quick_links: HBoxContainer = null

var _wrapped: Array[Label] = []
var _taps: Array[int] = []
var _mifit_phase: String = "idle"
var _challenge_id: String = ""
var _region: String = ""
var _scanning: bool = false
var _busy: bool = false
var _pending_drawer: String = ""


## Optional params: `{"open": "language" | "alarm" | "mifit" | "eink"}` pre-expands
## one drawer, mirroring the RN rows that open on their own.
func setup(params: Dictionary) -> void:
	var requested: Variant = params.get("open", params.get("drawer", ""))
	if requested is String:
		_pending_drawer = requested


func _ready() -> void:
	KitTheme.apply(self)
	_game = get_node_or_null("/root/GameState")
	_locale = get_node_or_null("/root/Locale")
	_audio = get_node_or_null("/root/AudioService")
	_mifit = get_node_or_null("/root/MifitState")
	if _sync == null:
		_sync = NativeSyncNode.ensure_instance()
	if _api == null:
		_api = get_node_or_null("/root/ApiClient")
	if _eink == null:
		_eink = get_node_or_null("/root/EinkService")
	_bridge = _sync.get_bridge() if _sync != null else null
	_region = String(_mifit.region) if _mifit != null and _mifit.region != null else ""
	_build()
	if not _pending_drawer.is_empty():
		set_drawer(_pending_drawer, true)
	if _bridge != null:
		if _bridge.has_signal(&"nfc_scanned"):
			_bridge.connect(&"nfc_scanned", _on_nfc_scanned)
		if _bridge.has_signal(&"plugin_event"):
			_bridge.connect(&"plugin_event", _on_plugin_event)
	if _locale != null and not _locale.is_connected(&"locale_changed", _on_locale_changed):
		_locale.connect(&"locale_changed", _on_locale_changed)
	if _mifit != null and not _mifit.is_connected(&"changed", _on_mifit_changed):
		_mifit.connect(&"changed", _on_mifit_changed)
	if _game != null and not _game.is_connected(&"changed", _on_game_changed):
		_game.connect(&"changed", _on_game_changed)
	_refresh_text()


func _exit_tree() -> void:
	if _bridge != null and is_instance_valid(_bridge):
		if _bridge.has_signal(&"nfc_scanned") and _bridge.is_connected(&"nfc_scanned", _on_nfc_scanned):
			_bridge.disconnect(&"nfc_scanned", _on_nfc_scanned)
		if _bridge.has_signal(&"plugin_event") and _bridge.is_connected(&"plugin_event", _on_plugin_event):
			_bridge.disconnect(&"plugin_event", _on_plugin_event)
	if _locale != null and is_instance_valid(_locale) and _locale.is_connected(&"locale_changed", _on_locale_changed):
		_locale.disconnect(&"locale_changed", _on_locale_changed)
	if _mifit != null and is_instance_valid(_mifit) and _mifit.is_connected(&"changed", _on_mifit_changed):
		_mifit.disconnect(&"changed", _on_mifit_changed)
	if _game != null and is_instance_valid(_game) and _game.is_connected(&"changed", _on_game_changed):
		_game.disconnect(&"changed", _on_game_changed)


## Integration and test seam: drive the screen with a coordinator of your own.
func set_services(sync: Node, api: Node, eink: Node) -> void:
	_sync = sync
	_api = api
	_eink = eink
	_bridge = sync.get_bridge() if sync != null else null


func native_sync() -> Node:
	return _sync


func mifit_phase() -> String:
	return _mifit_phase


func modal_open() -> bool:
	return _modal != null and _modal.visible


func drawer_open(kind: String) -> bool:
	return _drawer(kind) != null and _drawer(kind).visible


func set_drawer(kind: String, open: bool) -> void:
	var drawer := _drawer(kind)
	if drawer == null:
		return
	drawer.visible = open
	if open and drawer == _drawer_alarm:
		_wheel.setup(_wake_values(_effective_wake()), _effective_wake())


func _drawer(kind: String) -> SettingsDrawer:
	match kind:
		"language":
			return _drawer_language
		"alarm":
			return _drawer_alarm
		"mifit":
			return _drawer_mifit
		"eink":
			return _drawer_eink
	return null


# ---------------------------------------------------------------------------------
# Assembly


func _build() -> void:
	var background := ColorRect.new()
	background.name = "Background"
	background.color = Color("0e0903")
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	var margin := MarginContainer.new()
	margin.name = "SafeMargin"
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for pair: Array in [["margin_left", 11], ["margin_top", 14], ["margin_right", 11], ["margin_bottom", 16]]:
		margin.add_theme_constant_override(StringName(String(pair[0])), int(pair[1]))
	add_child(margin)

	var layout := VBoxContainer.new()
	layout.name = "Layout"
	layout.add_theme_constant_override(&"separation", 12)
	margin.add_child(layout)

	var header := HBoxContainer.new()
	header.name = "Header"
	header.add_theme_constant_override(&"separation", 8)
	layout.add_child(header)
	var back := _button("", "Back")
	back.name = "BackButton"
	back.tone = "wood"
	back.pressed.connect(_go_back)
	header.add_child(back)
	var title := preload("res://ui/common/ScreenTitle.tscn").instantiate() as ScreenTitle
	title.name = "Title"
	title.translation_key = "Settings"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)

	# TouchScroll: no scrollbar, and a finger drag scrolls from wherever it
	# starts (a plank, a button, a text field) without clicking what is under it.
	var scroll := TouchScroll.new()
	scroll.name = "Scroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(scroll)

	_rows = VBoxContainer.new()
	_rows.name = "Rows"
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows.add_theme_constant_override(&"separation", 12)
	scroll.add_child(_rows)

	_build_window_row()
	_build_language_row()
	_build_toggle_rows()
	_build_alarm_row()
	_build_mifit_row()
	_build_eink_row()
	_build_navigation_rows()
	_build_version_footer()
	_build_modal()
	_refresh_values()


func _build_window_row() -> void:
	_plank_window = _plank("WindowRow", "Sleep window")
	_rows.add_child(_plank_window)


func _build_language_row() -> void:
	_plank_language = _plank("LanguageRow", "Language")
	_drawer_language = _drawer_node("LanguageDrawer")
	for index: int in range(_language_count()):
		var option := _button("", "")
		option.name = "LanguageOption%d" % index
		option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		option.pressed.connect(_choose_language.bind(index))
		_language_buttons.append(option)
		_drawer_language.get_content().add_child(option)
	_plank_language.pressed.connect(func() -> void: _toggle_drawer(_drawer_language))
	_rows.add_child(_plank_language)
	_rows.add_child(_drawer_language)


func _build_toggle_rows() -> void:
	_plank_sound = _plank("SoundRow", "Sound")
	_toggle_sound = SettingsToggle.new(_audio != null and bool(_audio.is_sound_enabled()))
	_toggle_sound.name = "SoundToggle"
	_toggle_sound.changed.connect(func(value: bool) -> void:
		if _audio != null:
			_audio.set_sound_enabled(value)
		_refresh_values())
	_plank_sound.set_accessory(_toggle_sound)
	_plank_sound.pressed.connect(func() -> void: _toggle_sound.flip())
	_rows.add_child(_plank_sound)

	_plank_notifications = _plank("NotificationsRow", "Notifications")
	_toggle_notifications = SettingsToggle.new(_sync != null and bool(_sync.notifications_enabled()))
	_toggle_notifications.name = "NotificationsToggle"
	_toggle_notifications.changed.connect(_set_notifications)
	_plank_notifications.set_accessory(_toggle_notifications)
	_plank_notifications.pressed.connect(func() -> void: _toggle_notifications.flip())
	_rows.add_child(_plank_notifications)


func _build_alarm_row() -> void:
	_plank_alarm = _plank("AlarmRow", "Alarm")
	_toggle_alarm = SettingsToggle.new(_sync != null and bool(_sync.alarm_enabled()))
	_toggle_alarm.name = "AlarmToggle"
	_toggle_alarm.changed.connect(_set_alarm)
	_plank_alarm.set_accessory(_toggle_alarm)
	_plank_alarm.pressed.connect(func() -> void: _toggle_alarm.flip())
	_rows.add_child(_plank_alarm)

	_drawer_alarm = _drawer_node("AlarmDrawer")
	_drawer_alarm.get_content().add_child(_hint("WakeTimeHint", "Wake time"))
	_wheel = preload("res://ui/common/WheelPicker.tscn").instantiate() as WheelPicker
	_wheel.name = "WakeWheel"
	_wheel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wheel.value_changed.connect(_choose_wake_minute)
	_drawer_alarm.get_content().add_child(_wheel)
	_alarm_hint = _dynamic_hint("AlarmNextHint", COLOR_GOLD_LIGHT)
	_drawer_alarm.get_content().add_child(_alarm_hint)
	_exact_hint = _hint("ExactAlarmHint", "Android can delay this alarm. Allow exact alarms so it rings on time.")
	_exact_hint.add_theme_color_override(&"font_color", COLOR_CRIMSON)
	_drawer_alarm.get_content().add_child(_exact_hint)
	_exact_button = _button("", "Allow exact alarms")
	_exact_button.name = "ExactAlarmButton"
	_exact_button.tone = "gold"
	_exact_button.pressed.connect(func() -> void:
		if _sync != null:
			_sync.open_exact_alarm_settings())
	_drawer_alarm.get_content().add_child(_exact_button)
	_drawer_alarm.get_content().add_child(_hint("AlarmSecurityHint",
		"The alarm rings on the lock screen. Dismissing it does not mark a wake-up."))
	_rows.add_child(_drawer_alarm)


func _build_mifit_row() -> void:
	_plank_mifit = _plank("MiFitRow", "Mi Fit")
	_drawer_mifit = _drawer_node("MiFitDrawer")
	var content := _drawer_mifit.get_content()
	content.add_child(_hint("MiFitTitle", "Mi Fitness"))
	_mifit_login_button = _button("", "Login to Xiaomi account")
	_mifit_login_button.name = "MiFitLoginButton"
	_mifit_login_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mifit_login_button.pressed.connect(func() -> void:
		_mifit_phase = "form"
		_render_mifit())
	content.add_child(_mifit_login_button)

	_mifit_form_box = _block("MiFitForm")
	content.add_child(_mifit_form_box)
	_mifit_form_box.add_child(_hint("MiFitRegionHelp",
		"Use the region selected in your Mi Fitness profile, not necessarily your Xiaomi Account country. If unsure, check Mi Fitness > Profile > Settings > Region."))
	# Two columns of wrapped captions: a region name up to
	# "sg — Сингапур / международный" breaks onto a second line inside a
	# half-width cell, so the grid is never wider than the drawer. Every cell
	# reserves two lines, which keeps the six buttons one height.
	var grid := GridContainer.new()
	grid.name = "RegionGrid"
	grid.columns = 2
	grid.add_theme_constant_override(&"h_separation", 4)
	grid.add_theme_constant_override(&"v_separation", 8)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mifit_form_box.add_child(grid)
	for region: String in REGIONS:
		var option := _button("", REGION_KEYS[region])
		option.name = "Region" + region
		option.compact = true
		option.wrap_label = true
		option.label_lines = 2
		option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		option.pressed.connect(_choose_region.bind(region))
		_region_buttons[region] = option
		grid.add_child(option)
	_username = _edit("MiFitUsername", "Xiaomi login", false, 0)
	_mifit_form_box.add_child(_username)
	_password = _edit("MiFitPassword", "Password", true, 0)
	_mifit_form_box.add_child(_password)
	_username.text_changed.connect(func(_text: String) -> void: _render_mifit())
	_password.text_changed.connect(func(_text: String) -> void: _render_mifit())
	_mifit_connect = _button("", "Connect")
	_mifit_connect.name = "MiFitConnectButton"
	_mifit_connect.tone = "gold"
	_mifit_connect.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mifit_connect.pressed.connect(_connect_mifit)
	_mifit_form_box.add_child(_mifit_connect)

	_mifit_email_box = _block("MiFitEmail")
	content.add_child(_mifit_email_box)
	_mifit_email_box.add_child(_hint("MiFitEmailSent", "Xiaomi sent a one-time code to your account email."))
	_email_code = _edit("MiFitCode", "Email code", false, 6)
	_mifit_email_box.add_child(_email_code)
	_mifit_verify = _button("", "Verify code")
	_mifit_verify.name = "MiFitVerifyButton"
	_mifit_verify.tone = "gold"
	_mifit_verify.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mifit_verify.pressed.connect(_verify_mifit)
	_mifit_email_box.add_child(_mifit_verify)

	content.add_child(_hint("MiFitSecurity",
		"We never save your Xiaomi password or email code. After login, only an encrypted session token is stored on this device so you can stay connected."))
	_mifit_error = _dynamic_hint("MiFitError", COLOR_CRIMSON)
	content.add_child(_mifit_error)

	_mifit_connected_box = _block("MiFitConnected")
	content.add_child(_mifit_connected_box)
	_mifit_connected_box.add_child(_hint("MiFitConnectedLabel", "Mi Fitness connected"))
	_mifit_region_hint = _dynamic_hint("MiFitRegion", COLOR_TAN)
	_mifit_connected_box.add_child(_mifit_region_hint)
	_mifit_connected_box.add_child(_hint("MiFitSaved", "Saved on this device"))
	var plan := _button("", "Sleep analysis")
	plan.name = "SleepPlanButton"
	plan.tone = "gold"
	plan.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	plan.pressed.connect(func() -> void: _goto(Routes.SLEEP_PLAN))
	_mifit_connected_box.add_child(plan)
	var disconnect := _button("", "Disconnect")
	disconnect.name = "MiFitDisconnectButton"
	disconnect.danger = true
	disconnect.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	disconnect.pressed.connect(_disconnect_mifit)
	_mifit_connected_box.add_child(disconnect)
	_plank_mifit.pressed.connect(func() -> void: _toggle_drawer(_drawer_mifit))
	_rows.add_child(_plank_mifit)
	_rows.add_child(_drawer_mifit)


func _build_eink_row() -> void:
	_plank_eink = _plank("EinkRow", "E-ink device")
	_drawer_eink = _drawer_node("EinkDrawer")
	var content := _drawer_eink.get_content()
	_scan_button = _button("", "Scan Quote (NFC)")
	_scan_button.name = "ScanNfcButton"
	_scan_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scan_button.pressed.connect(_scan_nfc)
	content.add_child(_scan_button)
	content.add_child(_hint("EinkIdHint",
		"Tap Scan, then hold your phone to the Quote - the device ID is read and filled in for you."))
	_device_id = _edit("EinkDeviceId", "Device ID", false, 0)
	content.add_child(_device_id)
	_api_key = _edit("EinkApiKey", "API key", true, 0)
	content.add_child(_api_key)
	content.add_child(_hint("EinkKeyHint",
		"Get a key once in the Dot app (Open Platform > API keys > Create), then paste the dot_app_... token here."))
	var customize := _button("", "Customize widgets!")
	customize.name = "EinkCustomizeButton"
	customize.tone = "gold"
	customize.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	customize.pressed.connect(_customize_eink)
	content.add_child(customize)
	_eink_status = _dynamic_hint("EinkStatus", COLOR_TAN)
	content.add_child(_eink_status)
	_plank_eink.pressed.connect(func() -> void: _toggle_drawer(_drawer_eink))
	_rows.add_child(_plank_eink)
	_rows.add_child(_drawer_eink)


func _build_navigation_rows() -> void:
	var heroes := _plank("HeroesRow", "Heroes")
	heroes.pressed.connect(func() -> void: _goto(Routes.HEROES))
	_rows.add_child(heroes)
	var journal := _plank("JournalRow", "Sleep journal")
	journal.pressed.connect(func() -> void: _goto(Routes.JOURNAL))
	_rows.add_child(journal)
	var guide := _plank("GuideRow", "How it works")
	guide.pressed.connect(func() -> void: _goto(Routes.GUIDE))
	_rows.add_child(guide)
	var change := _plank("ChangeRow", "Change window")
	change.pressed.connect(func() -> void: _goto(Routes.ONBOARDING, {"mode": "change"}))
	_rows.add_child(change)
	var reset := _plank("ResetRow", "Reset progress")
	reset.value_label().add_theme_color_override(&"font_color", COLOR_CRIMSON)
	reset.pressed.connect(func() -> void: _modal.visible = true)
	_rows.add_child(reset)


func _build_version_footer() -> void:
	_version = _button("", "v0.2.0")
	_version.name = "VersionFooter"
	_version.tone = "wood"
	_version.compact = true
	_version.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_version.pressed.connect(_tap_version)
	_rows.add_child(_version)
	_quick_links = HBoxContainer.new()
	_quick_links.name = "DemoLinks"
	_quick_links.alignment = BoxContainer.ALIGNMENT_CENTER
	_quick_links.add_theme_constant_override(&"separation", 10)
	var gallery := _button("", "Art Gallery")
	gallery.name = "ArtGalleryLink"
	gallery.compact = true
	gallery.pressed.connect(func() -> void: _goto(Routes.ART_GALLERY))
	_quick_links.add_child(gallery)
	var dev := _button("", "Plugin dev")
	dev.name = "PluginDevLink"
	dev.compact = true
	dev.pressed.connect(func() -> void:
		if not ResourceLoader.exists(PLUGIN_DEV_SCENE):
			push_warning("Settings: plugin_dev scene is missing.")
			return
		SceneRouter.go_to(PLUGIN_DEV_SCENE))
	_quick_links.add_child(dev)
	_rows.add_child(_quick_links)


func _build_modal() -> void:
	_modal = Control.new()
	_modal.name = "ResetModal"
	_modal.set_anchors_preset(Control.PRESET_FULL_RECT)
	_modal.visible = false
	add_child(_modal)
	var scrim := ColorRect.new()
	scrim.name = "Scrim"
	scrim.color = Color(0.05, 0.03, 0.01, 0.75)
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_modal.add_child(scrim)
	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_modal.add_child(center)
	var panel := preload("res://ui/common/PixelPanel.tscn").instantiate() as PixelPanel
	panel.name = "ConfirmPanel"
	panel.variant = "wood"
	panel.show_rivets = true
	panel.custom_minimum_size = Vector2(280, 0)
	center.add_child(panel)
	var box := panel.get_content_box() ## ready: the panel is in the tree
	var question := _hint("Question", "Reset ALL progress?")
	question.add_theme_font_size_override(&"font_size", 16)
	question.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(question)
	var actions := HBoxContainer.new()
	actions.name = "Actions"
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override(&"separation", 12)
	box.add_child(actions)
	var cancel := _button("", "Cancel")
	cancel.name = "CancelButton"
	cancel.pressed.connect(func() -> void: _modal.visible = false)
	actions.add_child(cancel)
	var confirm := _button("", "Confirm")
	confirm.name = "ConfirmButton"
	confirm.danger = true
	confirm.pressed.connect(_confirm_reset)
	actions.add_child(confirm)


func _plank(node_name: String, caption: String) -> SettingsPlank:
	var plank := SettingsPlank.new()
	plank.name = node_name
	plank.set_label(caption)
	return plank


func _drawer_node(node_name: String) -> SettingsDrawer:
	var drawer := SettingsDrawer.new()
	drawer.name = node_name
	drawer.visible = false
	return drawer


func _block(node_name: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = node_name
	box.visible = false
	box.add_theme_constant_override(&"separation", 8)
	return box


func _button(text: String, key: String) -> PixelButton:
	var button := preload("res://ui/common/PixelButton.tscn").instantiate() as PixelButton
	if not key.is_empty():
		button.translation_key = key
	else:
		button.label_text = text
	return button


func _hint(node_name: String, key: String) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = key
	label.add_theme_color_override(&"font_color", COLOR_TAN)
	label.add_theme_font_size_override(&"font_size", 12)
	_track_wrap(label)
	return label


## Label whose text is assembled in code: auto translation stays off so a
## formatted string is never looked up as a msgid.
func _dynamic_hint(node_name: String, color: Color) -> Label:
	var label := _hint(node_name, "")
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_color_override(&"font_color", color)
	return label


## Chinese is written without spaces, so `WORD_SMART` would treat a whole sentence
## as one unbreakable word and push the drawer past the screen edge. `ARBITRARY`
## breaks between glyphs, which is what Simplified Chinese needs (PLAN.md stage 2).
func _track_wrap(label: Label) -> void:
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_wrapped.append(label)


func _apply_wrap_modes() -> void:
	var chinese: bool = _locale != null and String(_locale.get_locale()).begins_with("zh")
	for label: Label in _wrapped:
		if is_instance_valid(label):
			label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY if chinese \
				else TextServer.AUTOWRAP_WORD_SMART


func _edit(node_name: String, placeholder: String, secret: bool, max_length: int) -> LineEdit:
	var field := LineEdit.new()
	field.name = node_name
	field.set_meta(&"placeholder_key", placeholder)
	field.placeholder_text = tr(placeholder)
	field.secret = secret
	# A field is as wide as the drawer and never wider, tall enough to be an
	# easy touch target, and drawn as a dark input well with a bright caret so
	# it reads as editable at a glance.
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.custom_minimum_size = Vector2(0.0, FIELD_HEIGHT)
	field.add_theme_font_size_override(&"font_size", 14)
	field.caret_blink = true
	_style_field(field)
	if max_length > 0:
		field.max_length = max_length
	return field


func _style_field(field: LineEdit) -> void:
	var well := StyleBoxFlat.new()
	well.bg_color = COLOR_FIELD
	well.border_color = COLOR_FIELD_EDGE
	well.set_border_width_all(2)
	well.content_margin_left = 10.0
	well.content_margin_right = 10.0
	well.content_margin_top = 4.0
	well.content_margin_bottom = 4.0
	well.anti_aliasing = false
	field.add_theme_stylebox_override(&"normal", well)
	field.add_theme_stylebox_override(&"read_only", well)
	var focused := well.duplicate() as StyleBoxFlat
	focused.border_color = COLOR_FIELD_FOCUS
	field.add_theme_stylebox_override(&"focus", focused)
	field.add_theme_color_override(&"font_color", COLOR_INK)
	field.add_theme_color_override(&"font_placeholder_color", COLOR_FIELD_PLACEHOLDER)
	field.add_theme_color_override(&"caret_color", COLOR_FIELD_CARET)
	field.add_theme_color_override(&"selection_color", COLOR_FIELD_SELECTION)
	field.add_theme_color_override(&"font_selected_color", COLOR_INK)


# ---------------------------------------------------------------------------------
# Refresh


func _refresh_values() -> void:
	if _plank_window == null:
		return
	var window: Variant = _game.window if _game != null else null
	_plank_window.set_value(
		tr("{bed} - {wake}").format({"bed": _clock(int(window.bedMin)), "wake": _clock(int(window.wakeMin))})
		if window != null else "--:--", COLOR_INK)
	_plank_language.set_value(_language_label(int(_locale.get_language())) if _locale != null else "-", COLOR_INK)
	for index: int in range(_language_buttons.size()):
		var chosen: bool = _locale != null and int(_locale.get_language()) == index
		_language_buttons[index].tone = "gold" if chosen else "wood"
		_language_buttons[index].set_label(_language_label(index))
	# The knob already carries the localized ON/OFF caption, so the sound and
	# notifications planks stay clean; the alarm plank shows the ring time instead.
	_plank_sound.hide_value()
	_plank_notifications.hide_value()
	var alarm_on: bool = _toggle_alarm.is_on()
	var wake: int = _effective_wake()
	if alarm_on:
		_plank_alarm.set_value(_clock(wake), COLOR_INK)
	else:
		_plank_alarm.hide_value()
	if alarm_on and not _drawer_alarm.visible:
		_wheel.setup(_wake_values(wake), wake)
	_drawer_alarm.visible = alarm_on
	if alarm_on:
		_paint_alarm(wake)
	var connected: bool = _mifit != null and bool(_mifit.connected)
	_plank_mifit.set_value(tr("Connected") if connected else "", COLOR_GOLD)
	_render_mifit()
	var linked: bool = _eink != null and bool(_eink.has_config())
	_eink_status.text = tr("Linked") if linked else tr("Not linked")
	_plank_eink.set_value(_eink_status.text, COLOR_GOLD if linked else COLOR_TAN)
	_render_version()


func _paint_alarm(wake: int) -> void:
	var stamp: int = _sync.next_alarm_at_ms() if _sync != null else 0
	var text: String = _clock(wake)
	if stamp > 0:
		var at: Dictionary = Time.get_datetime_dict_from_unix_time(int(stamp / 1000))
		text = "%02d:%02d" % [int(at.hour), int(at.minute)]
	_alarm_hint.text = tr("Rings at {time}").format({"time": text})
	var blocked: bool = _sync != null and bool(_sync.needs_exact_alarm_prompt())
	_exact_hint.visible = blocked
	_exact_button.visible = blocked


func _render_mifit() -> void:
	var connected: bool = _mifit != null and bool(_mifit.connected)
	_mifit_connected_box.visible = connected
	_mifit_login_button.visible = not connected and _mifit_phase == "idle"
	var form: bool = not connected and (_mifit_phase == "form" or _mifit_phase == "connecting")
	var email: bool = not connected and (_mifit_phase == "email_code" or _mifit_phase == "verifying")
	_mifit_form_box.visible = form
	_mifit_email_box.visible = email
	if form:
		_mifit_connect.disabled = _busy or _region.is_empty() or _username.text.strip_edges().is_empty() \
			or _password.text.is_empty()
		_mifit_connect.translation_key = "Connecting..." if _busy else "Connect"
	if email:
		_mifit_verify.disabled = _busy or _email_code.text.strip_edges().is_empty()
		_mifit_verify.translation_key = "Verifying..." if _busy else "Verify code"
	for region: String in _region_buttons:
		var button := _region_buttons[region] as PixelButton
		button.tone = "gold" if region == _region else "wood"
	var error: Variant = _mifit.last_error if _mifit != null else null
	_mifit_error.text = String(error) if error is String else ""
	if connected:
		_mifit_region_hint.text = tr("Region: {region}").format({"region": String(_mifit.region)})


func _render_version() -> void:
	var demo: bool = _game != null and bool(_game.state.game.demoMode)
	_version.translation_key = "DEMO MODE ACTIVE" if demo else "v0.2.0"
	_quick_links.visible = demo


func _language_label(index: int) -> String:
	if _locale == null:
		return "-"
	return "%s (%s)" % [_locale.get_language_label(index), LANGUAGE_CODES[clampi(index, 0, 3)]]


func _language_count() -> int:
	return int(_locale.get_language_count()) if _locale != null else 0


func _effective_wake() -> int:
	return int(_sync.effective_alarm_wake_min()) if _sync != null else DEFAULT_WAKE_MIN


func _clock(minutes: int) -> String:
	return SleepWindow.format_clock(minutes)


func _wake_values(preferred: int) -> PackedInt32Array:
	var values := PackedInt32Array()
	for minute: int in range(960, 1381, 15):
		values.append(minute)
	if preferred not in values:
		values.append(preferred)
		values.sort()
	return values


func _toggle_drawer(drawer: SettingsDrawer) -> void:
	set_drawer(_kind_of(drawer), not drawer.visible)


func _kind_of(drawer: SettingsDrawer) -> String:
	if drawer == _drawer_alarm:
		return "alarm"
	if drawer == _drawer_mifit:
		return "mifit"
	if drawer == _drawer_eink:
		return "eink"
	return "language"


# ---------------------------------------------------------------------------------
# Handlers


func _go_back() -> void:
	var router := get_node_or_null("/root/SceneRouter")
	if router != null and bool(router.call("can_go_back")):
		router.call("back")
		return
	push_warning("Settings: nothing on the back stack; staying put.")


func _choose_language(index: int) -> void:
	if _locale != null:
		_locale.set_language(index)
	# Picking System while the OS already matches is not a locale change, so the
	# picker captions are refreshed here instead of waiting for the signal.
	_refresh_text()


func _on_locale_changed(_tag: String) -> void:
	_refresh_text()


## Msgid captions auto-translate; placeholders and code-assembled strings do not,
## so they are rewritten here without rebuilding or reloading the scene.
func _refresh_text() -> void:
	if _toggle_sound != null:
		_toggle_sound.refresh_text()
		_toggle_notifications.refresh_text()
		_toggle_alarm.refresh_text()
	_apply_wrap_modes()
	for field: LineEdit in [_username, _password, _email_code, _device_id, _api_key]:
		if field != null:
			field.placeholder_text = tr(String(field.get_meta(&"placeholder_key")))
	if _wheel != null:
		_wheel.queue_redraw()
	_refresh_values()


func _set_notifications(value: bool) -> void:
	if _sync != null:
		_sync.set_notifications_enabled(value)
		if value:
			_sync.request_notifications_permission()
	_refresh_values()


func _set_alarm(value: bool) -> void:
	if _sync != null:
		_sync.set_alarm_enabled(value)
	_refresh_values()


func _choose_wake_minute(minutes: int) -> void:
	if _sync != null:
		_sync.set_alarm_wake_min(minutes)
	_refresh_values()


func _choose_region(region: String) -> void:
	_region = region
	_render_mifit()


func _connect_mifit() -> void:
	if _api == null or _busy:
		return
	var username := _username.text.strip_edges()
	if _region.is_empty() or username.is_empty() or _password.text.is_empty():
		return
	_busy = true
	_mifit_phase = "connecting"
	_render_mifit()
	var result: Dictionary = await _api.mifit_login(username, _password.text, _region)
	_password.text = ""
	_password.release_focus()
	_busy = false
	if not bool(result.get("ok", false)):
		_mifit_phase = "form"
		_note_mifit_error(String(result.get("error", "")))
	elif String(result.get("status", "")) == "email_verification_required":
		_challenge_id = String(result.get("challengeId", ""))
		_region = String(result.get("region", _region))
		_mifit_phase = "email_code"
	else:
		_mifit_phase = "idle"
		_challenge_id = ""
		_email_code.text = ""
		_note_mifit_error("")
	_render_mifit()


func _verify_mifit() -> void:
	if _api == null or _busy or _challenge_id.is_empty():
		return
	var code := _email_code.text.strip_edges()
	if code.is_empty():
		return
	_busy = true
	_mifit_phase = "verifying"
	_render_mifit()
	var result: Dictionary = await _api.mifit_verify_email(_challenge_id, code)
	_email_code.text = ""
	_busy = false
	if bool(result.get("ok", false)) and String(result.get("status", "")) == "connected":
		_region = String(result.get("region", _region))
		_mifit_phase = "idle"
		_challenge_id = ""
		_note_mifit_error("")
	else:
		_mifit_phase = "email_code"
		if not bool(result.get("ok", false)):
			_note_mifit_error(String(result.get("error", "")))
	_render_mifit()


func _disconnect_mifit() -> void:
	if _api != null:
		_api.disconnect_mifit()
	_mifit_phase = "idle"
	_challenge_id = ""
	_username.text = ""
	_password.text = ""
	_email_code.text = ""
	_note_mifit_error("")
	_refresh_values()


func _note_mifit_error(message: String) -> void:
	if _mifit != null:
		_mifit.set_last_error(null if message.is_empty() else message)
	if message.is_empty():
		_mifit_error.text = ""
		return
	_mifit_error.text = message


func _on_mifit_changed() -> void:
	_refresh_values()


## Demo mode can flip outside this screen (the widget, a debug panel), so the
## version footer and its quick links follow GameState directly.
func _on_game_changed() -> void:
	_refresh_values()


func _scan_nfc() -> void:
	if _bridge == null or _scanning:
		return
	_scanning = true
	_scan_button.translation_key = "Hold phone to Quote..."
	_scan_button.disabled = true
	if not bool(_bridge.is_nfc_supported()) or not bool(_bridge.start_nfc_scan()):
		_end_scan(false)


func _end_scan(found: bool) -> void:
	_scanning = false
	_scan_button.translation_key = "Scan Quote (NFC)"
	_scan_button.disabled = false
	if not found:
		_eink_status.text = tr("Not linked")


func _on_nfc_scanned(payload: Dictionary) -> void:
	_device_id.text = EinkService.parse_device_id(String(payload.get("raw", "")))
	_end_scan(true)


func _on_plugin_event(event_name: String, payload: Dictionary) -> void:
	if event_name == "nfc_error":
		push_warning("Settings: NFC scan failed (%s)" % String(payload.get("reason", "unknown")))
		_end_scan(false)


func _customize_eink() -> void:
	if _eink == null or _busy:
		return
	_busy = true
	var result: Dictionary = await _eink.customize_widgets(_device_id.text, _api_key.text)
	_busy = false
	var linked: bool = bool(result.get("ok", false)) or bool(_eink.has_config())
	_eink_status.text = tr("Linked") if linked else tr("Not linked")
	_plank_eink.set_value(_eink_status.text, COLOR_GOLD if linked else COLOR_TAN)
	if linked:
		_api_key.text = ""


# ---------------------------------------------------------------------------------
# Reset and demo unlock


func _confirm_reset() -> void:
	_modal.visible = false
	if _game != null:
		_game.call("reset")
	var route: StringName = Routes.TAVERN_ORACLE
	if not ResourceLoader.exists(Routes.scene_path(route)):
		route = Routes.START_HOME
	if not _goto(route, {}, true):
		push_warning("Settings: progress reset saved; neither Oracle nor Home is ported yet.")


func _tap_version() -> void:
	var now: int = Time.get_ticks_msec()
	var fresh: Array[int] = []
	for at: int in _taps:
		if now - at < DEMO_TAP_WINDOW_MS:
			fresh.append(at)
	fresh.append(now)
	if fresh.size() >= DEMO_TAP_COUNT:
		fresh.clear()
		if _game != null:
			_game.call("toggle_demo_mode")
	_taps = fresh
	_render_version()


func _goto(route: StringName, params: Dictionary = {}, replace: bool = false) -> bool:
	var path := Routes.scene_path(route)
	if path.is_empty() or not ResourceLoader.exists(path):
		push_warning("Settings: route %s has no scene yet; staying put." % String(route))
		return false
	SceneRouter.go_to(path, params, replace)
	return true
