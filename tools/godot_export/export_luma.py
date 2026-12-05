"""Decompose the fullscreen Luma scenes into background + a few hand-cut zones.

The RN app swaps whole 9:16 paintings (a base plus per-frame repaints) for
one talking scene. Naive per-pixel diffing shreds those hand-repaints into
dozens of stray micro-zones (an eye here, a plaque there) — worthless. So
the zones are defined BY HAND instead, one coherent rectangle each:

  * `luma`   — the whole character. Two strips ride this one box:
               `luma_blink` (base + blink) and `luma_talk`
               (base + half-open + open, cycled) — Luma stays one piece,
               never carved into eyes/mouth/staff;
  * `env_*`  — the ambient flames (fireplace, candle) that loop on their own.

Everything below the dialog panel (the empty parchment + input bar) is UI,
not art, so no zone ever reaches into it.

Sources:
  * morning       — the raw 2160x3840 drop in `экран_утро_сон/` (full res);
  * tavern_*      — the surviving 1080x1920 copies in assets/luma/.

Per scene: `background.png`, one strip + .json + .tres per zone (frame 0 is
always the base state), and `scene.json` placing every zone. Playback
timings come from src/ui/LumaTavernScene.tsx: env ping-pongs at 700 ms,
blink is a random 220 ms flash every 3-6 s, talk cycles at 150 ms.

Run: python3 tools/godot_export/export_luma.py  (or export_all.py)
"""

import os
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from godot_export import core  # noqa: E402

MORNING_RAW = 'экран_утро_сон'

# The gold plaque under the counter of tavern_welcome bakes in the English
# nameplate "LUMA, THE SLEEPY FAIRY". The nameplate must be localizable, so
# the game typesets it at runtime (godot/scenes/tutorial/LumaTutorial.tscn,
# tr("Luma") + tr("Sleep Oracle") over the plaque) and the baked letters are
# inpainted away here.
#
# Region (source px of the 1080x1920 painting): the letters — including their
# darker outline and the comma descender — live in x 327..752, y 879..916.
# The box below is that bbox padded to x 322..758, y 872..920: it stays inside
# the flat plaque fill (x 312..772, y 871..922) and never touches the gold end
# caps (x 305..311 / 773..778) or the bevel shadow rows (868..870).
NAMEPLATE_TEXT_BOX = (322, 872, 759, 921)
# Clean plaque fill left / right of the text, same rows — the inpaint source.
NAMEPLATE_CLEAN_LEFT = (312, 322)   # x 312..321
NAMEPLATE_CLEAN_RIGHT = (759, 773)  # x 759..772

# Each scene: base painting, the character box (verified by eye against the
# art), the frames that repaint the character (blink / talk mouth states),
# and the ambient-flame boxes with their env repaint frames. Boxes are in
# source pixels; nothing crosses the dialog panel top.
SCENES = {
    'tavern_welcome': {
        'base': 'assets/luma/s1_base_start.png',
        'luma_box': (150, 215, 770, 800),
        'nameplate_text': True,  # plaque letters inpainted; typed at runtime
        'blink': ['assets/luma/s1_blink_start.png'],
        'talk': ['assets/luma/s1_talk_half_start.png',
                 'assets/luma/s1_talk_open_start.png'],
        'env': [
            ('fire', (775, 385, 1015, 665)),
            ('candle', (25, 540, 120, 670)),
        ],
        'env_frames': [f'assets/luma/s1_env{i}_start.png' for i in (2, 3, 4)],
    },
    'tavern_question': {
        'base': 'assets/luma/s1_base.png',
        'luma_box': (150, 215, 770, 800),
        'blink': ['assets/luma/s1_blink.png'],
        'talk': ['assets/luma/s1_talk_half.png', 'assets/luma/s1_talk_open.png'],
        'env': [
            ('fire', (775, 385, 1015, 665)),
            ('candle', (25, 540, 120, 670)),
        ],
        'env_frames': [f'assets/luma/s1_env{i}.png' for i in (2, 3, 4)],
    },
    'tavern_result': {
        'base': 'assets/luma/s2_base.png',
        'luma_box': (200, 150, 745, 910),
        'blink': ['assets/luma/s2_blink.png'],
        'talk': [],
        'env': [
            ('fire', (715, 580, 1020, 800)),
            ('candle', (35, 645, 150, 815)),
        ],
        'env_frames': [f'assets/luma/s2_env{i}.png' for i in (2, 3)],
    },
    'morning': {
        'base': f'{MORNING_RAW}/кадр_1_базовый.png',
        'luma_box': (520, 540, 1620, 1680),
        'blink': [f'{MORNING_RAW}/моргание/люма_моргание.png'],
        'talk': [f'{MORNING_RAW}/разговор/рот_приоткрыт.png',
                 f'{MORNING_RAW}/разговор/рот_открыт.png'],
        'env': [
            ('fire', (1590, 890, 1965, 1245)),
            ('candle', (25, 1095, 185, 1365)),
        ],
        'env_frames': [f'{MORNING_RAW}/окружение/кадр_{i}.png' for i in (2, 3)],
    },
}

BUTTONS = {
    'btn_accept': 'assets/luma/btn_accept.png',
    'btn_accept_down': 'assets/luma/btn_accept_down.png',
    'btn_adjust': 'assets/luma/btn_adjust.png',
    'btn_adjust_down': 'assets/luma/btn_adjust_down.png',
    'btn_empty': 'assets/luma/btn_empty.png',
    'btn_empty_down': 'assets/luma/btn_empty_down.png',
}

# Playback timings from src/ui/LumaTavernScene.tsx intervals.
ENV_FPS = round(1000 / 700, 2)
BLINK_FPS = round(1000 / 220, 2)
TALK_FPS = round(1000 / 150, 2)
BLINK_META = {'note': 'random blink: show frame 1 for one tick every 3-6 s'}
TALK_META = {'note': 'cycle while Luma speaks: closed -> half -> open -> half'}


def pingpong(count):
    """0,1..n-1,n-2..1 — SpriteFrames has no ping-pong mode, so bake it."""
    return list(range(count)) + list(range(count - 2, 0, -1))


def inpaint_nameplate_text(base):
    """Erase the baked nameplate letters from the plaque fill (see region note).

    Method: the plaque interior is near-uniform hand-dithered dark wood and the
    letters are gold painted on top of it. Each row of the text box is rebuilt
    from the plaque's own clean texture: a horizontal interpolation between the
    clean fill just left and just right of the letters (same row), plus the
    margins' dither residual mirror-tiled across the box so the noise keeps its
    amplitude. The residual is 2D-detrended (row and column means removed)
    first — the margins also carry a slow shading gradient, and tiling that
    shows up as periodic waves while pure dither tiles invisibly; each row then
    tiles from a seeded random offset so the tiled motif never lines up into a
    visible pattern. Edges stay continuous because the lerp endpoints are the
    untouched margin pixels.
    """
    left0, left1 = NAMEPLATE_CLEAN_LEFT
    right0, right1 = NAMEPLATE_CLEAN_RIGHT
    box_left, box_top, box_right, box_bottom = NAMEPLATE_TEXT_BOX

    arr = np.asarray(base.convert('RGB')).astype(float)
    # margins for every box row at once: (rows, 24 clean columns, 3 channels)
    margins = np.concatenate(
        [arr[box_top:box_bottom, left0:left1], arr[box_top:box_bottom, right0:right1]],
        axis=1,
    )
    fitted = (margins.mean(axis=1, keepdims=True)   # per-row level
              + margins.mean(axis=0, keepdims=True)  # per-column shading
              - margins.mean(axis=(0, 1), keepdims=True))
    residual = margins - fitted
    span = box_right - box_left
    n_cols = residual.shape[1]
    rng = np.random.default_rng(1337)  # fixed seed: exports stay reproducible

    for i, y in enumerate(range(box_top, box_bottom)):
        left = arr[y, left0:left1].mean(axis=0)
        right = arr[y, right0:right1].mean(axis=0)
        t = np.linspace(0.0, 1.0, span)[:, None]
        shifted = (np.arange(span) + int(rng.integers(0, 2 * n_cols))) % (2 * n_cols)
        idx = np.where(shifted < n_cols, shifted, 2 * n_cols - 1 - shifted)
        arr[y, box_left:box_right] = ((1 - t) * left + t * right
                                      + residual[i][idx])
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))


def build_zones(spec):
    """One character box (blink + talk strips) + the ambient-flame boxes."""
    base = core.load_image(spec['base'], 'RGB')
    if spec.get('nameplate_text'):
        base = inpaint_nameplate_text(base)
    zones = []

    lx = spec['luma_box']
    base_crop = base.crop(lx)
    if spec.get('blink'):
        frames = [base_crop] + [core.load_image(p, 'RGB').crop(lx) for p in spec['blink']]
        zones.append({'name': 'luma_blink', 'frames': frames, 'fps': BLINK_FPS,
                      'loop': False, 'box': lx, 'meta': BLINK_META})
    if spec.get('talk'):
        frames = [base_crop] + [core.load_image(p, 'RGB').crop(lx) for p in spec['talk']]
        zones.append({'name': 'luma_talk', 'frames': frames, 'fps': TALK_FPS,
                      'frame_order': [0, 1, 2, 1], 'box': lx, 'meta': TALK_META})

    env_frames = [core.load_image(p, 'RGB') for p in spec.get('env_frames', [])]
    for tag, box in spec.get('env', []):
        frames = [base.crop(box)] + [f.crop(box) for f in env_frames]
        zones.append({'name': f'env_{tag}', 'frames': frames, 'fps': ENV_FPS,
                      'frame_order': pingpong(len(frames)), 'box': box})
    return base, zones


def export_scene(name, spec):
    base, zones = build_zones(spec)
    core.save_scene('luma', 'luma', name, base, zones)


def run():
    print('-- luma scenes')
    for name, spec in SCENES.items():
        print(f'  scene {name}:')
        if not os.path.exists(os.path.join(core.REPO_ROOT, spec['base'])):
            # Partial refresh on a machine without the git-ignored raw drop
            # (экран_утро_сон/ feeds morning): keep the already-exported scene
            # instead of regenerating it from wrong sources. A full rebuild
            # must still fail loudly rather than silently drop the scene, so
            # skipping is only allowed when the pack already has the entry.
            if name in core.MANIFEST.get('luma', {}):
                print(f'    skipped: source {spec["base"]!r} missing, '
                      'keeping the existing export')
                continue
            raise FileNotFoundError(
                f'{spec["base"]}: raw source missing and no existing '
                f'luma/{name} entry in the pack to keep')
        export_scene(name, spec)
    print('-- luma buttons')
    for name, path in sorted(BUTTONS.items()):
        core.save_static('ui', 'ui/luma', name, core.load_image(path))


if __name__ == '__main__':
    run()
    core.write_manifest()
