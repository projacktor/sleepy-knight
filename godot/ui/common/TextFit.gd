class_name TextFit
extends RefCounted
## Font-fitting helper for single-line labels that must never push their
## container wider than the screen.
##
## A Label reports its full text width as its minimum size, so one long
## translation (a Russian region name, a Chinese sentence without spaces) is
## enough to drag a whole column past the right edge of a 360 px screen. Kit
## controls that live inside constrained containers measure their label at the
## type-scale size and then step the font down until it fits the width the
## container actually gave them.

const MIN_FONT_SIZE: int = 8

## True when `text` is written without spaces between words (Simplified
## Chinese, Japanese, Korean). `AUTOWRAP_WORD_SMART` treats such a sentence as
## one unbreakable word, so these scripts need breaks between glyphs instead.
static func has_unspaced_script(text: String) -> bool:
	for index: int in range(text.length()):
		var code: int = text.unicode_at(index)
		if (code >= 0x2E80 and code <= 0x9FFF) or (code >= 0xF900 and code <= 0xFAFF) \
				or (code >= 0xFE30 and code <= 0xFE4F) or (code >= 0xFF00 and code <= 0xFFEF):
			return true
	return false

## The wrap mode that keeps every word of `text` readable: between words where
## the language has them, between glyphs where it does not.
static func wrap_mode_for(text: String) -> TextServer.AutowrapMode:
	return TextServer.AUTOWRAP_ARBITRARY if has_unspaced_script(text) \
		else TextServer.AUTOWRAP_WORD_SMART

## Width of a single line of `text` at `size`, including the variation's glyph
## spacing (the same number the Label itself lays out with), rounded up.
static func text_width(font: Font, text: String, size: int) -> float:
	if font == null or text.is_empty():
		return 0.0
	return ceilf(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x)

## Steps `label` down from `base_size` until its single-line text fits inside
## `available` pixels, never below `min_size`, and applies the result.
## `base_size` is the size the control was designed for (the one its theme
## variation or its author gave it); the caller knows it, the Label cannot
## report it back once an override is installed. Returns the applied size, so a
## caller can tell whether even the smallest size did not fit and the text is
## now being trimmed instead.
static func fit_width(label: Label, available: float, base_size: int,
		min_size: int = MIN_FONT_SIZE) -> int:
	var size: int = base_size
	var font: Font = label.get_theme_font(&"font")
	if font != null and not label.text.is_empty():
		while size > min_size and text_width(font, label.text, size) > available:
			size -= 1
	# The result is always recorded, so a label that once had to shrink grows
	# back to `base_size` when there is room for it again. Callers own their
	# designed size: PixelButton reads it from its type variation, a screen
	# passes the size it chose.
	label.add_theme_font_size_override(&"font_size", size)
	return size

## Width of the longest piece of `text` that a wrap must keep on one line: the
## longest word for languages with spaces, the widest single glyph otherwise.
static func unwrapped_width(font: Font, text: String, size: int) -> float:
	if font == null or text.is_empty():
		return 0.0
	var widest: float = 0.0
	if has_unspaced_script(text):
		for index: int in range(text.length()):
			widest = maxf(widest, text_width(font, text[index], size))
		return widest
	for word: String in text.split(" ", false):
		widest = maxf(widest, text_width(font, word, size))
	return widest
