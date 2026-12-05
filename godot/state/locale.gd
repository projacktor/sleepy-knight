extends Node
## Locale service autoload, registered as `Locale` in project.godot.
##
## PLAN.md stage 2 requires: a three-way choice (System / Russian / English /
## Simplified Chinese) persisted between launches, applied live through
## TranslationServer, and the language ids normalised to `en`, `ru`,
## `zh-Hans` everywhere (Godot, Android, Go). Save keys, API values and item
## ids are never translated; only user-facing strings from the catalogs go
## through `tr()`.
##
## The visible option labels stay in their own language on purpose
## (`src/screens/SettingsScreen.tsx` language picker): the user must be able
## to find their language even when the current locale is unreadable to them.

signal locale_changed(locale: String)

const Bridge := preload("res://services/android_bridge.gd")

enum Language {
	SYSTEM = 0,
	RUSSIAN = 1,
	ENGLISH = 2,
	CHINESE = 3,
}

const LOCALE_EN: String = "en"
const LOCALE_RU: String = "ru"
const LOCALE_ZH_HANS: String = "zh-Hans"
## AGENTS.md: unsupported system locales fall back to English.
const DEFAULT_LOCALE: String = LOCALE_EN
const SUPPORTED_LOCALES: PackedStringArray = [LOCALE_EN, LOCALE_RU, LOCALE_ZH_HANS]

## Order matches the settings picker in src/screens/SettingsScreen.tsx.
## "Как на устройстве" and "简体中文" are copied verbatim from PLAN.md stage 2.
const LANGUAGE_LABELS: PackedStringArray = [
	"Как на устройстве",
	"Русский",
	"English",
	"简体中文",
]

## ConfigFile rather than ProjectSettings: this is a user choice, not app
## configuration, and it must survive app updates. Same file name as the
## native side will not matter because Godot owns its own user:// directory.
const SAVE_PATH: String = "user://locale.cfg"
const SAVE_SECTION: String = "locale"
const SAVE_KEY: String = "language"

var _language: int = Language.SYSTEM
var _current_locale: String = DEFAULT_LOCALE
var _config: ConfigFile = ConfigFile.new()


func _ready() -> void:
	_load_choice()
	# Startup must not emit locale_changed: screens are not connected yet.
	# They read the effective locale from get_locale() while building.
	_apply(_resolve(), false)


## The persisted preference (Language.SYSTEM or one explicit language).
func get_language() -> int:
	return _language


## The effective locale actually handed to TranslationServer.
## Always one of SUPPORTED_LOCALES, never a raw OS tag.
func get_locale() -> String:
	return _current_locale


func get_language_count() -> int:
	return LANGUAGE_LABELS.size()


func get_language_label(language: int) -> String:
	if language < 0 or language >= LANGUAGE_LABELS.size():
		push_warning("Locale.get_language_label: unknown language %d" % language)
		return LANGUAGE_LABELS[Language.SYSTEM]
	return LANGUAGE_LABELS[language]


func get_language_labels() -> PackedStringArray:
	return LANGUAGE_LABELS.duplicate()


## Persists the choice and applies it immediately. Safe to call repeatedly;
## `locale_changed` only fires when the effective locale actually changes
## (e.g. switching System -> English while the system is English is silent).
func set_language(language: int) -> void:
	if language < Language.SYSTEM or language > Language.CHINESE:
		push_warning("Locale.set_language: unknown language %d" % language)
		return
	_language = language
	_save_choice()
	_apply(_resolve(), true)


## Re-read the OS locale while the preference is System. The platform can
## report a different locale after an Android configuration change; screens
## may call this from their resume hook. Does nothing for explicit choices.
func refresh_system_locale() -> void:
	if _language != Language.SYSTEM:
		return
	_apply(_resolve(), true)


## Map any BCP-47-ish tag to a shipped locale. Pure and static so it can be
## unit-tested from I18nCheck and shared with the Android/Go sides' rules.
##
## Decisions documented for the coordinator / PLAN.md:
## * bare `zh` -> zh-Hans: CLDR and Android treat generic Chinese as
##   Simplified by default.
## * `zh-Hant`, `zh-TW`, `zh-HK`, `zh-MO` -> en: Traditional Chinese is
##   explicitly out of scope (AGENTS.md), and shipping a half-converted
##   Simplified UI to Traditional users would be worse than English.
##   They can still pick 简体中文 manually in Settings.
## * `ru-*` / `en-*` regions collapse to the base language.
## * everything unknown -> en (PLAN.md stage 2 fallback rule).
static func resolve_locale(tag: String) -> String:
	var normalised: String = tag.strip_edges().replace("_", "-").to_lower()
	if normalised.is_empty():
		return DEFAULT_LOCALE
	if normalised == "zh" or normalised.begins_with("zh-hans"):
		return LOCALE_ZH_HANS
	if normalised == "zh-cn" or normalised == "zh-sg":
		return LOCALE_ZH_HANS
	if normalised.begins_with("zh-hant"):
		return DEFAULT_LOCALE
	if normalised == "zh-tw" or normalised == "zh-hk" or normalised == "zh-mo":
		return DEFAULT_LOCALE
	if normalised == "ru" or normalised.begins_with("ru-"):
		return LOCALE_RU
	if normalised == "en" or normalised.begins_with("en-"):
		return LOCALE_EN
	return DEFAULT_LOCALE


## Effective locale for the current preference. OS.get_locale() returns tags
## like `en_US`, `ru_RU`, `zh_CN`, `zh_Hans`; resolve_locale normalises them.
func _resolve() -> String:
	match _language:
		Language.RUSSIAN:
			return LOCALE_RU
		Language.ENGLISH:
			return LOCALE_EN
		Language.CHINESE:
			return LOCALE_ZH_HANS
		_:
			return resolve_locale(OS.get_locale())


func _apply(target: String, emit_signal: bool) -> void:
	var changed: bool = target != _current_locale
	_current_locale = target
	# `zh-Hans` is our canonical id; Godot standardises it to `zh_Hans`
	# internally, which is expected and must not leak into save data or APIs.
	TranslationServer.set_locale(target)
	if OS.get_name() == "Android":
		Bridge.new().set_locale(target)
	if changed and emit_signal:
		locale_changed.emit(_current_locale)


func _load_choice() -> void:
	_language = Language.SYSTEM
	var error: Error = _config.load(SAVE_PATH)
	if error != OK:
		# First launch or unreadable file: keep System. Missing config is not
		# an error worth logging; corrupted values are clamped below.
		return
	var stored: Variant = _config.get_value(
		SAVE_SECTION, SAVE_KEY, int(Language.SYSTEM)
	)
	if typeof(stored) != TYPE_INT:
		push_warning("Locale: ignoring non-integer saved language, using System")
		return
	_language = clampi(int(stored), int(Language.SYSTEM), int(Language.CHINESE))


func _save_choice() -> void:
	_config.set_value(SAVE_SECTION, SAVE_KEY, _language)
	var error: Error = _config.save(SAVE_PATH)
	if error != OK:
		push_warning("Locale: could not save %s (error %d)" % [SAVE_PATH, error])
