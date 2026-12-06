"""Export the night-journey art set from git history at full resolution.

The raw artist drop (`FOR_DEV/`) was deleted from the working tree, but the
files live on in commit 250c777 — everything here is read straight from
that commit, byte-exact, and exported without the x0.5 downscale the RN
pipeline applied.

Output (godot_assets/journey/):
  * sky.png                  — night-sky backdrop, cropped to the horizon
                               band; the wasted 3/4 of flat gradient below
                               is dropped and reproduced in-engine from the
                               `gradient` fill colors in the meta;
  * tiles/tile_*.png         — five cuts of one cyclic forest (1,2,8,4,5),
                               with registered turf, continuous soil and no
                               baked «AI生成» watermark;
  * hud_top / hud_bottom     — panel art with pixel anchor boxes in the meta;
  * plate / plate_pressed    — the gold plate (SLEEP engraving inpainted away)
                               cut from the hud_bottom slot, so any label can
                               be typeset over it;
  * btn_* normal/pressed     — dock buttons cut from the opaque hud_bottom
                               slots (the loose FOR_DEV sprites had ragged
                               transparent edges); the pressed art is alpha-
                               composited into the same slot, so every button
                               is a clean, fully opaque, slot-sized tile;
  * xp_bar strip             — the 7 fill states as one strip + .tres.

Run: python3 tools/godot_export/export_journey.py  (or export_all.py)
"""

import os
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from godot_export import core  # noqa: E402
from import_journey import erase_plate_text, xp_rail_bbox  # noqa: E402

COMMIT = '250c777'
CAROUSEL = 'FOR_DEV/carousel'
SPRITES = 'FOR_DEV/sprites'

# The RN carousel loops these tiles, 10 s per tile (journeyLayout/JourneyScreen).
# Tiles 3, 6, 7 are never shown — they are not exported.
TILE_ORDER = [1, 2, 8, 4, 5]
TILE_SECONDS = 10
TILE_SIZE = 1024
GROUND_Y = 880
GRASS_CREST_Y = 832
OVERLAP = 256

# The AI-generation watermark sits in this fixed box (px, on the 1024² tiles).
WATERMARK_BOX = (0, 948, 135, 1012)

# The sky is 2160x2070 but only the top band carries detail; below the horizon
# it is a flat vertical gradient. Keep the band, drop the rest.
SKY_CROP_H = 640

# Pixel anchor boxes on the panels (from src/ui/journey/journeyLayout.ts,
# fractions x panel size 2160x820 / 2160x950).
TOP_ANCHORS = {
    'hearts': [151, 90, 1858, 340],
    'level_badge': [150, 454, 493, 255],
    'xp_groove': [930, 529, 1080, 121],
}
DOCK_ANCHORS = {
    'plate': [136, 204, 910, 570],
    'bag': [1152, 260, 455, 490],
    'settings': [1616, 264, 460, 480],
}


def git(path, mode='RGBA'):
    return core.load_git_image(COMMIT, path, mode)


def strip_watermark(tile):
    """Scrub the «AI生成» watermark out of a forest tile.

    Where the tile is transparent behind the mark (tiles 01/04/08) only the
    grayish text pixels are erased — zeroing the whole box would also wipe
    the faint atmospheric haze and leave a visible rectangle; where it sits
    over opaque ground (tiles 02/05) the box is repainted from the ground
    immediately to its right — same rows, so the grass/soil bands stay
    aligned (copying from above would duplicate the grass edge).
    """
    x0, y0, x1, y1 = WATERMARK_BOX
    arr = np.asarray(tile.convert('RGBA')).copy()
    region = arr[y0:y1, x0:x1]
    if (region[..., 3] > 128).mean() < 0.2:
        rgb = region[..., :3].astype(int)
        text = ((region[..., 3] > 0)
                & (rgb.max(axis=2) - rgb.min(axis=2) < 30)
                & (rgb.min(axis=2) > 60))
        region[text, 3] = 0  # kill just the gray glyphs, keep the haze
    else:
        bw = x1 - x0
        arr[y0:y1, x0:x1] = arr[y0:y1, x1:x1 + bw]  # patch from the right, same rows
    return Image.fromarray(arr)


def _terrain_rows(tile):
    r, g, b, alpha = tile.transpose(2, 0, 1).astype(np.int16)
    earth = (alpha > 128) & (r > g + 6) & (g >= b - 4) & (r > 25)
    soil = int(np.flatnonzero(earth.mean(axis=1) > .35)[0])
    crest = soil - 80 + int(np.median(g[soil - 80:soil - 10], axis=1).argmax())
    return crest, soil


def _register_turf(tile, crest, soil):
    # Translate the trees intact; stretch only the thin turf between landmarks.
    rows = np.interp(np.arange(GROUND_Y), [0, GRASS_CREST_Y, GROUND_Y],
                     [crest - GRASS_CREST_Y, crest, soil]).round().astype(int)
    aligned = tile[rows.clip(0, TILE_SIZE - 1)]
    aligned[GRASS_CREST_Y:, :, 3] = 255
    return aligned


def _join_crowns(left, right):
    """Cut through the most similar pixels of overlapping paintings (image quilting)."""
    cell = 4

    def features(image):
        image = image.astype(np.float32)
        image[..., :3] *= image[..., 3:] / 255
        return image.reshape(GROUND_Y // cell, cell, OVERLAP // cell, cell, 4).mean((1, 3))

    delta = np.abs(features(left) - features(right))
    cost = delta[..., :3].mean(axis=2) + .5 * delta[..., 3]
    # Keep the cut off both raw borders, especially where a tree was cropped.
    cost[:, :3] = cost[:, -3:] = np.inf
    cost += .025 * np.abs(np.arange(cost.shape[1]) - cost.shape[1] / 2)
    back = np.zeros(cost.shape, dtype=int)
    for y in range(1, len(cost)):
        previous = np.pad(cost[y - 1], 1, constant_values=np.inf)
        choices = np.stack((previous[:-2], previous[1:-1], previous[2:]))
        back[y] = choices.argmin(axis=0) - 1
        cost[y] += choices.min(axis=0)
    path = np.empty(len(cost), dtype=int)
    path[-1] = cost[-1].argmin()
    for y in range(len(path) - 1, 0, -1):
        path[y - 1] = path[y] + back[y, path[y]]

    # Branches stay sharp. Only down in the opaque turf, interleave small
    # clusters across the transition so neither grass palette ends at a line.
    x = np.arange(OVERLAP)[None, :]
    y = np.arange(GROUND_Y)[:, None]
    cut = (cell * path + cell // 2).repeat(cell)[:, None]
    turf = np.clip((y - (GRASS_CREST_Y - 40)) / 40, 0, 1)
    grain = np.random.default_rng(85).uniform(-1, 1, (GROUND_Y // cell, OVERLAP // cell))
    cut = cut + turf * grain.repeat(cell, 0).repeat(cell, 1) * np.minimum(cut, OVERLAP - cut)
    return np.where((x < cut)[..., None], left, right)


def forest_tiles():
    sources = [np.asarray(strip_watermark(git(f'{CAROUSEL}/forest_frame_{i:02d}.png')))
               for i in TILE_ORDER]
    landmarks = [_terrain_rows(tile) for tile in sources]
    # Each painting extends into its two neighbours; the PNG cuts go through
    # the *interior* of these overlaps, including the last/first join.
    width = TILE_SIZE + OVERLAP
    columns = np.arange(width) * TILE_SIZE // width
    crowns = [_register_turf(tile, *rows)[:, columns] for tile, rows in zip(sources, landmarks)]
    joins = [_join_crowns(left[:, -OVERLAP:], right[:, :OVERLAP])
             for left, right in zip(crowns, crowns[1:] + crowns[:1])]

    # Four periods of reflected, mineral-rich tile 02 soil span the whole ring;
    # the texture phase never resets at a tile edge.
    half_period = TILE_SIZE * len(TILE_ORDER) // 8
    donor = TILE_ORDER.index(2)
    earth_y = landmarks[donor][1]
    earth = Image.fromarray(sources[donor][earth_y:earth_y + 72, 192:192 + half_period, :3])
    earth = np.asarray(earth.resize((half_period, TILE_SIZE - GROUND_Y), Image.Resampling.NEAREST))
    period = np.concatenate((earth, earth[:, ::-1]), axis=1)
    for i, crown in enumerate(crowns):
        tile = np.empty((TILE_SIZE, TILE_SIZE, 4), dtype=np.uint8)
        tile[:GROUND_Y] = np.concatenate((joins[i - 1][:, OVERLAP // 2:],
                                          crown[:, OVERLAP:-OVERLAP],
                                          joins[i][:, :OVERLAP // 2]), axis=1)
        tile[GROUND_Y:, :, :3] = period[:, (i * TILE_SIZE + np.arange(TILE_SIZE)) % period.shape[1]]
        tile[GROUND_Y:, :, 3] = 255
        yield Image.fromarray(tile)


def export_backdrop():
    sky = git(f'{CAROUSEL}/background.png', 'RGB')
    cropped = sky.crop((0, 0, sky.width, SKY_CROP_H))
    top = tuple(int(v) for v in np.asarray(sky)[SKY_CROP_H - 1].mean(0).round())
    bottom = tuple(int(v) for v in np.asarray(sky)[-1].mean(0).round())
    core.save_static(
        'journey', 'journey', 'sky', cropped, 'background',
        meta={'full_height': sky.height,
              'note': 'below the crop, fill with a vertical gradient',
              'gradient': {'from': list(top), 'to': list(bottom)}},
    )
    for i, tile in zip(TILE_ORDER, forest_tiles()):
        core.save_static(
            'journey', 'journey/tiles', f'tile_{i:02d}', tile,
            meta={'loop_order': TILE_ORDER, 'seconds_per_tile': TILE_SECONDS},
        )


def export_hud():
    core.save_static('journey', 'journey', 'hud_top',
                     git(f'{CAROUSEL}/hud_top.png', 'RGB'),
                     meta={'anchors': TOP_ANCHORS})
    core.save_static('journey', 'journey', 'hud_bottom',
                     git(f'{CAROUSEL}/hud_bottom.png', 'RGB'),
                     meta={'anchors': DOCK_ANCHORS})


def _slot(hud, slot):
    x, y, w, h = DOCK_ANCHORS[slot]
    return hud.crop((x, y, x + w, y + h)).convert('RGBA')


def _press_into_slot(slot_img, sprite):
    """Overlay the pressed sprite onto the opaque slot (holes stay filled)."""
    out = slot_img.copy()
    out.alpha_composite(sprite)
    return out


def export_buttons():
    hud = git(f'{CAROUSEL}/hud_bottom.png', 'RGBA')
    slot_meta = {'note': 'opaque dock button, slot-sized — drop straight into the dock'}
    for slot, src in (('bag', 'btn_bag'), ('settings', 'btn_settings')):
        base = _slot(hud, slot)
        core.save_static('journey', 'journey', f'btn_{slot}', base, meta=slot_meta)
        pressed = _press_into_slot(base, git(f'{SPRITES}/{src}_pressed.png'))
        core.save_static('journey', 'journey', f'btn_{slot}_pressed', pressed, meta=slot_meta)

    plate_slot = _slot(hud, 'plate')
    plate = erase_plate_text(plate_slot)
    core.save_static('journey', 'journey', 'plate', plate,
                     meta={'note': 'blank gold plate — typeset the label on top'})
    pressed_slot = _press_into_slot(plate_slot, git(f'{SPRITES}/btn_sleep_pressed.png'))
    core.save_static('journey', 'journey', 'plate_pressed', erase_plate_text(pressed_slot),
                     meta={'note': 'blank gold plate (pressed) — typeset the label on top'})


def export_xp_bar():
    # One shared bbox keeps all 7 fills pixel-aligned; ship them as a strip.
    images = [git(f'{SPRITES}/xp_bar_{i}-7.png', 'RGB') for i in range(1, 8)]
    boxes = [xp_rail_bbox(image) for image in images]
    box = (
        min(b[0] for b in boxes), min(b[1] for b in boxes),
        max(b[2] for b in boxes), max(b[3] for b in boxes),
    )
    frames = [image.crop(box) for image in images]
    core.save_animation(
        'journey', 'journey', 'xp_bar', frames, fps=0, loop=False,
        meta={'note': 'fill states 1/7..7/7 — pick the frame by XP progress'},
    )


def run():
    print('-- journey (git ' + COMMIT + ')')
    export_backdrop()
    export_hud()
    export_buttons()
    export_xp_bar()


if __name__ == '__main__':
    from godot_export import export_all
    export_all.main(['--only', 'journey'])
