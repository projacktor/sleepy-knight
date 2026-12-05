# Fonts — Pixelify Sans Bold + Fusion Pixel 12px (zh-Hans fallback)

Both fonts are SIL Open Font License 1.1, so they can be embedded and shipped
in a closed-source APK (PLAN.md stage 2: pixel face for Latin/Cyrillic, a
real CJK fallback for Luma's generated Chinese answers, full-width
punctuation and CJK line breaking without spaces).

| Role | File | Version | Size |
|---|---|---|---|
| Latin + Cyrillic display face | `PixelifySans_700Bold.ttf` | Pixelify Sans v3 (700 Bold) | 50,872 B (0.05 MB) |
| Simplified-Chinese fallback | `fusion-pixel-12px-proportional-zh_hans.ttf` | Fusion Pixel 2026.11.10, 12 px proportional, zh_hans | 7,316,996 B (7.32 MB) |
| **Total added by fonts** | | | **7,367,868 B (7.37 MB)** |

The raw font payload is 7.37 MB. The Android APK compresses TTF data, so the
final APK delta is smaller; measure it in the stage-7 release comparison
(PLAN.md stage 7 asks for the font contribution separately). No language
duplicates are shipped: one Latin/Cyrillic face + one CJK face cover all
three locales.

## Where they came from

### Pixelify Sans Bold

Copied byte-for-byte from the React Native app's dependency (the read-only
main checkout):

```
node_modules/@expo-google-fonts/pixelify-sans/700Bold/PixelifySans_700Bold.ttf
```

Upstream: <https://fonts.google.com/specimen/Pixelify+Sans> (Google Fonts v3,
`metadata.json` lastModified 2025-09-16), project
<https://github.com/eifetx/Pixelify-Sans>. Licence text:
`LICENSE-PixelifySans.txt` (copyright 2021 The Pixelify Sans Project
Authors, SIL OFL 1.1).

**Measured gap:** Pixelify Sans v3 has no uppercase Cyrillic **О** or **П**
in its `cmap` (lowercase works). The RN app already risks tofu on all-caps
Russian strings; the Godot theme therefore puts Fusion Pixel in
`FontFile.fallbacks`, which supplies both glyphs. Verified by
`measure_coverage.py`:

```
Pixelify Sans Bold
  Russian alphabet (Pixelify alone): missing ОП
  Russian alphabet (Pixelify + fallback): complete
  ASCII letters/digits: complete
```

### Fusion Pixel 12px (Simplified Chinese)

Official release **2026.11.10**:

* Release page: <https://github.com/TakWolf/fusion-pixel-font/releases/tag/2026.11.10>
* Downloaded asset:
  <https://github.com/TakWolf/fusion-pixel-font/releases/download/2026.11.10/fusion-pixel-font-12px-proportional-ttf-v2026.11.10.zip>
* File inside the archive: `fusion-pixel-12px-proportional-zh_hans.ttf`
* Licence: SIL OFL 1.1 — `LICENSE-FusionPixel.txt`; the merged font also
  carries third-party notices in `LICENSE-FusionPixel-3rdParty/`
  (Ark Pixel OFL, Cubic 11 OFL, Galmuri OFL).

Fusion Pixel is a 12 px pixel font that merges Ark Pixel with gap-filling
open fonts. It was chosen over Ark Pixel alone because Ark Pixel 12px
zh_hans misses 114 of the 3755 GB2312 level-1 ideographs (e.g. 搬, 餐, 窗,
慈); Fusion Pixel covers all of them. It also covers full-width punctuation
and Cyrillic, so it doubles as the fallback for the two missing Pixelify
uppercase letters.

## Measured coverage (script output)

Reproduce with:

```sh
python3 godot/ui/fonts/measure_coverage.py
```

Output on Godot 4.7.2 / Python 3.12 (2026-12-05):

```
Pixelify Sans Bold: PixelifySans_700Bold.ttf
  size: 50872 bytes (0.05 MB)
  cmap codepoints: 574
  Russian alphabet (Pixelify alone): missing ОП
  Russian alphabet (Pixelify + fallback): complete
  ASCII letters/digits: complete

Fusion Pixel 12px: fusion-pixel-12px-proportional-zh_hans.ttf
  size: 7316996 bytes (7.32 MB)
  cmap codepoints: 38213
  GB2312 level 1: 3755/3755 (100.00%)
  full-width punctuation: all present
  I18nCheck sample chars: all present

Total font payload: 7367868 bytes (7.37 MB)

OK: all required glyphs are covered by the font stack
```

The script reads the `cmap` table directly with Python's `struct` module
(no fontTools dependency). It checks the full Russian alphabet, ASCII, all
3755 GB2312 level-1 hanzi, the full-width punctuation `，。！？；：、（）《》“”‘’【】`
and the sample characters used by `godot/i18n/dev/I18nCheck.tscn`.

## How the theme uses them

`godot/ui/theme/theme_factory.gd` loads both `FontFile`s, sets
`PixelifySans_700Bold.ttf` as `Theme.default_font`, and assigns
`fallbacks = [fusion CJK]` to the Pixelify `FontFile`. Godot falls back per
glyph, so Latin/Cyrillic use Pixelify and Chinese (or О/П) use Fusion Pixel.
CJK wrapping needs no spaces: Godot's TextServer treats Han characters as
break opportunities; keep `autowrap_mode` on for dialogue labels.

Godot imports `.ttf` files via the generated `*.ttf.import` sidecars
committed next to the fonts. The engine cache (`.godot/`) is never committed.
