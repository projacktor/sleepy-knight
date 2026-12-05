#!/usr/bin/env python3
"""Generate source-art idle and walk strips from a per-hero cutout rig."""

from __future__ import annotations

import argparse
import json
import math
import os
import tempfile
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

from silhouette import attached_body, components

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_PREVIEW = Path('/home/projacktor/Projects/hack/advx26/sprite/knight_v3_preview')
CONFIG_PATH = Path(__file__).with_name('heroes.json')
BACKGROUND = (28, 31, 43)


@dataclass
class FootPose:
    x: float
    lift: float
    pitch: float


@dataclass
class FrameInfo:
    animation: str
    index: int
    image: Image.Image
    foot_front: tuple[float, float]
    foot_back: tuple[float, float]
    foot_front_lift: float
    foot_back_lift: float
    lowest_row: int
    body_top: int
    bbox: tuple[int, int, int, int]
    removed_components: int
    pelvis_x: float


def polygon_mask(size: tuple[int, int], polygons: list[list[list[int]]]) -> Image.Image:
    mask = Image.new('L', size, 0)
    draw = ImageDraw.Draw(mask)
    for polygon in polygons:
        draw.polygon([tuple(point) for point in polygon], fill=255)
    return mask


def combined_mask(size: tuple[int, int], masks: list[Image.Image]) -> Image.Image:
    out = Image.new('L', size, 0)
    for mask in masks:
        out = Image.fromarray(np.maximum(np.asarray(out), np.asarray(mask)).astype(np.uint8))
    return out


def repair_cutout(part: Image.Image, source: Image.Image, polygons: list[list[list[int]]]) -> Image.Image:
    if not polygons:
        return part
    repair = np.asarray(polygon_mask(part.size, polygons)) > 0
    src = np.asarray(source)
    out = np.array(part)
    valid = (out[:, :, 3] > 0)
    yy, xx = np.nonzero(valid)
    targets = np.argwhere(repair & ~valid & (src[:, :, 3] > 0))
    if len(targets) == 0 or len(xx) == 0:
        return part
    palette = src[yy, xx, :3]
    for y, x in targets:
        distances = (xx - x) ** 2 + (yy - y) ** 2
        nearest = int(np.argmin(distances))
        out[y, x, :3] = palette[nearest]
        out[y, x, 3] = 255
    return Image.fromarray(out)


def cutout(
    source: Image.Image,
    polygons: list[list[list[int]]],
    exclude: Image.Image | None = None,
    repair: list[list[list[int]]] | None = None,
) -> Image.Image:
    mask = np.asarray(polygon_mask(source.size, polygons))
    alpha = (np.asarray(source)[:, :, 3] > 0) & (mask > 0)
    if exclude is not None:
        alpha &= np.asarray(exclude) == 0
    out = np.asarray(source).copy()
    out[:, :, 3] = alpha.astype(np.uint8) * 255
    result = Image.fromarray(out)
    return repair_cutout(result, source, [repair] if repair else [])


def clean_source(source: Image.Image, polygons: list[list[int]] | None) -> Image.Image:
    if not polygons:
        return source
    cleanup = np.asarray(polygon_mask(source.size, [polygons])) > 0
    out = np.asarray(source).copy()
    valid = (out[:, :, 3] > 0) & ~cleanup
    yy, xx = np.nonzero(valid)
    palette = out[yy, xx, :3]
    for y, x in np.argwhere(cleanup & (out[:, :, 3] > 0)):
        nearest = int(np.argmin((xx - x) ** 2 + (yy - y) ** 2))
        out[y, x, :3] = palette[nearest]
    return Image.fromarray(out)


def shaded(source: Image.Image, factors: tuple[float, float, float]) -> Image.Image:
    out = np.asarray(source).copy()
    for channel, factor in enumerate(factors):
        out[:, :, channel] = np.clip(out[:, :, channel].astype(float) * factor, 0, 255).astype(np.uint8)
    return Image.fromarray(out)


def translation(x: float, y: float) -> np.ndarray:
    return np.array([[1.0, 0.0, x], [0.0, 1.0, y], [0.0, 0.0, 1.0]])


def rotation(degrees: float) -> np.ndarray:
    angle = math.radians(degrees)
    c, s = math.cos(angle), math.sin(angle)
    return np.array([[c, -s, 0.0], [s, c, 0.0], [0.0, 0.0, 1.0]])


def rotate_about(pivot: tuple[float, float], degrees: float) -> np.ndarray:
    x, y = pivot
    return translation(x, y) @ rotation(degrees) @ translation(-x, -y)


def body_transform(pivot: tuple[float, float], degrees: float, dx: float, dy: float) -> np.ndarray:
    return translation(dx, dy) @ rotate_about(pivot, degrees)


def bone_transform(
    src0: tuple[float, float],
    src1: tuple[float, float],
    dst0: tuple[float, float],
    dst1: tuple[float, float],
) -> np.ndarray:
    sx, sy = src1[0] - src0[0], src1[1] - src0[1]
    dx, dy = dst1[0] - dst0[0], dst1[1] - dst0[1]
    denominator = sx * sx + sy * sy
    a = (sx * dx + sy * dy) / denominator
    b = (sx * dy - sy * dx) / denominator
    matrix = np.array([[a, -b, 0.0], [b, a, 0.0], [0.0, 0.0, 1.0]])
    return translation(*dst0) @ matrix @ translation(-src0[0], -src0[1])


def apply(matrix: np.ndarray, point: tuple[float, float]) -> tuple[float, float]:
    value = matrix @ np.array([point[0], point[1], 1.0])
    return float(value[0]), float(value[1])


def warp(layer: Image.Image, matrix: np.ndarray) -> Image.Image:
    inverse = np.linalg.inv(matrix)
    coefficients = (
        inverse[0, 0], inverse[0, 1], inverse[0, 2],
        inverse[1, 0], inverse[1, 1], inverse[1, 2],
    )
    return layer.transform(
        layer.size,
        Image.Transform.AFFINE,
        coefficients,
        resample=Image.Resampling.NEAREST,
        fillcolor=(0, 0, 0, 0),
    )


def composite(canvas: Image.Image, layer: Image.Image, matrix: np.ndarray | None = None) -> None:
    canvas.alpha_composite(warp(layer, matrix) if matrix is not None else layer)


def solve_knee(
    hip: tuple[float, float],
    ankle: tuple[float, float],
    upper_length: float,
    lower_length: float,
) -> tuple[float, float]:
    hx, hy = hip
    ax, ay = ankle
    dx, dy = ax - hx, ay - hy
    distance = min(math.hypot(dx, dy), upper_length + lower_length - 0.01)
    distance = max(distance, abs(upper_length - lower_length) + 0.01)
    if math.hypot(dx, dy) > 0:
        scale = distance / math.hypot(dx, dy)
        dx, dy = dx * scale, dy * scale
        ax, ay = hx + dx, hy + dy
    along = (upper_length ** 2 - lower_length ** 2 + distance ** 2) / (2 * distance)
    height = math.sqrt(max(0.0, upper_length ** 2 - along ** 2))
    base_x = hx + along * dx / distance
    base_y = hy + along * dy / distance
    options = [
        (base_x - height * dy / distance, base_y + height * dx / distance),
        (base_x + height * dy / distance, base_y - height * dx / distance),
    ]
    return min(options, key=lambda point: point[0])


def walk_feet(index: int, center: float, stride: float, lift: float) -> tuple[FootPose, FootPose]:
    half = stride * 2.0
    step = stride

    def swing(start: float, end: float, t: float) -> FootPose:
        smooth = t * t * (3.0 - 2.0 * t)
        return FootPose(
            start + (end - start) * smooth,
            lift * math.sin(math.pi * t),
            8.0 * math.sin(2.0 * math.pi * t),
        )

    if index < 4:
        front = FootPose(center - half + step * index, 0.0, 0.0)
        back = swing(center + half, center - half, index / 4.0)
    else:
        t = index - 4
        front = swing(center + half, center - half, t / 4.0)
        back = FootPose(center - half + step * t, 0.0, 0.0)
    return front, back


def render_leg(
    canvas: Image.Image,
    parts: dict[str, Image.Image],
    joints: dict[str, list[int]],
    hip: tuple[float, float],
    foot: FootPose,
) -> tuple[tuple[float, float], tuple[float, float]]:
    upper_length = math.dist(joints['hip_front'], joints['knee'])
    lower_length = math.dist(joints['knee'], joints['ankle'])
    ankle_offset = (
        joints['ankle'][0] - joints['sole'][0],
        joints['ankle'][1] - joints['sole'][1],
    )
    rotated_offset = apply(rotation(foot.pitch), ankle_offset)
    ankle = (foot.x + rotated_offset[0], 243 - foot.lift + rotated_offset[1])
    knee = solve_knee(hip, ankle, upper_length, lower_length)
    composite(canvas, parts['upper'], bone_transform(joints['hip_front'], joints['knee'], hip, knee))
    composite(canvas, parts['lower'], bone_transform(joints['knee'], joints['ankle'], knee, ankle))
    boot_matrix = bone_transform(joints['ankle'], joints['sole'], ankle, (foot.x, 243 - foot.lift))
    composite(canvas, parts['boot'], boot_matrix)
    return apply(boot_matrix, joints['sole']), ankle


class HeroRig:
    def __init__(self, config: dict, source_path: Path):
        self.config = config
        self.size = tuple(config['frame_size'])
        sheet = Image.open(source_path).convert('RGBA')
        frame = config['source_frame']
        self.source = clean_source(
            sheet.crop((frame * self.size[0], 0, (frame + 1) * self.size[0], self.size[1])),
            config.get('cleanups'),
        )
        self.parts = self._build_parts()
        self.motion = config['motion']
        self.joints = config['joints']

    def _build_parts(self) -> dict[str, Image.Image]:
        polygons = self.config['parts']
        repairs = self.config.get('repairs', {})
        size = self.size
        plume = cutout(self.source, [polygons['plume']])
        if self.config.get('plume_color'):
            source_array = np.asarray(self.source)
            red = (
                (source_array[:, :, 0] > 45)
                & (source_array[:, :, 0] > source_array[:, :, 1] * 1.4)
                & (source_array[:, :, 0] > source_array[:, :, 2] * 1.15)
                & (np.asarray(polygon_mask(size, [polygons['plume']])) > 0)
                & (source_array[:, :, 3] > 0)
            )
            plume_mask = Image.fromarray(red.astype(np.uint8) * 255)
            plume_mask = plume_mask.filter(ImageFilter.MaxFilter(5)).filter(ImageFilter.MaxFilter(5))
            plume_array = np.asarray(plume).copy()
            plume_array[:, :, 3] = np.minimum(plume_array[:, :, 3], np.asarray(plume_mask))
            plume = Image.fromarray(plume_array)
        shield = cutout(self.source, [polygons['shield']])
        sword = cutout(self.source, [polygons['sword']])
        leg_clear = polygon_mask(size, [polygons['legs_clear']])
        plume_alpha = Image.fromarray(((np.asarray(plume)[:, :, 3] > 0) * 255).astype(np.uint8))
        part_exclusions = combined_mask(size, [
            plume_alpha,
            polygon_mask(size, [polygons['shield']]),
            polygon_mask(size, [polygons['sword']]),
        ])
        body_exclusions = combined_mask(size, [part_exclusions, leg_clear])
        full_frame = [[[0, 0], [self.size[0] - 1, 0], [self.size[0] - 1, self.size[1] - 1], [0, self.size[1] - 1]]]
        body = cutout(self.source, full_frame, body_exclusions)
        support = Image.new('RGBA', size, (0, 0, 0, 0))
        support_mask = polygon_mask(size, [
            polygons['torso_support'], polygons['head_support'], polygons['pelvis_support'],
        ])
        support_color = Image.new('RGBA', size, (7, 18, 34, 255))
        support.paste(support_color, mask=support_mask)
        front_upper = cutout(self.source, [polygons['front_upper']], part_exclusions, repairs.get('front_upper'))
        front_lower = cutout(self.source, [polygons['front_lower']], part_exclusions, repairs.get('front_lower'))
        front_boot = cutout(self.source, [polygons['front_boot']], part_exclusions)
        return {
            'body': body,
            'support': support,
            'plume': plume,
            'shield': shield,
            'sword': sword,
            'front_upper': front_upper,
            'front_lower': front_lower,
            'front_boot': front_boot,
            'back_upper': shaded(front_upper, (0.65, 0.72, 0.82)),
            'back_lower': shaded(front_lower, (0.65, 0.72, 0.82)),
            'back_boot': shaded(front_boot, (0.65, 0.72, 0.82)),
        }

    def render(self, animation: str, index: int) -> FrameInfo:
        if animation == 'walk':
            stride = self.motion['stance_travel_px'] / 4
            feet = walk_feet(index, self.motion['foot_center_x'], stride, self.motion['lift_px'])
            body_y = self.motion['body_y'][index]
            lean = self.motion['body_lean_deg']
            plume_angle = self.motion['plume_lag_deg'][index]
            sword_angle = self.motion['sword_swing_deg'][index]
        else:
            feet = tuple(FootPose(x, 0.0, 0.0) for x in self.motion['idle_feet_x'])
            body_y = self.motion['idle_body_y'][index]
            lean = self.motion['idle_lean_deg'][index]
            plume_angle = self.motion['idle_plume_deg'][index]
            sword_angle = self.motion['idle_sword_deg'][index]
        body_matrix = body_transform(self.joints['pelvis'], lean, 0.0, body_y)
        plume_matrix = body_matrix @ rotate_about(self.joints['plume'], plume_angle)
        sword_matrix = body_matrix @ rotate_about(self.joints['sword_shoulder'], sword_angle)
        canvas = Image.new('RGBA', self.size, (0, 0, 0, 0))
        hip_front = apply(body_matrix, self.joints['hip_front'])
        hip_back = apply(body_matrix, self.joints['hip_back'])
        back_leg = {name: self.parts[f'back_{name}'] for name in ('upper', 'lower', 'boot')}
        front_leg = {name: self.parts[f'front_{name}'] for name in ('upper', 'lower', 'boot')}
        composite(canvas, self.parts['support'], body_matrix)
        foot_back, _ = render_leg(canvas, back_leg, self.joints, hip_back, feet[1])
        foot_front, _ = render_leg(canvas, front_leg, self.joints, hip_front, feet[0])
        composite(canvas, self.parts['plume'], plume_matrix)
        composite(canvas, self.parts['body'], body_matrix)
        composite(canvas, self.parts['shield'], body_matrix)
        composite(canvas, self.parts['sword'], sword_matrix)
        canvas, removed = attached_body(canvas)
        array = np.asarray(canvas)
        alpha = array[:, :, 3]
        ys, xs = np.nonzero(alpha)
        body_alpha = np.asarray(warp(combined_layer(self.parts['support'], self.parts['body']), body_matrix))[:, :, 3]
        body_ys, _ = np.nonzero(body_alpha)
        pelvis = apply(body_matrix, self.joints['pelvis'])
        return FrameInfo(
            animation=animation,
            index=index,
            image=canvas,
            foot_front=foot_front,
            foot_back=foot_back,
            foot_front_lift=feet[0].lift,
            foot_back_lift=feet[1].lift,
            lowest_row=int(ys.max()),
            body_top=int(body_ys.min()),
            bbox=(int(xs.min()), int(ys.min()), int(xs.max()), int(ys.max())),
            removed_components=removed,
            pelvis_x=pelvis[0],
        )


def combined_layer(first: Image.Image, second: Image.Image) -> Image.Image:
    out = first.copy()
    out.alpha_composite(second)
    return out


def strip(frames: list[FrameInfo]) -> Image.Image:
    out = Image.new('RGBA', (frames[0].image.width * len(frames), frames[0].image.height), (0, 0, 0, 0))
    for index, frame in enumerate(frames):
        out.alpha_composite(frame.image, (index * frame.image.width, 0))
    return out


def difference(first: Image.Image, second: Image.Image) -> float:
    a = np.asarray(first).astype(np.int16)
    b = np.asarray(second).astype(np.int16)
    union = (a[:, :, 3] > 0) | (b[:, :, 3] > 0)
    if not np.any(union):
        return 0.0
    return float(np.abs(a[:, :, :3] - b[:, :, :3]).sum(axis=2)[union].mean())


def atomic_save(image: Image.Image, path: Path, **save_kwargs) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    handle, temporary = tempfile.mkstemp(prefix=f'.{path.name}.', dir=path.parent)
    os.close(handle)
    try:
        image.save(temporary, format='PNG', **save_kwargs)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def flatten(frame: Image.Image, scale: int = 1) -> Image.Image:
    background = Image.new('RGBA', frame.size, (*BACKGROUND, 255))
    background.alpha_composite(frame)
    if scale != 1:
        background = background.resize((frame.width * scale, frame.height * scale), Image.Resampling.NEAREST)
    return background.convert('RGB')


def animated_gif(frames: list[FrameInfo], path: Path, fps: int) -> None:
    rendered = [flatten(frame.image, 2) for frame in frames]
    palette = rendered[0].quantize(colors=256, method=Image.Quantize.MEDIANCUT)
    indexed = [frame.quantize(palette=palette, dither=Image.Dither.NONE) for frame in rendered]
    durations = [120 if index % 2 == 0 else 130 for index in range(len(indexed))] if fps == 8 else round(1000 / fps)
    handle, temporary = tempfile.mkstemp(prefix=f'.{path.name}.', dir=path.parent)
    os.close(handle)
    try:
        indexed[0].save(
            temporary,
            format='GIF',
            save_all=True,
            append_images=indexed[1:],
            duration=durations,
            loop=0,
            disposal=2,
            optimize=False,
        )
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def contact_sheet(idle: list[FrameInfo], walk: list[FrameInfo], path: Path) -> None:
    cell_w, cell_h = 512, 512
    sheet = Image.new('RGB', (cell_w * 4, cell_h * 3), BACKGROUND)
    for position, frame in enumerate(idle + walk):
        tile = flatten(frame.image, 2)
        sheet.paste(tile, ((position % 4) * cell_w, (position // 4) * cell_h))
    atomic_save(sheet, path)


def validate(frames: list[FrameInfo]) -> None:
    for frame in frames:
        alpha = np.asarray(frame.image)[:, :, 3]
        if len(components(frame.image)) != 1:
            raise ValueError(f'{frame.animation} {frame.index + 1}: detached opaque component')
        values = set(np.unique(alpha).tolist())
        if not values <= {0, 255}:
            raise ValueError(f'{frame.animation} {frame.index}: non-binary alpha {sorted(values)}')
        if frame.lowest_row != 243:
            raise ValueError(f'{frame.animation} {frame.index}: lowest row {frame.lowest_row}')


def metric_rows(frames: list[FrameInfo]) -> list[dict]:
    rows = []
    for index, frame in enumerate(frames):
        previous = frames[index - 1] if index else frames[-1]
        rows.append({
            'frame': frame.index + 1,
            'front_foot_x': round(frame.foot_front[0], 2),
            'front_foot_y': round(frame.foot_front[1], 2),
            'back_foot_x': round(frame.foot_back[0], 2),
            'back_foot_y': round(frame.foot_back[1], 2),
            'front_lift': round(frame.foot_front_lift, 2),
            'back_lift': round(frame.foot_back_lift, 2),
            'lowest_opaque_row': frame.lowest_row,
            'body_top_y': frame.body_top,
            'bbox': list(frame.bbox),
            'bbox_size': [frame.bbox[2] - frame.bbox[0] + 1, frame.bbox[3] - frame.bbox[1] + 1],
            'components': len(components(frame.image)),
            'detached_removed': frame.removed_components,
            'pelvis_x': round(frame.pelvis_x, 2),
            'diff_from_previous': round(difference(previous.image, frame.image), 3),
        })
    return rows


def write_report(hero: str, preview_dir: Path, idle_rows: list[dict], walk_rows: list[dict], seam_idle: float, seam_walk: float) -> None:
    lines = [
        f'# {hero.title()} v3 objective metrics',
        '',
        'Difference energy is the mean absolute RGB difference over the union of opaque pixels in the two frames (0–765). Each row compares that frame with the previous frame; frame 1 therefore includes the loop seam.',
        '',
        'Cadence: 8 walk frames at 8 fps = 1.000 s per two-step cycle. Ground travel is 49.2 frame-px/cycle at current scroll speed. This exaggerated gait travels 40 px per stance (80 px/cycle); 4.92 fps locks the boots to current scroll, or use 8 fps with 80 frame-px/s scroll. Previews play at 8 fps.',
        '',
        '## Idle',
        '',
        '| Frame | Front foot x,y | Back foot x,y | Lifts | Lowest row | Body top y | BBox x0,y0,x1,y1 | BBox size | Pelvis x | Components | Diff prev |',
        '|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|',
    ]
    for row in idle_rows:
        lines.append(
            f"| {row['frame']} | {row['front_foot_x']},{row['front_foot_y']} | {row['back_foot_x']},{row['back_foot_y']} | {row['front_lift']},{row['back_lift']} | {row['lowest_opaque_row']} | {row['body_top_y']} | {','.join(map(str, row['bbox']))} | {row['bbox_size'][0]}x{row['bbox_size'][1]} | {row['pelvis_x']} | {row['components']} | {row['diff_from_previous']} |"
        )
    lines.extend([
        '',
        f'Idle seam energy (frame 4 → 1): {seam_idle:.3f}.',
        '',
        '## Walk',
        '',
        '| Frame | Front foot x,y | Back foot x,y | Lifts | Lowest row | Body top y | BBox x0,y0,x1,y1 | BBox size | Pelvis x | Components | Diff prev |',
        '|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|',
    ])
    for row in walk_rows:
        lines.append(
            f"| {row['frame']} | {row['front_foot_x']},{row['front_foot_y']} | {row['back_foot_x']},{row['back_foot_y']} | {row['front_lift']},{row['back_lift']} | {row['lowest_opaque_row']} | {row['body_top_y']} | {','.join(map(str, row['bbox']))} | {row['bbox_size'][0]}x{row['bbox_size'][1]} | {row['pelvis_x']} | {row['components']} | {row['diff_from_previous']} |"
        )
    lines.extend([
        '',
        f'Walk seam energy (frame 8 → 1): {seam_walk:.3f}.',
        '',
        'The shield follows the torso only. The sword arm uses the small counter-phase rotation listed in `heroes.json`. Feet stay on the 243 baseline whenever their lift is zero.',
    ])
    (preview_dir / 'METRICS.md').write_text('\n'.join(lines) + '\n', encoding='utf-8')


def update_manifest(repo_root: Path) -> None:
    import sys
    sys.path.insert(0, str(repo_root / 'tools'))
    from manifest_lib import load_data, write_manifest_ts

    data = load_data()
    source_path = repo_root / 'assets' / 'manifest.data.json'
    raw = json.loads(source_path.read_text(encoding='utf-8'))
    for name, frames in (('hero_knight', 4), ('hero_knight_walk', 8)):
        entry = data['sprites'][name]
        entry.update({
            'width': 256 * frames,
            'height': 256,
            'frames': frames,
            'frameWidth': 256,
            'frameHeight': 256,
        })
        raw['sprites'][name].update({
            'width': 256 * frames,
            'height': 256,
            'frames': frames,
            'frameWidth': 256,
            'frameHeight': 256,
        })
    source_path.write_text(json.dumps(raw, indent=2) + '\n', encoding='utf-8')
    write_manifest_ts(data)
    import subprocess
    subprocess.run(['pnpm', 'exec', 'prettier', '--write', 'assets/manifest.ts'], cwd=repo_root, check=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--hero', default='knight')
    parser.add_argument('--source', type=Path)
    parser.add_argument('--output-dir', type=Path, default=REPO_ROOT / 'assets' / 'pixellab' / 'sprites')
    parser.add_argument('--preview-dir', type=Path, default=DEFAULT_PREVIEW)
    parser.add_argument('--update-manifest', action='store_true')
    args = parser.parse_args()

    configs = json.loads(CONFIG_PATH.read_text(encoding='utf-8'))
    config = configs[args.hero]
    source = args.source or Path(config['canonical_source'])
    rig = HeroRig(config, source)
    idle = [rig.render('idle', index) for index in range(4)]
    walk = [rig.render('walk', index) for index in range(8)]
    validate(idle)
    validate(walk)

    prefix = config.get('output_prefix', f'hero_{args.hero}')
    idle_path = args.output_dir / f'{prefix}.png'
    walk_path = args.output_dir / f'{prefix}_walk.png'
    args.output_dir.mkdir(parents=True, exist_ok=True)
    args.preview_dir.mkdir(parents=True, exist_ok=True)
    atomic_save(strip(idle), idle_path)
    atomic_save(strip(walk), walk_path)
    contact_sheet(idle, walk, args.preview_dir / 'contact_sheet.png')
    animated_gif(idle, args.preview_dir / 'idle.gif', config['motion']['idle_fps'])
    animated_gif(walk, args.preview_dir / 'walk.gif', config['motion']['walk_fps'])

    idle_rows = metric_rows(idle)
    walk_rows = metric_rows(walk)
    seam_idle = difference(idle[-1].image, idle[0].image)
    seam_walk = difference(walk[-1].image, walk[0].image)
    metrics = {
        'hero': args.hero,
        'source': str(source),
        'difference_definition': 'mean absolute RGB difference over union of opaque pixels',
        'cadence': {
            'preview_fps': config['motion']['walk_fps'],
            'cycle_seconds': 1.0,
            'ground_px_per_cycle': config['motion']['ground_px_per_second'],
            'foot_px_per_stance': config['motion']['stance_travel_px'],
            'matched_scroll_fps': 4 * config['motion']['ground_px_per_second'] / config['motion']['stance_travel_px'],
        },
        'idle': idle_rows,
        'walk': walk_rows,
        'seams': {'idle': round(seam_idle, 3), 'walk': round(seam_walk, 3)},
    }
    (args.preview_dir / 'metrics.json').write_text(json.dumps(metrics, indent=2) + '\n', encoding='utf-8')
    write_report(args.hero, args.preview_dir, idle_rows, walk_rows, seam_idle, seam_walk)
    if args.update_manifest:
        update_manifest(REPO_ROOT)
    print(f'wrote {idle_path}')
    print(f'wrote {walk_path}')
    print(f'previews and metrics: {args.preview_dir}')
    print(f'seams: idle={seam_idle:.3f}, walk={seam_walk:.3f}')


if __name__ == '__main__':
    main()
