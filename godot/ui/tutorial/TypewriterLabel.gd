class_name TypewriterLabel
extends Label
## Speech text that types itself in, like the RN typewriter in
## src/ui/useTypewriter.ts (2 characters every 66 ms there ≈ 30 chars/sec;
## `chars_per_second` configures the speed here). Luma talks while the text
## is revealing — LumaTutorial.gd pairs the reveal with her talk loop.
##
## The label word-wraps inside the parchment and shrinks its font until the
## full message fits, so long Russian lines and Chinese text without spaces
## stay inside the box (the RN app does the same with fitParagraph in
## src/ui/lumaTavernLayout.ts).

signal reveal_finished

@export var chars_per_second: float = 30.0
@export var max_font_size: int = 38
@export var min_font_size: int = 22

var _full_text := ""
var _revealed := 0
var _accumulator := 0.0


func _ready() -> void:
	autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	set_process(false)


## Fit `message` into the label's rect and start the typewriter reveal.
func show_message(message: String) -> void:
	_full_text = message
	_revealed = 0
	_accumulator = 0.0
	text = message
	_fit_font()
	text = ""
	set_process(true)


## Jump to the full text (e.g. when the player presses Next mid-sentence).
func finish_reveal() -> void:
	if not is_revealing():
		return
	_revealed = _full_text.length()
	text = _full_text
	set_process(false)
	reveal_finished.emit()


func is_revealing() -> bool:
	return _revealed < _full_text.length()


## The whole message being shown, regardless of reveal progress.
func full_text() -> String:
	return _full_text


func _process(delta: float) -> void:
	if not is_revealing():
		set_process(false)
		return
	_accumulator += delta * chars_per_second
	var add := int(_accumulator)
	if add <= 0:
		return
	_accumulator -= add
	_revealed = mini(_revealed + add, _full_text.length())
	text = _full_text.substr(0, _revealed)
	if not is_revealing():
		set_process(false)
		reveal_finished.emit()


func _fit_font() -> void:
	# Step the font down until the wrapped text fits the box height; fall back
	# to the floor for messages too long to ever fit (they wrap to the edges).
	# The wrap is measured with the font's own line breaker (the same one the
	# Label wraps with), because Label exposes no post-wrap height.
	var font := get_theme_font(&"font")
	for font_size in range(max_font_size, min_font_size - 1, -2):
		add_theme_font_size_override(&"font_size", font_size)
		var wrapped := font.get_multiline_string_size(_full_text, HORIZONTAL_ALIGNMENT_LEFT, size.x, font_size)
		if wrapped.y <= size.y:
			return
