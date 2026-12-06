"""Export the fullscreen backgrounds and their overlay sprites.

These screens are authored as whole paintings and stay that way — one
static background texture per screen is the correct game-dev shape here
(the app only overlays hotspots/labels/glow on top):

  * death        — assets/design/gen/death/sheet.png (1080x1920), the sheet
                   DeathSheet.tsx actually loads (the 2160x3840 death_screen
                   source is not referenced by the app);
  * night_*      — the five night-result sheets (only the 1080x1920 frame-1
                   copies survive in the repo; the *_f2 re-renders were
                   rejected art) + the radial glow sprite the app breathes
                   over the sun/moon;
  * mosaic       — year-mosaic backdrop (raw mockup is gone; best copy) with
                   its baked English words inpainted away (see below);
  * tether       — Soul Tether mini-game sheet (assets/design/gen/tether/
                   sheet.png, 1125x1999, the copy SoulTetherSheet.tsx loads)
                   + star;
  * cloud_curtain — the fullscreen transition curtain.

The mosaic painting bakes English lettering into the art ("YEAR MOSAIC",
the PERFECT/GOOD/BAD legend words and the big "SHARE" on the wooden share
plaque). The screen typesets all of them at runtime so they can be
localized (godot/scenes/mosaic/MosaicSheet.gd), so the baked letters are
inpainted away here and the labels draw straight onto clean texture —
in particular the SHARE plaque keeps its natural wood grain instead of a
flat ColorRect cover cutting the plaque in half. The inpainting mirrors
`erase_plate_text` in tools/import_journey.py: the glyph mask (bright body
plus its dark engraving shadow, dilated over the anti-aliased halo) is
filled per row with a linear interpolation between the untouched pixels
left and right of each masked span, which follows the horizontal wood
grain / background gradient with no flat patches.

Run: python3 tools/godot_export/export_backgrounds.py  (or export_all.py)
"""

import json
import os
import sys

import numpy as np
from PIL import Image, ImageFilter

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from godot_export import core  # noqa: E402

BACKGROUNDS = {
    'death': 'assets/design/gen/death/sheet.png',
    'night_perfect': 'assets/design/gen/night/perfect_1.png',
    'night_good': 'assets/design/gen/night/good_1.png',
    'night_bad': 'assets/design/gen/night/bad_1.png',
    'night_terrible': 'assets/design/gen/night/terrible_1.png',
    'night_missed': 'assets/design/gen/night/missed_1.png',
    'mosaic': 'assets/design/gen/mosaic/bg.png',
    'tether': 'assets/design/gen/tether/sheet.png',
}

SPRITES = {
    'glow': ('assets/design/gen/night/glow.png',
             {'note': 'white radial alpha — tint per outcome, breathe over the sun/moon'}),
    'tether_star': ('assets/design/gen/tether/star.png', None),
    'cloud_curtain': ('assets/design/gen/cloud_curtain.png',
                      {'note': 'fullscreen transition curtain'}),
}

# Baked-text windows on the 1080x1920 mosaic painting, in source pixels.
# Each box stays inside the texture it erases from — the wooden SHARE plaque
# keeps its gold bevel and corner rivets, the title keeps its side ornaments,
# the legend keeps the three color swatches — so inpainting never eats them.
# `bright`/`dark` are absolute luminance cutoffs measured against the art:
# glyph bodies and their drop shadows/engraving outlines versus the wood
# (median 43, streaks down to 21) or the near-black band (5..19).
MOSAIC_TEXT_BOXES = (
    # "SHARE" glyphs (cream body + dark drop shadow) on the wooden plaque.
    {'box': (350, 1655, 758, 1789), 'bright': 120, 'dark': 38, 'dilate': 13},
    # "YEAR MOSAIC" plus the row of letter-bottom dashes under it.
    {'box': (152, 85, 943, 220), 'bright': 22, 'dark': 11, 'dilate': 11},
    # The three legend words, right of their swatches.
    {'box': (212, 1437, 396, 1490), 'bright': 38, 'dark': 11, 'dilate': 7},
    {'box': (557, 1437, 675, 1490), 'bright': 38, 'dark': 11, 'dilate': 7},
    {'box': (838, 1437, 930, 1490), 'bright': 38, 'dark': 11, 'dilate': 7},
)


def erase_baked_text(image, box, bright_cut, dark_cut, dilate_px):
    """Return the image with the baked letters in `box` inpainted away.

    The mask combines the bright glyph body with its dark engraving shadow
    (absolute cutoffs, tuned per box above), dilated to swallow the
    anti-aliased halo. Fill is per-row linear interpolation between the
    untouched pixels left and right of each masked span — it follows the
    horizontal wood grain / background gradient, so no flat patches or
    vertical streaks. Everything outside `box` is pixel-identical.
    """
    rgba = np.asarray(image.convert('RGB')).astype(float)
    lum = rgba @ np.array([0.299, 0.587, 0.114])
    height, width = lum.shape

    x0, y0, x1, y1 = box
    window = np.zeros_like(lum, dtype=bool)
    window[y0:y1, x0:x1] = True
    glyphs = (lum > bright_cut) | (lum < dark_cut)
    mask_img = Image.fromarray(((glyphs & window) * 255).astype(np.uint8))
    mask = np.asarray(mask_img.filter(ImageFilter.MaxFilter(dilate_px))) > 0
    mask &= window

    out = rgba.copy()
    for y in range(y0, y1):
        row_mask = mask[y]
        if not row_mask.any():
            continue
        xs = np.where(row_mask)[0]
        spans = np.split(xs, np.where(np.diff(xs) > 1)[0] + 1)
        for span in spans:
            left = max(span[0] - 1, 0)
            right = min(span[-1] + 1, width - 1)
            t = (span - left) / max(right - left, 1)
            out[y, span, :] = (
                out[y, left, :][None, :] * (1 - t[:, None])
                + out[y, right, :][None, :] * t[:, None]
            )
    return Image.fromarray(np.clip(out, 0, 255).astype(np.uint8), 'RGB')


def clean_mosaic(image):
    """Erase every baked English word from the year-mosaic sheet."""
    for spec in MOSAIC_TEXT_BOXES:
        image = erase_baked_text(image, spec['box'], spec['bright'],
                                 spec['dark'], spec['dilate'])
    return image


def run():
    print('-- backgrounds')
    for name, path in sorted(BACKGROUNDS.items()):
        image = core.load_image(path, 'RGB')
        if name == 'mosaic':
            image = clean_mosaic(image)
        core.save_static('backgrounds', 'backgrounds', name, image, 'background')
    for name, (path, meta) in sorted(SPRITES.items()):
        core.save_static('backgrounds', 'backgrounds', name,
                         core.load_image(path), meta=meta)


def _seed_existing_manifest():
    """Keep standalone runs from clobbering the pack's manifest.json.

    `export_all.py --only backgrounds` seeds the registry from the existing
    manifest so a partial run keeps every other module's entries; do the same
    when this script is run directly.
    """
    path = os.path.join(core.OUT_ROOT, 'manifest.json')
    if os.path.isfile(path):
        with open(path, encoding='utf-8') as fh:
            core.MANIFEST.update(json.load(fh))


if __name__ == '__main__':
    _seed_existing_manifest()
    run()
    core.write_manifest()
