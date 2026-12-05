# i18n — English, Russian, Simplified Chinese

PLAN.md stage 2. The game ships three locales; the canonical ids are `en`,
`ru`, `zh-Hans` on every side (Godot, Android, Go). Traditional Chinese is
out of scope (AGENTS.md), and bare `zh` is treated as Simplified (see
`godot/state/locale.gd` for the full system-tag mapping).

| File | Purpose |
|---|---|
| `en.po` | English catalog. `msgid` is the English source string; `msgstr` repeats it. |
| `ru.po` | Russian, three plural forms (1 ночь / 2 ночи / 5 ночей). |
| `zh_Hans.po` | Draft Simplified Chinese, one plural form. Needs native-speaker proofreading before release. |
| `extract_strings.py` | Derives msgids from the React Native sources, appends missing entries, never edits existing ones. |
| `check_catalogs.py` | CI gate: completeness, empty msgstr, placeholders, plural counts/formulas, parse errors. |
| `po_utils.py` | Minimal stdlib PO reader/writer shared by both scripts. |
| `dev/I18nCheck.tscn` / `.gd` | Headless Godot smoke test for loading, contexts, plurals, punctuation, fonts and the Locale service. |

Godot loads the `.po` files directly (project setting
`internationalization/locale/translations`); there is no generated
`.translation` resource to commit. `.godot/` stays untracked.

## Locale ids and the Locale autoload

`godot/state/locale.gd` is registered as the `Locale` autoload. It persists
the user's picker choice in `user://locale.cfg` and applies the effective
locale with `TranslationServer.set_locale()`.

```gdscript
Locale.set_language(Locale.Language.CHINESE)  # persists + applies
Locale.get_locale()                            # "zh-Hans"
```

Picker labels are exactly `Как на устройстве` / `Русский` / `English` /
`简体中文`, in that order, and are intentionally not translated — a user must
be able to find their own language from any current locale.

System mapping (`Locale.resolve_locale`, pure and unit-tested by I18nCheck):

| OS tag | Effective locale |
|---|---|
| `ru`, `ru-RU`, `ru_*` | `ru` |
| `en`, `en-US`, `en_*` | `en` |
| `zh`, `zh-CN`, `zh-SG`, `zh-Hans`, `zh-Hans-*` | `zh-Hans` |
| `zh-Hant`, `zh-TW`, `zh-HK`, `zh-MO` | `en` (Traditional is out of scope; the picker still offers 简体中文) |
| anything else, empty | `en` |

## How screens use translations

Every user-facing string is looked up by its **English msgid**, never by a
key. Example:

```gdscript
var title: String = tr("The Sleepy Knight")
var button: String = tr("Wake up", "action")          # context matters
var nights: String = tr_n("{count} night", "{count} nights", count)
var line: String = tr("{hours}h {minutes}m").format({"hours": 7, "minutes": 30})
```

Rules that come from PLAN.md stage 2:

* Translate whole phrases. Never build a sentence by concatenating
  translated words; add a parameterised msgid instead (`{bed} - {wake}`,
  `Round {round} of {total}`).
* `String.format()` placeholders use `{name}` and must be identical in
  msgid and every msgstr. `check_catalogs.py` enforces this.
* Item ids, save keys, API values and enum values are **not** translated.
  Only display names (e.g. the artifact/cosmetic `name` field) are msgids.
* `msgctxt` is used only when the same English word needs different
  translations by context. The current example is `Wake up`:
  `[action]` → `Проснуться`, `[time_field]` → `Подъём`.
* Native notification/widget copy is stage 6 and lives in Android
  resources, not in these catalogs.

### Re-translating open screens

Screens built after startup must refresh when the user changes the language.
Connect once and rebuild the visible strings:

```gdscript
func _ready() -> void:
    Locale.locale_changed.connect(_on_locale_changed)
    _refresh_text()

func _on_locale_changed(_locale: String) -> void:
    _refresh_text()
```

`locale_changed` fires only when the **effective** locale changes (for
example switching from System to English while the OS is already English
does not fire). The signal carries the new canonical id.

## Catalogs: sources and coverage

`extract_strings.py` reads:

* `src/ui/strings.ts` — the main key/value table (190 keys);
* `src/ui/stringsExtra.ts` — the extra table (97 keys);
* `src/ui/artifactsMeta.ts` — artifact/cosmetic display names (ids stay
  untranslated);
* `EXTRA_CODE_STRINGS` — copy found in screens that strings.ts does not own
  (onboarding, chest caption);
* `DYNAMIC_STRINGS` — template literals rewritten as whole parameterised
  sentences, plus the plural template `{count} night`.

The extractor reports `Source keys parsed` (keys, so duplicate English
strings count more than once) and `Unique catalog entries` (unique
`(msgctxt, msgid)`). At the time of writing: **331 source keys → 321 catalog
entries**, complete in all three languages.

Translator comments above every entry name the source key, screen, context
and source file:line, so a translator can find the UI without reading code.
`en.po` duplicates the msgid in `msgstr` so a missing Russian/Chinese
translation cannot silently fall back to an empty string.

## Running the tooling

From the repository root:

```sh
# Add msgids that are missing from the catalogs (never overwrites anything).
python3 godot/i18n/extract_strings.py --dry-run   # report only
python3 godot/i18n/extract_strings.py             # append empty entries

# Validate all three catalogs. Exit code 1 on any problem.
python3 godot/i18n/check_catalogs.py
```

The checker fails when a msgid is missing from any catalog, a `msgstr` is
empty, a `{placeholder}` differs from the msgid, a catalog has the wrong
`nplurals`, a plural entry has the wrong number of forms, the plural formula
selects an out-of-range category, or a PO file cannot be parsed.

### Allowing a temporary empty translation

Create `godot/i18n/allow_empty.txt` (or pass `--allow-empty-file PATH`) with
one identity per line:

```
# msgid only, for entries without context
Some string still being translated
# context|msgid, when the entry has a msgctxt
action|Wake up
```

Blank lines and `#` comments are ignored. Use this only for strings that
must land before their translation; it silences the empty-msgstr check, not
the placeholder or plural checks. Delete the line once the translation lands.

### Adding a string

1. Add the English value to `src/ui/strings.ts` (or the appropriate source).
2. Run `python3 godot/i18n/extract_strings.py`; it appends an entry with an
   empty msgstr to each catalog and prints the new msgids.
3. Fill `msgstr` in all three catalogs. Use `msgctxt` if the English word is
   ambiguous.
4. Run `python3 godot/i18n/check_catalogs.py`; it must exit 0.

## Godot smoke test

```sh
godot --headless --path godot --import
godot --headless --path godot res://i18n/dev/I18nCheck.tscn --quit-after 10
```

I18nCheck prints each sample in `en`, `ru`, `zh-Hans` (including a Russian
plural 1 ночь / 2 ночи / 5 ночей, the `{hours}h {minutes}m` phrase and the
Chinese tutorial sentence with `，。？`), verifies the Locale autoload labels
and tag mapping, checks `Font.has_char` for `ё Ё ， 。 ！ ？ 简 体 中 文` on the
Pixelify + Fusion Pixel stack, and validates the theme type scale. It exits
non-zero on any problem.

## Fonts and theme

The catalogs only provide text; glyphs come from
`godot/ui/fonts/` (Pixelify Sans Bold + Fusion Pixel 12px fallback,
both SIL OFL 1.1) and `godot/ui/theme/theme_factory.gd`. The theme assigns
Fusion Pixel as `FontFile.fallbacks` on Pixelify so mixed Russian/Chinese
lines render without tofu. See `godot/ui/fonts/README.md` for versions,
licences and measured coverage.

## Chinese quality note

`zh_Hans.po` is a **draft** written to validate the pipeline, not a
release-quality translation. Every entry has a Simplified Chinese msgstr,
but a native speaker must review tone, terminology (сон/hero/loot) and
pixel-font line length before the store build. The catalog header carries
`X-Language-Note` saying the same thing. Russian should get the same review
pass, though its plural forms are already exact.
