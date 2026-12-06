"""Portraits for the Android home-screen widget and the Heroes screen busts.

The widget renders `godot/android_plugin/plugin/src/main/res/drawable-nodpi/
hero_<class>.png` at 64x64. This builds each one from the hero's shipped colour
idle strip so the widget always matches the in-game sprite.

`--bust` builds the Heroes-screen replacement busts instead:
`assets/design/gen/heroes_bust_<class>.png`, a head-and-shoulders crop of the
same chibi idle frame (the framing approved in
`busts_old_vs_candidate.png`), also 64x64.

Both reductions stay on the rig's logical pixel grid: each 256px frame is first
snapped to the logical grid with the generator's own block rule (one median
color and one all-or-nothing alpha decision per block), then the content box
(every frame plus a small margin for the widget, the top 66 logical rows for a
bust) is block-reduced by an integer factor until it fits 64x64, and centred on
transparent. No resampling filter is ever applied, so the result cannot blur
and never introduces a colour the sprite does not already have.

Run from the repository root — either name a hero from `profiles/`, or point
straight at a colour idle strip:

    python3 tools/hero_anim/portraits.py --hero knight
    python3 tools/hero_anim/portraits.py --all
    python3 tools/hero_anim/portraits.py --all --bust
    python3 tools/hero_anim/portraits.py --strip assets/pixellab/sprites/hero_mage.png
    python3 tools/hero_anim/portraits.py --strip /tmp/try/hero_rogue.png --out /tmp/try

`--hero` takes the output name and logical grid from the profile; `--strip` uses
the file's stem as the name and `--block` (default 2) as the grid. `--all` runs
every profile in `profiles/`. `--bust` writes the head-and-shoulders Heroes
busts into `assets/design/gen/` instead of the widget portraits. `--out`
redirects the PNG away from the default directory, for iteration.
"""

import argparse
import json
import math
from pathlib import Path

import numpy as np
from PIL import Image

from generate import pixelate

REPO_ROOT = Path(__file__).resolve().parents[2]
PROFILE_DIR = Path(__file__).with_name('profiles')
SPRITE_DIR = REPO_ROOT / 'assets' / 'pixellab' / 'sprites'
WIDGET_DIR = REPO_ROOT / 'godot' / 'android_plugin' / 'plugin' / 'src' / 'main' / 'res' / 'drawable-nodpi'
BUST_DIR = REPO_ROOT / 'assets' / 'design' / 'gen'
TARGET = 64
BUST_ROWS = 66
BUST_MARGIN = 2


def logical_frame(frame: Image.Image, block: int) -> np.ndarray:
    """The frame as the rig sees it: one value per logical pixel."""
    return pixelate(frame, block)


def reduce_blocks(logical: np.ndarray, scale: int) -> np.ndarray:
    """Integer downsample of a logical-grid image with the generator's rule."""
    height, width, _ = logical.shape
    out_h, out_w = math.ceil(height / scale), math.ceil(width / scale)
    out = np.zeros((out_h, out_w, 4), np.uint8)
    threshold = max(2, int(0.30 * scale * scale))
    for by in range(out_h):
        for bx in range(out_w):
            cells = logical[by * scale:by * scale + scale, bx * scale:bx * scale + scale]
            opaque = cells[cells[:, :, 3] > 0]
            if len(opaque) >= threshold:
                out[by, bx, :3] = np.median(opaque[:, :3], axis=0).astype(np.uint8)
                out[by, bx, 3] = 255
    return snap(out, logical)


def snap(reduced: np.ndarray, source: np.ndarray) -> np.ndarray:
    """A median across a block can invent a colour; snap it back to the sprite.

    The portrait must not read as a different character, so every output pixel
    carries a colour the source art actually paints.
    """
    colors = np.unique(source[source[:, :, 3] > 0][:, :3], axis=0).astype(int)
    if not len(colors):
        return reduced
    out = reduced.copy()
    opaque = out[:, :, 3] > 0
    pixels = out[opaque][:, :3].astype(int)
    nearest = ((pixels[:, None, :] - colors[None, :, :]) ** 2).sum(axis=2).argmin(axis=1)
    out[opaque, :3] = colors[nearest].astype(np.uint8)
    return out


def portrait(strip: Image.Image, block: int, margin: int = 4,
             target: int = TARGET) -> Image.Image:
    """Widget portrait from a hero's colour idle strip, centred on transparent."""
    frame_size = strip.height
    frames = strip.width // frame_size
    union = np.zeros((frame_size // block, frame_size // block), dtype=bool)
    for index in range(frames):
        frame = strip.crop((index * frame_size, 0, (index + 1) * frame_size, frame_size))
        union |= logical_frame(frame, block)[:, :, 3] > 0

    logical = logical_frame(strip.crop((0, 0, frame_size, frame_size)), block)
    boxed = logical.copy()
    boxed[:, :, 3] = union.astype(np.uint8) * 255

    ys, xs = np.where(boxed[:, :, 3] > 0)
    size = boxed.shape[0]
    x0, x1 = max(int(xs.min()) - margin, 0), min(int(xs.max()) + 1 + margin, size)
    y0, y1 = max(int(ys.min()) - margin, 0), min(int(ys.max()) + 1 + margin, size)
    crop = logical[y0:y1, x0:x1]

    scale = max(1, math.ceil(max(crop.shape[:2]) / target))
    small = reduce_blocks(crop, scale)

    canvas = np.zeros((target, target, 4), np.uint8)
    oy, ox = (target - small.shape[0]) // 2, (target - small.shape[1]) // 2
    canvas[oy:oy + small.shape[0], ox:ox + small.shape[1]] = small
    return Image.fromarray(canvas)


def bust(strip: Image.Image, block: int, target: int = TARGET) -> Image.Image:
    """Head-and-shoulders Heroes bust from a hero's colour idle strip.

    The approved framing keeps the sprite's full width (weapons included) and
    the first `BUST_ROWS` logical rows below its topmost opaque pixel, with a
    small margin. It is the same integer block reduction as the widget
    portrait, so it stays on the logical grid, snaps to sprite colours and has
    binary alpha.
    """
    frame_size = strip.height
    logical = logical_frame(strip.crop((0, 0, frame_size, frame_size)), block)
    ys, xs = np.where(logical[:, :, 3] > 0)
    top = int(ys.min())
    bottom = min(top + BUST_ROWS, logical.shape[0])
    x0 = max(int(xs.min()) - BUST_MARGIN, 0)
    x1 = min(int(xs.max()) + 1 + BUST_MARGIN, logical.shape[1])
    crop = logical[max(top - BUST_MARGIN, 0):bottom, x0:x1]

    scale = max(1, math.ceil(max(crop.shape[:2]) / target))
    small = reduce_blocks(crop, scale)

    canvas = np.zeros((target, target, 4), np.uint8)
    oy, ox = (target - small.shape[0]) // 2, (target - small.shape[1]) // 2
    canvas[oy:oy + small.shape[0], ox:ox + small.shape[1]] = small
    return Image.fromarray(canvas)


def _class_name(name: str) -> str:
    """`hero_knight` (widget stem) -> `knight` (hero class)."""
    return name[len('hero_'):] if name.startswith('hero_') else name


def write_portrait(name: str, strip_path: Path, block: int, margin: int,
                   out_dir: Path | None = None, as_bust: bool = False) -> Path:
    strip = Image.open(strip_path).convert('RGBA')
    if as_bust:
        image = bust(strip, block)
        directory = out_dir or BUST_DIR
        path = directory / f'heroes_bust_{_class_name(name)}.png'
    else:
        image = portrait(strip, block, margin=margin)
        directory = out_dir or WIDGET_DIR
        path = directory / f'{name}.png'
    directory.mkdir(parents=True, exist_ok=True)
    image.save(path, optimize=True)
    opaque = {c[1][:3] for c in image.getcolors(maxcolors=100000) if c[1][3] == 255}
    shown = path.relative_to(REPO_ROOT) if path.is_relative_to(REPO_ROOT) else path
    print(f'{shown}  {image.width}x{image.height}  {len(opaque)} opaque colors')
    return path


def from_profile(hero: str, config: dict, default_block: int) -> tuple[str, Path, int]:
    """(name, colour strip, logical block) for a profiles/ profile."""
    prefix = config.get('output_prefix', hero)
    return prefix, SPRITE_DIR / f'{prefix}.png', config.get('block_size', default_block)


def from_strip(path: str, block: int) -> tuple[str, Path, int]:
    """Same triple for an explicitly named colour strip."""
    strip = Path(path)
    if not strip.is_absolute():
        strip = REPO_ROOT / strip
    return strip.stem, strip, block


def main() -> None:
    parser = argparse.ArgumentParser(
        description=__doc__.splitlines()[0],
        epilog='examples: --hero knight | --all | '
               '--strip assets/pixellab/sprites/hero_mage.png',
    )
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument('--hero', help='profile name in profiles/')
    source.add_argument('--all', action='store_true', help='every profile in profiles/')
    source.add_argument('--strip', metavar='PATH', help='colour idle strip to read instead')
    parser.add_argument('--block', type=int, default=2,
                        help='logical block size in source px, for --strip (default 2)')
    parser.add_argument('--margin', type=int, default=4,
                        help='logical pixels of air kept around the sprite')
    parser.add_argument('--out', type=Path,
                        help='write the PNG here instead of the default directory')
    parser.add_argument('--bust', action='store_true',
                        help='write head-and-shoulders Heroes busts instead of widget portraits')
    args = parser.parse_args()

    if args.hero or args.all:
        configs = {p.stem: json.loads(p.read_text(encoding='utf-8')) for p in PROFILE_DIR.glob('*.json')}
        heroes = sorted(configs) if args.all else [args.hero]
        unknown = [hero for hero in heroes if hero not in configs]
        if unknown:
            parser.error(f'profiles/ has {sorted(configs)}')
        runs = [from_profile(hero, configs[hero], args.block) for hero in heroes]
    else:
        runs = [from_strip(args.strip, args.block)]

    for name, strip_path, block in runs:
        write_portrait(name, strip_path, block, args.margin, args.out, as_bust=args.bust)


if __name__ == '__main__':
    main()
