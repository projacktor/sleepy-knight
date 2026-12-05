class_name KitTheme
extends RefCounted
## Shared PixelTheme instance for the `ui/common` kit.
##
## Building a Theme per control would create a new font-variation chain for
## every button on a screen. Godot caches the underlying font resources, but a
## single shared Theme keeps the kit cheap and guarantees every standalone
## control (dev tests, previews) renders with the Pixelify + Fusion Pixel
## fallback even when it is not under a Screen that owns a theme.

static var _shared: Theme = null


## Cached PixelTheme instance. Safe to call from any control's _ready().
static func get_shared() -> Theme:
	if _shared == null:
		_shared = PixelTheme.create()
	return _shared


## Assign the shared theme to a kit root control.
static func apply(control: Control) -> void:
	control.theme = get_shared()
