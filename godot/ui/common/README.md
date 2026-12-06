# Shared tavern UI kit

Reusable Godot ports of the React Native `src/ui/*` controls (PLAN.md stage 4).
Screens instantiate the `.tscn` files in this folder instead of redrawing the
cozy-tavern chrome. Every control applies the shared `PixelTheme` through
`KitTheme` in `_ready`, so a control also looks correct when it is used
standalone in a dev script.

```gdscript
var panel: PixelPanel = preload("res://ui/common/PixelPanel.tscn").instantiate()
panel.variant = "wood"
panel.show_rivets = true
add_child(panel)
panel.get_content_box().add_child(my_content)
```

## Conventions

- All geometry is snapped to whole pixels; the nearest-neighbour filter is
  already the project default.
- Localization is explicit. `translation_key` values are English msgids from
  `godot/i18n/*.po` and refresh on `Locale.locale_changed`. Kit-owned labels
  have Godot's automatic Label translation disabled, so `label_text` /
  `title_text` render literally — pass `tr("...")` if a caller-supplied string
  should localize. `ArtifactsMeta` translates its own catalog strings.
- Controls are typed GDScript; exported properties can also be set from a
  screen's `_ready()`.

## KitTheme

`KitTheme.get_shared()` returns one cached `PixelTheme.create()` Theme.
`KitTheme.apply(control)` assigns it. The kit controls call this themselves;
use it for labels or containers you add around them.

---

## PixelPanel (`PixelPanel.tscn`)

`PanelContainer` that draws its own whole-pixel frame; put content into
`get_content_box()` (already inset past the border, bevel and 12 px padding).

| Export | Type | Default | Meaning |
| --- | --- | --- | --- |
| `variant` | `String` | `"default"` | `default`, `wood`, `parchment` or `inset` |
| `show_rivets` | `bool` | `false` | four 5×5 `#d9a24a` corner rivets, inset 4 px |

Method: `get_content_box() -> VBoxContainer`.

Variants: `default` = `#3a2a1c` fill with `#5c4328` bevel; `wood` = dark
`#33200f` wood with a 2 px `#1c110a` edge; `parchment` = `#e9d6ac` paper;
`inset` = sunken `#2c2016` well (used under lists and wheels).

## PixelButton (`PixelButton.tscn`)

Custom-drawn riveted button with a bevelled body. It sinks 2 px while held by
offsetting the frame and label inside a clipped Control, so containers never
relayout on a tap.

| Export | Type | Default | Meaning |
| --- | --- | --- | --- |
| `label_text` | `String` | `""` | visible text when no translation key is set |
| `translation_key` | `String` | `""` | English msgid; live-refreshes on locale change |
| `tone` | `String` | `"tavern"` | `tavern`, `gold` or `wood` |
| `danger` | `bool` | `false` | red ink (meaningful on `wood`) |
| `compact` | `bool` | `false` | 10/6 px padding and the 12 px label size |
| `wrap_label` | `bool` | `false` | wrap the caption inside the width the container gives, instead of asking for the whole line |
| `label_lines` | `int` | `1` | caption lines the button always has room for |
| `disabled` | `bool` | `false` | 50 % modulate, ignores presses |

Signal: `pressed`.
Methods: `is_pressed() -> bool` (held, before release), `set_label(text)`
(clears `translation_key`).

**Width.** By default the button asks for exactly the width of its caption
plus its padding, so rows of buttons keep their natural size. A button with
the `SIZE_EXPAND` or `SIZE_EXPAND_FILL` flag hands the width to its container
and adapts instead: the caption steps down from the type-scale size to
`TextFit.MIN_FONT_SIZE` and is trimmed with an ellipsis only when even that
cannot fit, so a long translation never widens a column past the edge of the
screen. With `wrap_label` the caption breaks onto another line (between words,
or between glyphs for Chinese) and the button grows in height to keep every
line visible; `label_lines` reserves a fixed number of lines so a grid keeps
one row height.

**Held state and scrolling.** When a `TouchScroll` starts a drag under a held
button it sends `NOTIFICATION_SCROLL_BEGIN`: the button rises at once and
ignores the release that follows, so scrolling a list never clicks a button in
it.

## ScreenTitle (`ScreenTitle.tscn`)

`VBoxContainer` with a gold title (TITLE_TEXT) flanked by two 12 px brass
diamond ornaments, plus an optional dim subtitle (LABEL_TEXT).

| Export | Type | Default | Meaning |
| --- | --- | --- | --- |
| `title_text` | `String` | `""` | literal title |
| `translation_key` | `String` | `""` | msgid; wins over `title_text` |
| `subtitle_text` | `String` | `""` | literal subtitle |
| `subtitle_key` | `String` | `""` | msgid; wins over `subtitle_text` |
| `title_size` | `int` | `22` | title font size (`PixelTheme.TITLE_FONT_SIZE`) |

The subtitle hides itself when empty. Both labels refresh live through
`Locale.locale_changed`.

In a row that sizes the title (`SIZE_EXPAND` or `SIZE_EXPAND_FILL`), the
caption yields to its neighbours: it steps down from `title_size` to 14 px and
is trimmed only beyond that, so a long heading never widens a header past the
edge of the screen. A title placed by hand keeps its natural width.

## TouchScroll (`TouchScroll.gd`)

Scroll container for phones. Create it from code in place of
`ScrollContainer.new()`; there is nothing to lay out in a scene.

- No scrollbars: horizontal scrolling is disabled and the vertical bar is set
  to `SCROLL_MODE_SHOW_NEVER`, so the content gets the whole width of the
  container while wheel, code and drag scrolling still work.
- A finger drag scrolls the content from wherever it starts — on a button, a
  text field or a bare panel — and the control under the finger is not
  clicked. A tap (less than 12 px of travel) still presses, toggles and
  focuses.
- Every event order a device can deliver is understood: a mouse with touch
  emulation on or off, a touch screen with mouse emulation on or off.
- A short flick keeps the list coasting; a new touch stops it at once.
- `follow_focus` is on, and a focused field is scrolled into view again after
  the window changes size (the soft keyboard).

The engine's own `scroll_started` / `scroll_ended` signals bracket a drag and
the flick that follows it.

| Member | Meaning |
| --- | --- |
| `DRAG_DEADZONE` | 12 px of finger travel that turn a tap into a drag (also set as `scroll_deadzone`) |
| `DRAG_OWNER_GROUP` | group for children that handle a vertical drag themselves |
| `own_drag(control)` | add a child to that group (`WheelPicker` does this for itself) |
| `is_drag_scrolling() -> bool` | a finger or the mouse is dragging the content |
| `is_flinging() -> bool` | a released flick is still coasting |

How it works: pointer events are watched in `_input`, before the GUI sees
them. The press is passed on so the control under the finger reacts normally.
Once the finger has travelled past the deadzone the drag is taken over: the
motion is consumed (no text selection, no drag and drop, and nothing left for
the engine's own drag scrolling to move a second time) and
`NOTIFICATION_SCROLL_BEGIN` is propagated — the same notification the engine
sends — which makes a held `BaseButton` drop its press. The release is still
passed on, so the button rises, but it never emits `pressed`.

## TextFit (`TextFit.gd`)

Static helpers for single-line labels that must never push their container
wider than the screen.

| Function | Meaning |
| --- | --- |
| `fit_width(label, available, base_size, min_size = 8) -> int` | step `label` down from `base_size` until its text fits `available` px; applies and returns the size |
| `text_width(font, text, size) -> float` | width of one line, including glyph spacing |
| `unwrapped_width(font, text, size) -> float` | longest word, or the widest single glyph for a script without spaces |
| `wrap_mode_for(text) -> AutowrapMode` | `AUTOWRAP_WORD_SMART`, or `AUTOWRAP_ARBITRARY` for Chinese, Japanese and Korean |
| `has_unspaced_script(text) -> bool` | whether the text is written without spaces between words |

A Label reports its full text width as its minimum size, so one long
translation is enough to drag a column past the right edge of a 360 px screen.
Kit controls that live in constrained containers measure their label at the
type-scale size and fit it to the width they were given: `PixelButton`,
`SettingsPlank`, and a `ScreenTitle` that a row sizes for it.

## HeartRow (`HeartRow.tscn`)

`HBoxContainer` of nearest-neighbour heart icons: `max_hp` slots with the first
`hp` full (`heart_full.png`, the rest `heart_empty.png`), centred with an 8 px
gap.

| Export | Type | Default | Meaning |
| --- | --- | --- | --- |
| `hp` | `int` | `7` | full hearts, clamped to `0..max_hp` |
| `max_hp` | `int` | `7` | number of icons |
| `icon_size` | `int` | `22` | square icon size in px |

## StatChip (`StatChip.tscn`)

Rounded stat pill: a dim 12 px label and a coloured value with 12/8 px padding.

| Export | Type | Default | Meaning |
| --- | --- | --- | --- |
| `label_text` | `String` | `"LV"` | dim caption |
| `value_text` | `String` | `"1"` | bright value |
| `tone` | `String` | `"gold"` | value colour: `gold`, `leaf` or `text` |

Methods: `set_value(value: Variant)` (stringifies), `get_tone_color() -> Color`.

## PixelBar (`PixelBar.tscn`)

Framed progress bar: 2 px `#2b1e12` outline, inset track, `fill_color` fill
with a 1 px light top and dark bottom edge. Fill width is rounded to a whole
pixel.

| Export | Type | Default | Meaning |
| --- | --- | --- | --- |
| `value` | `float` | `0.0` | filled amount |
| `max_value` | `float` | `7.0` | scale end |
| `fill_color` | `Color` | `PixelTheme.COLOR_LEAF` | fill colour |
| `bar_height` | `int` | `14` | bar height in px |

Methods: `set_progress(value, max)` (sets both), `get_ratio() -> float`
(clamped 0..1; 0 when `max_value <= 0`).

## WheelPicker (`WheelPicker.tscn`)

Three visible 40 px rows (120 px tall). The centre row is the selected value;
the neighbours peek in. Mouse wheel and clicks on the top/bottom row step
±1; a mouse or touch drag moves the strip continuously and snaps to the
nearest row on release. The centre row is gold, the others dim tan.

The wheel owns a vertical drag that starts on it: inside a `TouchScroll` the
list stays put while the wheel turns (see `TouchScroll.DRAG_OWNER_GROUP`).

Signal: `value_changed(new_value: int)` — only when the snapped value changes.

| Method | Meaning |
| --- | --- |
| `setup(values: PackedInt32Array, selected_value: int, formatter: Callable = Callable())` | fill the wheel; an unknown selected value selects row 0; an invalid formatter uses `format_minutes` |
| `set_value(value: int)` | move to a value without emitting |
| `get_value() -> int` | centre value (0 when empty) |
| `get_values() -> PackedInt32Array` | copy of the value list |
| `get_selected_index() -> int` | centre row index |
| `WheelPicker.format_minutes(minutes: int) -> String` | night-line minutes → 24-hour `HH:MM` |

`format_minutes` follows `SleepTime`: minutes are counted from noon
(12:00 = 0, 21:00 = 540, 00:00 = 720, 07:00 = 1140), so
`format_minutes(690)` is `23:30`.

```gdscript
var values := PackedInt32Array()
for minute: int in range(540, 721, 15):
    values.append(minute)
wheel.setup(values, 630)
wheel.value_changed.connect(func(value: int) -> void: print(value))
```

## DayNightBackground (`DayNightBackground.tscn`)

Full-bleed animated scene: 16-band pixel sky gradient, twinkling stars,
sun/moon with the RN six-frame pulse, four drifting cloud sprites, two stepped
sine hills (10 px columns) and a scrolling grass band. The node ignores the
mouse.

| Export | Type | Default | Meaning |
| --- | --- | --- | --- |
| `phase` | `String` | `"day"` | `morning`, `day`, `evening` or `night` |
| `follow_clock` | `bool` | `false` | pick `phase` from the device clock once at ready |
| `traveling` | `bool` | `false` | scroll the grass in 4 px steps at 12 fps |

Methods: `refresh_phase()` re-reads the device clock.
Static: `DayNightBackground.get_day_phase(hour: int = -1) -> StringName`.
`hour` is 0–23; `-1` reads the device clock.

Cutoffs follow the React source's documented comment: morning 06–10, day
11–16, evening 17–21, night otherwise. Note: `src/ui/timeOfDay.ts` says the
same in its comment, but its `if (h < 17) return 'day'` branch actually reports
`day` for 00:00–05:59; this port follows the documented night cutoffs.

## HeroSprite (`HeroSprite.tscn`)

Centred `AnimatedSprite2D` over one of the nine generated 256×256 strips.
Idle is the 2-frame front strip; `walking` uses the 6-frame side walk cycle,
mirrored horizontally to face the travel direction. The frame position is
snapped to whole pixels.

| Export | Type | Default | Meaning |
| --- | --- | --- | --- |
| `hero_type` | `String` | `"knight"` | `monk`, `ranger`, `druid`, `rogue`, `knight`, `paladin`, `ninja`, `mage`, `warlock` |
| `walking` | `bool` | `false` | use `hero_<type>_walk.tres` when it exists |
| `target_size` | `float` | `96.0` | rendered height/width in px |

Method: `get_animated_sprite() -> AnimatedSprite2D`.

## ArtifactsMeta (`artifacts_meta.gd`)

Static UI-safe metadata for all 9 artifacts and 6 cosmetics, ported from
`src/ui/artifactsMeta.ts` and `src/screens/bagMeta.ts`. Ids are `StringName`s;
screens own the arrays (this class never reads GameState).

Constants: `ARTIFACT_IDS`, `COSMETIC_IDS`, `ARTIFACT_META`, `COSMETIC_META`,
`ARTIFACT_DESCRIPTIONS`.

| Method | Meaning |
| --- | --- |
| `item_meta(id) -> Dictionary` | metadata (`id`, `name`, `kind`, `slot`, `section`), `{}` if unknown |
| `display_name(id) -> String` | localized catalog name; humanized id for unknowns |
| `description(id) -> String` | localized artifact description; `""` for cosmetics/unknown |
| `icon_path(id) -> String` | `res://assets/icons/...` or `""` when no art exists |
| `can_equip_in_slot(id, slot) -> bool` | true only for equipment in its declared slot |
| `is_in_section(id, section) -> bool` | `armor`, `utilities` or `charm` filter |
| `count_items(ids: Array) -> Dictionary[StringName, int]` | id → count |
| `count_item(ids: Array, id) -> int` | copies of one id |

`cosmetic_ember` and `cosmetic_gold` have no generated icon, so `icon_path`
returns `""` for them; all nine artifacts and the other four cosmetics resolve.
Names and descriptions are the exact English msgids already present in
`godot/i18n/*.po`, translated through `TranslationServer`.

```gdscript
if ArtifactsMeta.can_equip_in_slot(&"warm_blanket", slot):
    label.text = ArtifactsMeta.display_name(&"warm_blanket")
icon.texture = load(ArtifactsMeta.icon_path(id)) if not ArtifactsMeta.icon_path(id).is_empty() else null
```

## DemoPanel (`DemoPanel.tscn`)

Booth overlay, mounted once per screen or HUD layer. It is a full-rect,
mouse-ignoring Control with a bottom-centre panel 24 px above the bottom edge;
the panel itself blocks clicks. It stays hidden unless `/root/GameState` exists
and `GameState.state.game.demoMode` is true, and listens to `GameState.changed`
so toggling demo mode shows/hides it live.

Buttons (compact `PixelButton`s):

| Button | Action |
| --- | --- |
| `PERFECT` | `GameState.run_demo_night("perfect")`, then `Routes.MORNING` (or `DEATH` if HP reached 0) |
| `BAD` | `GameState.run_demo_night("bad")`, then `Routes.MORNING` (or `DEATH` if HP reached 0) |
| `DEATH` | `GameState.run_demo_night("death")`, then `Routes.DEATH` |
| `RESET` | `GameState.reset_demo()`, then `Routes.START_HOME` with `replace=true` |

The panel caption uses `PixelTheme.COLOR_HEART_FULL`. Routing goes through the
`SceneRouter` autoload; a not-yet-ported scene logs the router's normal error
and stays put.

## Verification

```sh
~/.local/bin/godot --headless --path godot --import   # once per worktree
~/.local/bin/godot --headless --path godot --script res://scenes/dev/ui_kit_smoke.gd
```

The smoke harness builds a showcase with every control, switches it through
`en`, `ru` and `zh-Hans` (asserting live label refresh), drives wheel steps,
clicks and drags, checks all 18 hero strips, verifies `ArtifactsMeta` and the
day-phase cutoffs, and toggles demo mode to prove `DemoPanel` visibility. It
prints `ui_kit_smoke: PASS (n checks)` and exits 0.

For visual proof, run it on a virtual X display with the `capture` argument
(full recipe in `godot/scenes/dev/README.md`):

```sh
DISPLAY=:98 LIBGL_ALWAYS_SOFTWARE=1 ~/.local/bin/godot --path godot \
  --resolution 360x640 --fixed-fps 60 --script res://scenes/dev/ui_kit_smoke.gd \
  -- capture "$HOME/.cache/opencode-scratch/ui_kit_preview"
```

It writes `showcase_en.png`, `showcase_ru.png` and `showcase_zh_Hans.png` to
that cache directory and fails the run if a screenshot is blank. The PNGs are
throw-away proof artifacts and are not committed.

`scenes/dev/ui_bounds_smoke.gd` (recipe in `scenes/dev/README.md`) adds the
phone guarantees on top: on every screen, in the three locales and at
360x640 and 360x800, no control leaves the screen, no scroll container shows
a scrollbar, and a `TouchScroll` drag scrolls without clicking what is under
the finger.
