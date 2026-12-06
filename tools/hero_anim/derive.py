"""Derive the shipped e-ink (1-bit) art from a colour hero strip.

The Dot e-ink push renders two kinds of image, both stored under
`assets/pixellab/sprites/1bit/` and exported by `export_generic.py` into
`godot_assets/sprites_1bit/heroes/`:

  * `hero_<class>.png`  — the 1-bit idle strip EinkCard draws on the stats card.
    It is the colour idle frame set with the pipeline's `one_bit` luminance
    threshold applied per frame, exactly what `pixellab_batch.py` /
    `pixellab_adopt.py` produced, so the shipped bytes stay reproducible.
  * `hero_icon_40.png`  — the knight head-and-shoulders bust for the card's
    40x40 Icon viewport. The viewport samples the 160x160 file with NEAREST, so
    the 40x40 logical grid is what actually lands on paper.

Both are validated as exactly two colours with binary alpha: e-ink has no grey,
and a soft edge would dither on the device.

Run from the repository root — either name a hero from `heroes.json`, or point
straight at a colour idle strip:

    python3 tools/hero_anim/derive.py --hero knight --icon
    python3 tools/hero_anim/derive.py --all --icon
    python3 tools/hero_anim/derive.py --strip assets/pixellab/sprites/hero_mage.png
    python3 tools/hero_anim/derive.py --strip /tmp/try/hero_rogue.png --no-manifest

`--hero` takes the output name and logical grid from the profile; `--strip` uses
the file's stem as the name and `--block` (default 2) as the grid. `--all` runs
every profile in `heroes.json`. `--no-manifest` writes the PNG without touching
`assets/manifest.data.json`, and `--out` redirects the PNG to a scratch
directory, for iteration.

`--icon` rebuilds `hero_icon_40` from the knight profile only — the Icon
viewport is hero-independent — with `--icon-threshold` as its luminance split.
"""

import argparse
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
sys.path.insert(0, str(Path(__file__).resolve().parent))

from pixellab_batch import one_bit, upscale  # noqa: E402
from portraits import logical_frame, reduce_blocks  # noqa: E402

REPO_ROOT = Path(__file__).resolve().parents[2]
CONFIG_PATH = Path(__file__).with_name('heroes.json')
SPRITE_DIR = REPO_ROOT / 'assets' / 'pixellab' / 'sprites'
ONE_BIT_DIR = SPRITE_DIR / '1bit'
DATA_PATH = REPO_ROOT / 'assets' / 'manifest.data.json'
ICON_GRID = 40
ICON_SCALE = 4
# Head, plume and pauldrons of the knight idle frame, in 256px source space.
ICON_BUST = (56, 0, 216, 160)
# The idle strips threshold at 128, the pipeline's house value, and at 256x256
# that reads well: the knight's navy armour becomes ink and only the brightest
# gold and blade stops stay paper. A 40x40 bust has nowhere near that many
# pixels, so the same threshold collapses the head into one black shape. The
# icon therefore splits below the armour field instead, keeping outline and deep
# shadow as ink and letting the armour read as paper — a line drawing, which is
# also what the previously shipped hero_icon_40 was (58% ink, against the
# strips' 82-92%).
ICON_THRESHOLD = 30


def strip_frames(image: Image.Image) -> list[Image.Image]:
    size = image.height
    return [image.crop((i * size, 0, (i + 1) * size, size)) for i in range(image.width // size)]


def pack(frames: list[Image.Image]) -> Image.Image:
    strip = Image.new('RGBA', (frames[0].width * len(frames), frames[0].height))
    for index, frame in enumerate(frames):
        strip.paste(frame, (index * frame.width, 0))
    return strip


def assert_one_bit(image: Image.Image, label: str) -> None:
    """Two colours, binary alpha, no grey — the e-ink contract."""
    a = np.asarray(image.convert('RGBA'))
    opaque = a[:, :, 3] > 0
    colors = {tuple(int(v) for v in c) for c in a[opaque][:, :3]}
    alphas = {int(v) for v in np.unique(a[:, :, 3])}
    if colors != {(0, 0, 0), (255, 255, 255)}:
        raise AssertionError(f'{label}: expected pure black/white, got {sorted(colors)}')
    if alphas != {0, 255}:
        raise AssertionError(f'{label}: alpha is not binary: {sorted(alphas)}')


def derive_idle(colour: Image.Image, name: str, out_dir: Path, register: bool) -> None:
    frames = [one_bit(frame) for frame in strip_frames(colour)]
    result = pack(frames)
    assert_one_bit(result, f'{name} 1-bit idle')
    out_dir.mkdir(parents=True, exist_ok=True)
    result.save(out_dir / f'{name}.png', optimize=True)
    print(f'{name}: {len(frames)} 1-bit idle frames, {result.width}x{result.height}'
          f' -> {out_dir / f"{name}.png"}')
    if register:
        update_entry('sprites_1bit', name, {
            'path': f'pixellab/sprites/1bit/{name}.png',
            'width': result.width,
            'height': result.height,
            'frames': len(frames),
            'frameWidth': frames[0].width,
            'frameHeight': frames[0].height,
        })


def binarise(image: Image.Image, threshold: int) -> Image.Image:
    """The pipeline's `one_bit` with an explicit luminance split, alpha intact."""
    a = np.asarray(image.convert('RGBA')).astype(int)
    lum = (a[:, :, 0] * 299 + a[:, :, 1] * 587 + a[:, :, 2] * 114) // 1000
    out = np.zeros(a.shape, np.uint8)
    value = np.where(lum >= threshold, 255, 0)
    out[:, :, 0] = out[:, :, 1] = out[:, :, 2] = value
    out[:, :, 3] = a[:, :, 3]
    return Image.fromarray(out, 'RGBA')


def derive_icon(colour: Image.Image, block: int, out_dir: Path, register: bool,
                threshold: int = ICON_THRESHOLD) -> None:
    """Knight bust on the 40x40 grid, then upscaled to the shipped 160x160."""
    logical = logical_frame(strip_frames(colour)[0], block)
    x0, y0, x1, y1 = (value // block for value in ICON_BUST)
    bust = logical[y0:y1, x0:x1]
    scale = max(1, -(-max(bust.shape[:2]) // ICON_GRID))
    small = reduce_blocks(bust, scale)
    result = upscale(binarise(Image.fromarray(small, 'RGBA'), threshold), ICON_SCALE)
    assert_one_bit(result, 'hero_icon_40')
    out_dir.mkdir(parents=True, exist_ok=True)
    result.save(out_dir / 'hero_icon_40.png', optimize=True)
    ink = float((np.asarray(result)[..., 0] == 0).mean())
    print(f'hero_icon_40: bust {ICON_BUST} at {scale}x -> '
          f'{small.shape[1]}x{small.shape[0]} -> {result.width}x{result.height} '
          f'(threshold {threshold}, {100 * ink:.0f}% ink)')
    if register:
        update_entry('sprites_1bit', 'hero_icon_40', {
            'path': 'pixellab/sprites/1bit/hero_icon_40.png',
            'width': result.width,
            'height': result.height,
            'frames': 1,
            'frameWidth': result.width,
            'frameHeight': result.height,
        })


def update_entry(section: str, name: str, entry: dict) -> None:
    """Rewrite one manifest entry, keeping the file's existing JSON style."""
    data = json.loads(DATA_PATH.read_text(encoding='utf-8'))
    known = name in data[section]
    data[section][name] = {**data[section].get(name, {}), **entry}
    if not known:
        data[section] = dict(sorted(data[section].items()))
    DATA_PATH.write_text(json.dumps(data, indent=2) + '\n', encoding='utf-8')


def from_profile(config: dict, fallback: str,
                 default_block: int) -> tuple[str, int, Path]:
    """(output name, logical block, colour strip path) for a heroes.json profile."""
    prefix = config.get('output_prefix', fallback)
    return prefix, config.get('block_size', default_block), SPRITE_DIR / f'{prefix}.png'


def from_strip(path: str, block: int) -> tuple[str, int, Path]:
    """Same triple for an explicitly named colour strip."""
    strip = Path(path)
    if not strip.is_absolute():
        strip = REPO_ROOT / strip
    return strip.stem, block, strip


def main() -> None:
    parser = argparse.ArgumentParser(
        description=__doc__.splitlines()[0],
        epilog='examples: --hero knight --icon | --all --icon | '
               '--strip assets/pixellab/sprites/hero_mage.png',
    )
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument('--hero', help='profile name in heroes.json')
    source.add_argument('--all', action='store_true', help='every profile in heroes.json')
    source.add_argument('--strip', metavar='PATH', help='colour idle strip to read instead')
    parser.add_argument('--block', type=int, default=2,
                        help='logical block size in source px, for --strip (default 2)')
    parser.add_argument('--icon', action='store_true',
                        help='also rebuild hero_icon_40 from the knight profile')
    parser.add_argument('--icon-threshold', type=int, default=ICON_THRESHOLD,
                        help='luminance split for the bust (default %(default)s)')
    parser.add_argument('--out', type=Path,
                        help='write PNGs here instead of assets/pixellab/sprites/1bit')
    parser.add_argument('--no-manifest', action='store_true',
                        help='do not touch assets/manifest.data.json')
    args = parser.parse_args()

    configs = json.loads(CONFIG_PATH.read_text(encoding='utf-8'))
    out_dir = args.out or ONE_BIT_DIR
    register = not args.no_manifest

    if args.hero or args.all:
        names = sorted(configs) if args.all else [args.hero]
        unknown = [name for name in names if name not in configs]
        if unknown:
            parser.error(f'heroes.json has {sorted(configs)}')
        for name in names:
            hero, _, strip_path = from_profile(configs[name], name, args.block)
            derive_idle(Image.open(strip_path).convert('RGBA'), hero, out_dir, register)
    else:
        hero, _, strip_path = from_strip(args.strip, args.block)
        derive_idle(Image.open(strip_path).convert('RGBA'), hero, out_dir, register)

    if args.icon:
        _, block, strip_path = from_profile(configs['knight'], 'knight', args.block)
        derive_icon(Image.open(strip_path).convert('RGBA'), block, out_dir, register,
                    threshold=args.icon_threshold)


if __name__ == '__main__':
    main()
