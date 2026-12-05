extends Node
## Headless smoke test for the three-language foundation.
##
## Run from the repository root:
##   godot --headless --path godot --import
##   godot --headless --path godot res://i18n/dev/I18nCheck.tscn
##
## It proves the parts Python cannot see from outside Godot:
## * the three .po files are actually loaded by TranslationServer;
## * English msgids resolve in ru / zh-Hans, with context and plural forms;
## * a parameterised phrase survives translation and formatting;
## * the Chinese catalog really uses full-width punctuation;
## * the Locale autoload, its exact picker labels and system-tag mapping work;
## * the Pixelify + Fusion Pixel fallback stack can draw every sample glyph
##   (including ё/Ё and 简体中文) and the theme type scale is wired.
##
## Exits non-zero on the first category that fails, so CI can gate on it.

const ThemeFactory = preload("res://ui/theme/theme_factory.gd")
const LocaleScript = preload("res://state/locale.gd")

const LOCALES: PackedStringArray = ["en", "ru", "zh-Hans"]
const EXPECTED_LABELS: PackedStringArray = [
	"Как на устройстве",
	"Русский",
	"English",
	"简体中文",
]
## PLAN.md stage 2: ё/Ё for Russian, full-width CJK punctuation and a few
## hanzi to prove the fallback font is not just a Latin face.
const REQUIRED_GLYPHS: PackedStringArray = [
	"ё", "Ё", "，", "。", "！", "？", "简", "体", "中", "文",
]
const CJK_GLYPHS: PackedStringArray = ["，", "。", "！", "？", "简", "体", "中", "文"]
const CYRILLIC_GLYPHS: PackedStringArray = ["ё", "Ё"]

const TITLE_MSGID: String = "The Sleepy Knight"
const NEEDS_SLEEP_MSGID: String = "Your hero needs sleep"
const TUTORIAL_BODY_MSGID: String = (
	"Bedtime? One tap on Sleep and your hero sets off on a night adventure "
	+ "while you rest."
)
const PLURAL_ONE: String = "{count} night"
const PLURAL_OTHER: String = "{count} nights"
const DURATION_TEMPLATE: String = "{hours}h {minutes}m"

## BCP-47 / OS tags -> canonical shipped locale. Bare `zh` is Simplified
## (CLDR/Android default); Traditional tags deliberately fall to English
## because zh-Hant is out of scope and the picker still offers 简体中文.
const RESOLVE_CASES: Dictionary = {
	"ru": "ru",
	"ru_RU": "ru",
	"ru-RU": "ru",
	"en": "en",
	"en_US": "en",
	"en-GB": "en",
	"zh": "zh-Hans",
	"zh_CN": "zh-Hans",
	"zh_SG": "zh-Hans",
	"zh_Hans": "zh-Hans",
	"zh-Hans-CN": "zh-Hans",
	"zh_Hant": "en",
	"zh-Hant-TW": "en",
	"zh_TW": "en",
	"zh_HK": "en",
	"zh_MO": "en",
	"de_DE": "en",
	"fr": "en",
	"": "en",
}

var _problems: PackedStringArray = []


func _ready() -> void:
	print("I18nCheck: Godot %s" % Engine.get_version_info()["string"])
	_check_project_settings()
	_check_loaded_locales()
	_check_locale_service()
	_check_resolver()
	_check_translations()
	_check_fonts()

	print("")
	if _problems.is_empty():
		print(
			"I18nCheck: OK (%d locales, %d required glyphs)"
			% [LOCALES.size(), REQUIRED_GLYPHS.size()]
		)
		get_tree().quit(0)
	else:
		print("I18nCheck: FAILED with %d problem(s)" % _problems.size())
		for problem: String in _problems:
			printerr("  - %s" % problem)
		get_tree().quit(1)


func _problem(message: String) -> void:
	_problems.append(message)


func _check_project_settings() -> void:
	print("\n== project settings ==")
	var fallback: Variant = ProjectSettings.get_setting(
		"internationalization/locale/fallback", ""
	)
	print("  locale/fallback: %s" % str(fallback))
	if str(fallback) != "en":
		_problem("internationalization/locale/fallback must be \"en\"")

	var raw: Variant = ProjectSettings.get_setting(
		"internationalization/locale/translations", PackedStringArray()
	)
	var paths: Array = []
	if raw is PackedStringArray or raw is Array:
		for item in raw:
			paths.append(str(item))
	print("  locale/translations: %s" % str(paths))
	for expected: String in ["res://i18n/en.po", "res://i18n/ru.po", "res://i18n/zh_Hans.po"]:
		if not paths.has(expected):
			_problem("project settings do not register %s" % expected)


func _check_loaded_locales() -> void:
	print("\n== loaded catalogs ==")
	var loaded: PackedStringArray = TranslationServer.get_loaded_locales()
	print("  TranslationServer locales: %s" % ", ".join(loaded))
	for locale: String in ["en", "ru"]:
		if locale not in loaded:
			_problem("catalog for %s is not loaded" % locale)
	var has_zh: bool = false
	for locale: String in loaded:
		if locale.begins_with("zh"):
			has_zh = true
	if not has_zh:
		_problem("no Chinese catalog is loaded (expected zh_Hans)")


func _check_locale_service() -> void:
	print("\n== Locale autoload ==")
	var locale_node: Node = get_node_or_null("/root/Locale")
	if locale_node == null:
		_problem("Locale autoload is not registered at /root/Locale")
		return
	if not locale_node.has_signal("locale_changed"):
		_problem("Locale is missing the locale_changed(locale: String) signal")
	var labels: PackedStringArray = locale_node.get_language_labels()
	print("  picker labels: %s" % " / ".join(labels))
	if labels.size() != EXPECTED_LABELS.size():
		_problem(
			"Locale has %d picker labels, expected %d"
			% [labels.size(), EXPECTED_LABELS.size()]
		)
	for index: int in EXPECTED_LABELS.size():
		var got: String = locale_node.get_language_label(index)
		if got != EXPECTED_LABELS[index]:
			_problem(
				"picker label %d is %s, expected %s"
				% [index, got, EXPECTED_LABELS[index]]
			)
	var effective: String = locale_node.get_locale()
	print("  effective locale at startup: %s" % effective)
	if not LocaleScript.SUPPORTED_LOCALES.has(effective):
		_problem("effective locale %s is not one of en/ru/zh-Hans" % effective)


func _check_resolver() -> void:
	print("\n== system tag mapping ==")
	for tag: String in RESOLVE_CASES:
		var want: String = RESOLVE_CASES[tag]
		var got: String = LocaleScript.resolve_locale(tag)
		print("  %s -> %s" % [tag if not tag.is_empty() else "(empty)", got])
		if got != want:
			_problem("resolve_locale(%s) = %s, expected %s" % [tag, got, want])


func _check_translations() -> void:
	for locale: String in LOCALES:
		TranslationServer.set_locale(locale)
		print("\n== locale %s ==" % locale)
		_expect_translated(locale, TITLE_MSGID, tr(TITLE_MSGID))
		_expect_translated(locale, NEEDS_SLEEP_MSGID, tr(NEEDS_SLEEP_MSGID))
		_expect_translated(locale, "Wake up", tr("Wake up", "action"), "action")
		_expect_translated(
			locale, "Wake up", tr("Wake up", "time_field"), "time_field"
		)
		_expect_translated(locale, TUTORIAL_BODY_MSGID, tr(TUTORIAL_BODY_MSGID))
		_check_plural(locale)
		_check_duration(locale)

	# Full-width punctuation is part of the zh-Hans acceptance criteria, so
	# check the actual translated sentence rather than the catalog text.
	TranslationServer.set_locale("zh-Hans")
	var sentence: String = tr(TUTORIAL_BODY_MSGID)
	var marks: PackedStringArray = []
	for mark: String in ["，", "。", "！", "？"]:
		if sentence.contains(mark):
			marks.append(mark)
	print("\n== zh-Hans punctuation ==")
	print("  full-width marks: %s" % " ".join(marks))
	print("  sentence: %s" % sentence)
	if marks.is_empty():
		_problem("zh-Hans tutorial sentence has no full-width punctuation")


func _expect_translated(
	locale: String, msgid: String, text: String, context: String = ""
) -> void:
	var label: String = msgid if context.is_empty() else "[%s] %s" % [context, msgid]
	print("  %s -> %s" % [label, text])
	if text.is_empty():
		_problem("%s: empty translation for %s" % [locale, label])
	elif locale != "en" and text == msgid:
		_problem("%s: %s stayed English" % [locale, label])


func _check_plural(locale: String) -> void:
	var one: String = tr_n(PLURAL_ONE, PLURAL_OTHER, 1)
	var two: String = tr_n(PLURAL_ONE, PLURAL_OTHER, 2)
	var five: String = tr_n(PLURAL_ONE, PLURAL_OTHER, 5)
	print(
		"  plural 1/2/5 -> %s / %s / %s"
		% [
			one.format({"count": 1}),
			two.format({"count": 2}),
			five.format({"count": 5}),
		]
	)
	# In English the "translation" is the msgid itself; only other locales
	# falling back to the English plural indicate a missing plural entry.
	if locale != "en":
		for raw: String in [one, two, five]:
			if raw == PLURAL_OTHER:
				_problem("%s: plural lookup fell back to the English plural" % locale)
	if locale == "ru":
		# The canonical Russian set: 1 ночь / 2 ночи / 5 ночей. If the
		# formula or the form count is wrong, at least two collapse.
		if one == two or two == five or one == five:
			_problem("ru: expected three distinct plural forms, got duplicates")
		if not one.ends_with("ночь") or not two.ends_with("ночи") or not five.ends_with("ночей"):
			_problem("ru: unexpected plural forms: %s / %s / %s" % [one, two, five])
	elif locale == "zh-Hans":
		if one != two or two != five:
			_problem("zh-Hans: expected a single plural form for all counts")
	elif locale == "en":
		if one != PLURAL_ONE or two != PLURAL_OTHER or five != PLURAL_OTHER:
			_problem("en: unexpected plural forms: %s / %s / %s" % [one, two, five])


func _check_duration(locale: String) -> void:
	var template: String = tr(DURATION_TEMPLATE)
	var text: String = template.format({"hours": 7, "minutes": 30})
	print("  duration 7h30 -> %s" % text)
	if not text.contains("7") or not text.contains("30"):
		_problem("%s: duration lost its placeholders: %s" % [locale, text])
	if text.contains("{"):
		_problem("%s: unresolved placeholder left in %s" % [locale, text])
	if locale != "en" and template == DURATION_TEMPLATE:
		_problem("%s: duration template stayed English" % locale)


func _check_fonts() -> void:
	print("\n== fonts and theme ==")
	var theme: Theme = ThemeFactory.create()
	var default_font: Font = theme.default_font
	if default_font == null:
		_problem("theme has no default font")
		return
	print("  default font: %s" % default_font)
	print("  default size: %d" % theme.default_font_size)
	if theme.default_font_size != ThemeFactory.BODY_FONT_SIZE:
		_problem("theme default font size is not body 16")

	# The effective stack (Pixelify + Fusion fallbacks) must draw every
	# sample. FontFile.has_char consults fallbacks once they are assigned.
	for glyph: String in REQUIRED_GLYPHS:
		var codepoint: int = glyph.unicode_at(0)
		print("  glyph %s U+%04X: theme=%s" % [glyph, codepoint, default_font.has_char(codepoint)])
		if not default_font.has_char(codepoint):
			_problem("theme stack cannot draw %s U+%04X" % [glyph, codepoint])

	var latin: FontFile = load(ThemeFactory.FONT_LATIN_PATH) as FontFile
	var cjk: FontFile = load(ThemeFactory.FONT_CJK_PATH) as FontFile
	if latin == null:
		_problem("missing %s" % ThemeFactory.FONT_LATIN_PATH)
	else:
		print("  Pixelify fallbacks: %d" % latin.fallbacks.size())
		if latin.fallbacks.is_empty():
			_problem("Pixelify has no fallbacks; Chinese would render as tofu")
		for glyph: String in CYRILLIC_GLYPHS:
			if not latin.has_char(glyph.unicode_at(0)):
				_problem("Pixelify cannot draw %s" % glyph)
	if cjk == null:
		_problem("missing %s" % ThemeFactory.FONT_CJK_PATH)
	else:
		print("  Fusion Pixel cmap check: %s" % ", ".join(CJK_GLYPHS))
		for glyph: String in CJK_GLYPHS:
			if not cjk.has_char(glyph.unicode_at(0)):
				_problem("Fusion Pixel cannot draw %s" % glyph)

	_check_type_scale(theme)
	_check_palette(theme)


func _check_type_scale(theme: Theme) -> void:
	print(
		"  type scale: title %d/%d, body %d/%d, label %d/%d"
		% [
			ThemeFactory.TITLE_FONT_SIZE,
			ThemeFactory.TITLE_LINE_HEIGHT,
			ThemeFactory.BODY_FONT_SIZE,
			ThemeFactory.BODY_LINE_HEIGHT,
			ThemeFactory.LABEL_FONT_SIZE,
			ThemeFactory.LABEL_LINE_HEIGHT,
		]
	)
	_expect_scale(
		theme,
		ThemeFactory.TITLE_TEXT,
		ThemeFactory.TITLE_FONT_SIZE,
		ThemeFactory.TITLE_LINE_HEIGHT - ThemeFactory.TITLE_FONT_SIZE,
	)
	_expect_scale(
		theme,
		ThemeFactory.BODY_TEXT,
		ThemeFactory.BODY_FONT_SIZE,
		ThemeFactory.BODY_LINE_HEIGHT - ThemeFactory.BODY_FONT_SIZE,
	)
	_expect_scale(
		theme,
		ThemeFactory.LABEL_TEXT,
		ThemeFactory.LABEL_FONT_SIZE,
		ThemeFactory.LABEL_LINE_HEIGHT - ThemeFactory.LABEL_FONT_SIZE,
	)
	# theme.ts gives title and label letterSpacing: 1; their font must be a
	# FontVariation with spacing_glyph set.
	for variation: StringName in [ThemeFactory.TITLE_TEXT, ThemeFactory.LABEL_TEXT]:
		var font: Font = theme.get_font("font", variation)
		if not (font is FontVariation):
			_problem("%s font is not a FontVariation; letter spacing lost" % variation)
		elif (font as FontVariation).spacing_glyph != 1:
			_problem("%s letter spacing is not 1" % variation)


func _expect_scale(
	theme: Theme, variation: StringName, size: int, line_extra: int
) -> void:
	var got_size: int = theme.get_font_size("font_size", variation)
	var got_spacing: int = theme.get_constant("line_spacing", variation)
	if got_size != size:
		_problem("%s font size is %d, expected %d" % [variation, got_size, size])
	if got_spacing != line_extra:
		_problem(
			"%s line_spacing is %d, expected %d extra px"
			% [variation, got_spacing, line_extra]
		)


func _check_palette(theme: Theme) -> void:
	var bg: Color = theme.get_color("bg", "Palette")
	print("  palette entries: %d, bg=%s" % [ThemeFactory.PALETTE.size(), bg.to_html(false)])
	for name: String in ThemeFactory.PALETTE:
		var want: Color = ThemeFactory.PALETTE[name] as Color
		var got: Color = theme.get_color(StringName(name), "Palette")
		if got != want:
			_problem("palette %s is %s, expected %s" % [name, got, want])
	var pad: int = theme.get_constant("screen_pad", "Metrics")
	if pad != ThemeFactory.SCREEN_PAD:
		_problem("screen_pad metric is %d, expected %d" % [pad, ThemeFactory.SCREEN_PAD])
