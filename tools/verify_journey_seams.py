"""Check the exported forest ring; optionally save native/zoomed joins for inspection."""

import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image

PACK = Path(__file__).resolve().parents[1] / 'godot_assets'
ORDER = (1, 2, 8, 4, 5)


def check(output=None):
    if output is not None:
        output.mkdir(parents=True, exist_ok=True)
    tiles = [Image.open(PACK / f'journey/tiles/tile_{i:02}.png').convert('RGBA') for i in ORDER]
    report = {'tiles': {}, 'joins': {}, 'boot_rows': {}}
    errors = []
    for i, left in enumerate(tiles):
        right = tiles[(i + 1) % len(tiles)]
        name = f'{ORDER[i]:02}-{ORDER[(i + 1) % len(tiles)]:02}'
        a = np.asarray(left, dtype=np.int16)
        r, g, b, alpha = a.transpose(2, 0, 1)
        soil = (alpha > 128) & (r > g + 6) & (g >= b - 4) & (r > 25)
        rows = np.flatnonzero(soil.mean(axis=1) > .35)
        soil_y = int(rows[0]) if rows.size else -1
        holes = int((alpha[880:] != 255).sum())
        # An opaque black rectangle isn't earth. The deepest patches must
        # still have variation from the painted stones, not just alpha=255.
        rocks = r[-64:].reshape(64, 8, 128)
        dark, light = np.percentile(rocks, [10, 90], axis=(0, 2))
        contrast = float((light - dark).min())
        report['tiles'][name[:2]] = {'soil_y': soil_y, 'nonopaque_below_880': holes,
                                    'min_deep_soil_contrast': contrast}
        if abs(soil_y - 880) > 4 or holes or contrast < 10:
            errors.append(f'tile {name[:2]}: {report["tiles"][name[:2]]}')

        half = 128
        columns = np.concatenate((a[:, -half:], np.asarray(right)[:, :half]), axis=1)
        premul = columns[..., :3] * (columns[..., 3:] / 255.)
        rgb = np.abs(np.diff(premul, axis=1))
        opacity = np.abs(np.diff(columns[..., 3], axis=1))
        rgb_mae = float(rgb[:, half - 1].mean())
        raw_rgb_mae = float(np.abs(columns[:, half - 1, :3] - columns[:, half, :3]).mean())
        alpha_mae = float(opacity[:, half - 1].mean())
        # Check the whole transition too: moving a hard wall off the cut isn't a fix.
        walls = (opacity > 100) | (rgb.max(axis=2) > 55)
        runs = np.zeros(walls.shape[1], dtype=int)
        longest = 0
        for row in walls:
            runs = (runs + 1) * row
            longest = max(longest, int(runs.max()))
        report['joins'][name] = {'alpha_mae': round(alpha_mae, 3),
                                 'rgb_mae': round(raw_rgb_mae, 3),
                                 'premultiplied_rgb_mae': round(rgb_mae, 3),
                                 'longest_hard_vertical_run': longest}
        if alpha_mae > 10 or rgb_mae > 4 or longest > 36:
            errors.append(f'join {name}: {report["joins"][name]}')
        if output is not None:
            swatch = Image.new('RGBA', (384, 1024), (5, 12, 21, 255))
            swatch.alpha_composite(left.crop((832, 0, 1024, 1024)))
            swatch.alpha_composite(right.crop((0, 0, 192, 1024)), (192, 0))
            swatch = swatch.convert('RGB')
            detail = swatch.crop((64, 768, 320, 1024)).resize((512, 512), Image.Resampling.NEAREST)
            swatch.save(output / f'seam_{name}.png')
            detail.save(output / f'ground_2x_{name}.png')

    for path in sorted((PACK / 'sprites/heroes').glob('hero_*_walk.png')):
        alpha = Image.open(path).convert('RGBA').getchannel('A')
        rows = [alpha.crop((x, 0, x + 256, 256)).getbbox()[3] - 1
                for x in range(0, alpha.width, 256)]
        report['boot_rows'][path.stem] = rows
        if rows != [243] * 8:
            errors.append(f'{path.name}: unexpected walk frame bounds {rows}')
    if len(report['boot_rows']) != 9:
        errors.append('expected nine hero walk strips')
    if output is not None:
        (output / 'seam_metrics.json').write_text(json.dumps(report, indent=2) + '\n')
    for join, metrics in report['joins'].items():
        print(f'{join}: alpha MAE {metrics["alpha_mae"]:.3f}, '
              f'premultiplied RGB MAE {metrics["premultiplied_rgb_mae"]:.3f}, '
              f'max hard vertical run {metrics["longest_hard_vertical_run"]} px')
    print(f'{len(tiles)} tiles, {len(report["boot_rows"])} walk strips')
    if errors:
        raise SystemExit('\n'.join(errors))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, help='directory for PNG inspection strips and metrics')
    check(parser.parse_args().output)
