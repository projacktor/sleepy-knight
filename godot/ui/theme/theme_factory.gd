class_name PixelTheme
extends RefCounted
## Theme factory for the Godot port.
##
## PLAN.md stage 2 and DESIGN.md require a pixel Latin/Cyrillic face with a
## real Simplified-Chinese fallback, the three-step type scale from
## `src/ui/theme.ts` (title 22/30, body 16/20, label 12/16) and the "cozy
## tavern" palette. Scenes call `PixelTheme.create()` once at their root
## Control and reference the named palette entries / type variations below.
##
## Why a factory instead of a checked-in .tres: font resource references and
## fallback chains are much easier to review and test in typed GDScript, and
## I18nCheck reuses `create()` to assert the fallback is actually wired.

## v3 700 Bold, copied from the RN app's node_modules (see ui/fonts/README.md).
const FONT_LATIN_PATH: String = "res://ui/fonts/PixelifySans_700Bold.ttf"
## Fusion Pixel 12px, GB2312 level 1 = 3755/3755. Supplies the CJK glyphs and
## the uppercase Cyrillic О/П that Pixelify Sans v3 is missing.
const FONT_CJK_PATH: String = "res://ui/fonts/fusion-pixel-12px-proportional-zh_hans.ttf"

const TITLE_FONT_SIZE: int = 22
const TITLE_LINE_HEIGHT: int = 30
const BODY_FONT_SIZE: int = 16
const BODY_LINE_HEIGHT: int = 20
const LABEL_FONT_SIZE: int = 12
const LABEL_LINE_HEIGHT: int = 16

## theme.ts letterSpacing: 1 for title and label, absent (0) for body.
const TITLE_LETTER_SPACING: int = 1
const LABEL_LETTER_SPACING: int = 1

## Type variations set on Label-derived controls via `theme_type_variation`.
## Example: title_label.theme_type_variation = PixelTheme.TITLE_TEXT.
const TITLE_TEXT: StringName = &"TitleText"
const BODY_TEXT: StringName = &"BodyText"
const LABEL_TEXT: StringName = &"LabelText"

## theme.ts metrics, same names in snake_case as theme names on the
## "Metrics" theme type: theme.get_constant("screen_pad", "Metrics").
const BORDER_WIDTH: int = 1
const BORDER_RADIUS: int = 4
const SCREEN_PAD: int = 16
const SPACING_UNIT: int = 4

# Colours copied 1:1 from src/ui/theme.ts (never translate or recolour by
# locale). Kept as named constants so scenes can also use them directly.
const COLOR_BG: Color = Color("221812")
const COLOR_PANEL: Color = Color("3a2a1c")
const COLOR_INSET: Color = Color("2c2016")
const COLOR_OUTLINE: Color = Color("2b1e12")
const COLOR_BEVEL_LIGHT: Color = Color("5c4328")
const COLOR_TEXT: Color = Color("f5e6c8")
const COLOR_TEXT_DIM: Color = Color("c2a176")
const COLOR_GOLD: Color = Color("eab54d")
const COLOR_LEAF: Color = Color("8fc46a")
const COLOR_HEART_FULL: Color = Color("ef6a5e")
const COLOR_HEART_FULL_EDGE: Color = Color("ff9d8a")
const COLOR_HEART_EMPTY: Color = Color("4a3327")
const COLOR_PIXEL_GOLD: Color = Color("eab54d")
const COLOR_PIXEL_GRAY: Color = Color("a89b8c")
const COLOR_PIXEL_BLACK: Color = Color("1c1410")
const COLOR_RARE_BLUE: Color = Color("57a8e8")
const COLOR_EPIC_VIOLET: Color = Color("a179e6")

## Palette theme type. Keys keep the camelCase spelling from theme.ts so the
## mapping is grep-able: `theme.get_color("bevelLight", "Palette")`.
const PALETTE: Dictionary = {
	"bg": COLOR_BG,
	"panel": COLOR_PANEL,
	"inset": COLOR_INSET,
	"outline": COLOR_OUTLINE,
	"bevelLight": COLOR_BEVEL_LIGHT,
	"text": COLOR_TEXT,
	"textDim": COLOR_TEXT_DIM,
	"gold": COLOR_GOLD,
	"leaf": COLOR_LEAF,
	"heartFull": COLOR_HEART_FULL,
	"heartFullEdge": COLOR_HEART_FULL_EDGE,
	"heartEmpty": COLOR_HEART_EMPTY,
	"pixelGold": COLOR_PIXEL_GOLD,
	"pixelGray": COLOR_PIXEL_GRAY,
	"pixelBlack": COLOR_PIXEL_BLACK,
	"rareBlue": COLOR_RARE_BLUE,
	"epicViolet": COLOR_EPIC_VIOLET,
}


## Build a fresh Theme. Resources are cached by Godot, so repeated calls are
## cheap; callers may cache the returned Theme on their root Control.
static func create() -> Theme:
	var theme: Theme = Theme.new()
	_apply_palette(theme)
	_apply_metrics(theme)

	var latin: FontFile = _load_font(FONT_LATIN_PATH)
	var cjk: FontFile = _load_font(FONT_CJK_PATH)
	if latin == null or cjk == null:
		push_error(
			"PixelTheme: font files are missing; run the Godot import and "
			+ "check ui/fonts/README.md"
		)
		# Return the palette-only theme rather than crashing a screen; the
		# engine's built-in font still renders Latin, just not CJK.
		return theme

	# Per-glyph fallback: Pixelify draws everything it has, Fusion Pixel
	# supplies the rest (Chinese, full-width punctuation, О/П). Do not use a
	# separate Label font per locale; that would break mixed text.
	var fallbacks: Array[Font] = [cjk]
	latin.fallbacks = fallbacks
	theme.default_font = latin
	theme.default_font_size = BODY_FONT_SIZE

	_add_text_variation(
		theme, TITLE_TEXT, latin, fallbacks,
		TITLE_FONT_SIZE, TITLE_LINE_HEIGHT, TITLE_LETTER_SPACING
	)
	_add_text_variation(
		theme, BODY_TEXT, latin, fallbacks,
		BODY_FONT_SIZE, BODY_LINE_HEIGHT, 0
	)
	_add_text_variation(
		theme, LABEL_TEXT, latin, fallbacks,
		LABEL_FONT_SIZE, LABEL_LINE_HEIGHT, LABEL_LETTER_SPACING
	)
	return theme


## Convenience for screens that own a root Control.
static func apply_to(control: Control) -> void:
	control.theme = create()


## Look up a palette colour without hard-coding the theme type name.
static func palette_color(name: String) -> Color:
	if PALETTE.has(name):
		return PALETTE[name] as Color
	push_warning("PixelTheme.palette_color: unknown colour %s" % name)
	return COLOR_TEXT


static func _apply_palette(theme: Theme) -> void:
	for name: String in PALETTE.keys():
		theme.set_color(StringName(name), &"Palette", PALETTE[name] as Color)


static func _apply_metrics(theme: Theme) -> void:
	theme.set_constant(&"border_width", &"Metrics", BORDER_WIDTH)
	theme.set_constant(&"border_radius", &"Metrics", BORDER_RADIUS)
	theme.set_constant(&"screen_pad", &"Metrics", SCREEN_PAD)
	theme.set_constant(&"spacing_unit", &"Metrics", SPACING_UNIT)


static func _add_text_variation(
	theme: Theme,
	variation: StringName,
	base_font: Font,
	fallbacks: Array[Font],
	font_size: int,
	line_height: int,
	letter_spacing: int
) -> void:
	# All three steps are Label-derived so a Label only has to set
	# theme_type_variation; Buttons can use the same variations too.
	theme.set_type_variation(variation, &"Label")
	var font: Font = base_font
	if letter_spacing != 0:
		var spaced: FontVariation = FontVariation.new()
		spaced.base_font = base_font
		spaced.spacing_glyph = letter_spacing
		# Set fallbacks explicitly: FontVariation sits between the theme and
		# the base FontFile, and we do not want to rely on inheritance for a
		# glyph fallback that CJK depends on.
		spaced.fallbacks = fallbacks
		font = spaced
	theme.set_font(&"font", variation, font)
	theme.set_font_size(&"font_size", variation, font_size)
	# Godot's Label line_spacing is extra pixels between lines, not the
	# absolute line height from theme.ts.
	theme.set_constant(&"line_spacing", variation, maxi(line_height - font_size, 0))


static func _load_font(path: String) -> FontFile:
	var resource: Resource = load(path)
	if resource is FontFile:
		return resource as FontFile
	push_error("PixelTheme: expected a FontFile at %s" % path)
	return null
