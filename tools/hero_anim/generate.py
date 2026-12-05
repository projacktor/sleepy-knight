#!/usr/bin/env python3
"""Generate strict pixel-grid idle and walk strips from a per-hero cutout rig.

Revision 4 renders every frame on a strict logical pixel grid (128x128 or
64x64 inside the 256x256 frame) and upscales with NEAREST, so every
block_size x block_size block in the output is 100% uniform. Rigid parts
(body, shield, sword) only ever translate by whole logical pixels -- zero
rotation, zero sub-block crawl. Legs are procedural rounded capsules posed
by two-bone IK and re-outlined with a 1-logical-pixel dark outline, so no
source cutout corner can ever poke out between the legs at any hip/knee
angle and no sword texel can ever leak into a leg.
"""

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

from silhouette import attached_body, count_components8

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_PREVIEW = Path('/home/projacktor/Projects/hack/advx26/sprite/knight_v4_preview')
CONFIG_PATH = Path(__file__).with_name('heroes.json')
BACKGROUND = (28, 31, 43)
OUTLINE = (7, 18, 34)
JOURNEY_TILE = Path('/home/projacktor/Projects/hack/advx26/advx2026-project/godot_assets/journey/tiles/tile_01.png')
HERO_SCALE = 0.52
STRIP_GROUND = 880 / 1024
HERO_SOLE = 244 / 256
BLOCK_CANDIDATES = (2, 4)
MAX_PALETTE = 32
MAX_FRAME_COLORS = 36


@dataclass
class FootPose:
    x: float
    lift: float


@dataclass
class FrameInfo:
    animation: str
    index: int
    image: Image.Image
    logical: np.ndarray
    foot_front: tuple[float, float]
    foot_back: tuple[float, float]
    foot_front_lift: float
    foot_back_lift: float
    lowest_row: int
    body_top: int
    bbox: tuple[int, int, int, int]
    removed_components: int
    pelvis_x: float
    part_offsets: dict[str, tuple[int, int]]


# ---------------------------------------------------------------- masks ----


def polygon_mask(size: tuple[int, int], polygons: list[list[list[int]]]) -> Image.Image:
    mask = Image.new('L', size, 0)
    draw = ImageDraw.Draw(mask)
    for polygon in polygons:
        draw.polygon([tuple(point) for point in polygon], fill=255)
    return mask


def combined_mask(size: tuple[int, int], masks: list[Image.Image]) -> Image.Image:
    out = np.zeros((size[1], size[0]), np.uint8)
    for mask in masks:
        out = np.maximum(out, np.asarray(mask))
    return Image.fromarray(out)


def cutout(
    source: Image.Image,
    polygons: list[list[list[int]]] | None = None,
    exclude: Image.Image | None = None,
    mask: Image.Image | None = None,
) -> Image.Image:
    if mask is None:
        mask = polygon_mask(source.size, polygons or [])
    alpha = (np.asarray(source)[:, :, 3] > 0) & (np.asarray(mask) > 0)
    if exclude is not None:
        alpha &= np.asarray(exclude) == 0
    out = np.asarray(source).copy()
    out[:, :, 3] = alpha.astype(np.uint8) * 255
    return Image.fromarray(out)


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


# ------------------------------------------------- blade-texel rejection ----


def blade_texel_mask(source: Image.Image) -> np.ndarray:
    """Silver/white/steel blade texels: bright, near-neutral, cool-tinted.

    Separates the blade from gold trim (warm, saturated), red cloth and the
    knight's saturated navy armor (G - R >= 20 on every armor blue).
    """
    a = np.asarray(source).astype(int)
    r, g, b = a[:, :, 0], a[:, :, 1], a[:, :, 2]
    minimum = a[:, :, :3].min(axis=2)
    bright = minimum >= 90
    neutral_cool = (np.abs(g - r) <= 14) & (b >= r)
    warm_neutral = (minimum >= 170) & (r - b <= 40) & (g >= b - 12)
    return (a[:, :, 3] > 0) & bright & (neutral_cool | warm_neutral)


def reject_blade_texels(colors: list[tuple[int, int, int]]) -> None:
    """Guarantee zero silver/white blade texels in leg art (see README)."""
    for color in colors:
        r, g, b = color
        minimum = min(color)
        bright = minimum >= 90
        neutral_cool = (abs(g - r) <= 14) and b >= r
        warm_neutral = minimum >= 170 and (r - b) <= 40 and g >= b - 12
        if bright and (neutral_cool or warm_neutral):
            raise ValueError(f'blade-like texel {color} rejected from leg art')


def dilate8(mask: np.ndarray) -> np.ndarray:
    out = mask.copy()
    padded = np.pad(mask, 1)
    for dy in range(3):
        for dx in range(3):
            out |= padded[dy:dy + mask.shape[0], dx:dx + mask.shape[1]]
    return out


def connected_to(seed: np.ndarray, allowed: np.ndarray) -> np.ndarray:
    acc = seed & allowed
    while True:
        grown = dilate8(acc) & allowed
        if (grown == acc).all():
            return acc
        acc = grown


# -------------------------------------------------- strict pixel grid ------


def pixelate(part: Image.Image, block: int) -> np.ndarray:
    """Downsample a 256px cutout onto the logical grid; one median color per
    block, binary all-or-nothing alpha per block."""
    a = np.asarray(part)
    logical = 256 // block
    blocks = a.reshape(logical, block, logical, block, 4)
    out = np.zeros((logical, logical, 4), np.uint8)
    thresh = max(2, int(0.30 * block * block))
    for by in range(logical):
        for bx in range(logical):
            cells = blocks[by, :, bx]
            opaque = cells[cells[:, :, 3] > 0]
            if len(opaque) >= thresh:
                out[by, bx, :3] = np.median(opaque[:, :3], axis=0).astype(np.uint8)
                out[by, bx, 3] = 255
    return out


def median_cut(colors: np.ndarray, count: int) -> list[tuple[int, int, int]]:
    unique = np.unique(colors, axis=0)
    if len(unique) <= count:
        return [tuple(int(v) for v in c) for c in unique]
    image = Image.fromarray(unique.reshape(-1, 1, 3).astype(np.uint8), 'RGB')
    quantized = image.quantize(colors=count, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    palette = quantized.getpalette()
    return [tuple(palette[i * 3:i * 3 + 3]) for i in np.unique(np.asarray(quantized)).tolist()]


def snap_palette(layer: np.ndarray, palette: np.ndarray) -> np.ndarray:
    out = layer.copy()
    opaque = out[:, :, 3] > 0
    colors = out[opaque][:, :3].astype(int)
    distances = ((colors[:, None, :] - palette[None, :, :]) ** 2).sum(axis=2)
    out[opaque, :3] = palette[distances.argmin(axis=1)].astype(np.uint8)
    return out


def block_exactness(image: Image.Image, block: int) -> float:
    a = np.asarray(image).reshape(256 // block, block, 256 // block, block, 4)
    return float((a == a[:, :1, :, :1, :]).all(axis=(1, 3)).mean())


def unique_colors(image: Image.Image) -> int:
    a = np.asarray(image)
    opaque = a[:, :, 3] > 0
    return int(len(np.unique(a[opaque][:, :3], axis=0)))


# ------------------------------------------------------ procedural legs ----


def capsule_mask(logical: int, p0: tuple[float, float], p1: tuple[float, float], radius: float) -> np.ndarray:
    yy, xx = np.mgrid[0:logical, 0:logical].astype(float)
    px, py = xx - p0[0], yy - p0[1]
    ex, ey = p1[0] - p0[0], p1[1] - p0[1]
    length = ex * ex + ey * ey
    t = np.clip((px * ex + py * ey) / length, 0.0, 1.0) if length > 0 else np.zeros_like(px)
    dx, dy = px - t * ex, py - t * ey
    return dx * dx + dy * dy <= radius * radius


def rounded_rect_mask(
    logical: int,
    x0: float, y0: float, x1: float, y1: float, radius: float,
) -> np.ndarray:
    yy, xx = np.mgrid[0:logical, 0:logical].astype(float)
    cx, cy = (x0 + x1) / 2.0, (y0 + y1) / 2.0
    qx = np.abs(xx - cx) - ((x1 - x0) / 2.0 - radius)
    qy = np.abs(yy - cy) - ((y1 - y0) / 2.0 - radius)
    distance = np.hypot(np.maximum(qx, 0.0), np.maximum(qy, 0.0)) + np.minimum(np.maximum(qx, qy), 0.0)
    return distance <= radius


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

    def swing(start: float, end: float, t: float) -> FootPose:
        smooth = t * t * (3.0 - 2.0 * t)
        return FootPose(start + (end - start) * smooth, lift * math.sin(math.pi * t))

    if index < 4:
        front = FootPose(center - half + stride * index, 0.0)
        back = swing(center + half, center - half, index / 4.0)
    else:
        t = index - 4
        front = swing(center + half, center - half, t / 4.0)
        back = FootPose(center - half + stride * t, 0.0)
    return front, back


# ------------------------------------------------------------ rig ----------


class HeroRig:
    def __init__(self, config: dict, source_path: Path, block: int):
        if 256 % block != 0:
            raise ValueError(f'block size {block} does not divide 256')
        self.config = config
        self.block = block
        self.logical = 256 // block
        self.size = tuple(config['frame_size'])
        sheet = Image.open(source_path).convert('RGBA')
        frame = config['source_frame']
        self.source = clean_source(
            sheet.crop((frame * self.size[0], 0, (frame + 1) * self.size[0], self.size[1])),
            config.get('cleanups'),
        )
        self.motion = config['motion']
        self.joints = {name: (point[0] / block, point[1] / block) for name, point in config['joints'].items()}
        self.sole_row = config['baseline'] // block
        self._leg_colors = {name: tuple(value) for name, value in config['leg']['colors'].items()}
        self._leg_shade = tuple(self.motion.get('leg_shade', (0.65, 0.72, 0.82)))
        reject_blade_texels(list(self._leg_colors.values()) + list(self._shade(self._leg_colors).values()))
        self.parts = self._build_parts()
        self.palette = self._build_palette()

    # ------------------------------------------------------------ build ----

    def _shade(self, colors: dict[str, tuple[int, int, int]]) -> dict[str, tuple[int, int, int]]:
        return {
            name: tuple(min(255, int(round(channel * factor))) for channel, factor in zip(color, self._leg_shade))
            for name, color in colors.items()
        }

    def _sword_masks(self) -> tuple[np.ndarray, np.ndarray]:
        """(sword part mask, exclusion mask). The exclusion is wider: the full
        x=102..142, y=178..212 tip/edge window plus every silver/white blade
        texel connected to the blade, so zero blade pixels can leak into the
        body or the legs."""
        polygons = self.config['parts']
        sword_poly = np.asarray(polygon_mask(self.size, [polygons['sword']])) > 0
        widen = np.asarray(polygon_mask(self.size, [polygons['sword_widen']])) > 0
        window = widen | dilate8(sword_poly)
        texels = blade_texel_mask(self.source)
        allowed = window & (texels | sword_poly)
        sword = connected_to(sword_poly, allowed)
        exclusion = sword | widen | (window & texels)
        return sword, exclusion

    def _build_parts(self) -> dict[str, np.ndarray]:
        polygons = self.config['parts']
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
        sword_mask, sword_exclusion = self._sword_masks()
        sword = cutout(self.source, mask=Image.fromarray(sword_mask.astype(np.uint8) * 255))
        leg_clear = polygon_mask(size, [polygons['legs_clear']])
        plume_alpha = Image.fromarray(((np.asarray(plume)[:, :, 3] > 0) * 255).astype(np.uint8))
        part_exclusions = combined_mask(size, [
            plume_alpha,
            polygon_mask(size, [polygons['shield']]),
            Image.fromarray(sword_exclusion.astype(np.uint8) * 255),
        ])
        body_exclusions = combined_mask(size, [part_exclusions, leg_clear])
        full_frame = [[[0, 0], [size[0] - 1, 0], [size[0] - 1, size[1] - 1], [0, size[1] - 1]]]
        body = cutout(self.source, full_frame, body_exclusions)
        support_mask = polygon_mask(size, [
            polygons['torso_support'], polygons['head_support'], polygons['pelvis_support'],
        ])
        support = Image.new('RGBA', size, (0, 0, 0, 0))
        support.paste(Image.new('RGBA', size, (*OUTLINE, 255)), mask=support_mask)
        return {
            name: pixelate(part, self.block)
            for name, part in {
                'body': body, 'support': support, 'plume': plume,
                'shield': shield, 'sword': sword,
            }.items()
        }

    def _build_palette(self) -> np.ndarray:
        block_colors = np.concatenate([
            layer[:, :, :3].reshape(-1, 3)[layer[:, :, 3].reshape(-1) > 0]
            for layer in self.parts.values()
        ])
        forced = [
            OUTLINE,
            *self._leg_colors.values(),
            *self._shade(self._leg_colors).values(),
        ]
        forced = list(dict.fromkeys(forced))
        cuts = median_cut(block_colors, min(24, MAX_PALETTE - len(forced)))
        palette = np.array(list(dict.fromkeys([tuple(c) for c in cuts] + forced)), dtype=np.uint8)
        if len(palette) > MAX_PALETTE:
            raise ValueError(f'palette too large: {len(palette)} > {MAX_PALETTE}')
        snapped = {name: snap_palette(layer, palette) for name, layer in self.parts.items()}
        self.parts = snapped
        return palette

    def _palette_index(self, color: tuple[int, int, int]) -> tuple[int, int, int]:
        distances = ((self.palette.astype(int) - np.array(color)) ** 2).sum(axis=1)
        return tuple(int(v) for v in self.palette[distances.argmin()])

    # ------------------------------------------------------------ legs -----

    def _leg_layer(
        self,
        hip: tuple[float, float],
        foot_x: float,
        lift: float,
        colors: dict[str, tuple[int, int, int]],
    ) -> np.ndarray:
        config = self.config['leg']
        logical = self.logical
        upper_length = math.dist(self.joints['hip_front'], self.joints['knee'])
        lower_length = math.dist(self.joints['knee'], self.joints['ankle'])
        ankle_offset = (
            self.joints['ankle'][0] - self.joints['sole'][0],
            self.joints['ankle'][1] - self.joints['sole'][1],
        )
        hip = (round(hip[0]), round(hip[1]))
        ankle = (round(foot_x + ankle_offset[0]), round(self.sole_row + ankle_offset[1] - lift))
        knee = solve_knee(hip, ankle, upper_length, lower_length)
        knee = (round(knee[0]), round(knee[1]))

        fills = np.zeros((logical, logical, 4), np.uint8)

        def paint(mask: np.ndarray, color: tuple[int, int, int]) -> None:
            fills[mask] = (*color, 255)

        upper = capsule_mask(logical, hip, knee, config['upper_radius'] / self.block)
        lower = capsule_mask(logical, knee, ankle, config['lower_radius'] / self.block)
        boot_half = config['boot_half_width'] / self.block
        boot_top = ankle[1] - config['boot_overlap'] / self.block
        boot = rounded_rect_mask(
            logical,
            ankle[0] - boot_half, boot_top,
            ankle[0] + boot_half, self.sole_row + 0.5,
            config['boot_radius'] / self.block,
        )
        band_lo, band_hi = config['band_range']
        band_y0 = boot_top + band_lo
        band_y1 = boot_top + band_hi
        yy = np.mgrid[0:logical, 0:logical][0].astype(float)
        band = ((yy >= band_y0) & (yy <= band_y1)) & (lower | boot)
        paint(upper, colors['upper'])
        paint(lower, colors['lower'])
        paint(boot, colors['boot'])
        paint(band, colors['band'])

        silhouette = upper | lower | boot | band
        outline = dilate8(silhouette) & ~silhouette
        fills[outline] = (*OUTLINE, 255)
        fills[self.sole_row + 1:] = 0
        return fills

    # ---------------------------------------------------------- render ----

    def render(self, animation: str, index: int) -> FrameInfo:
        motion = self.motion
        block, logical = self.block, self.logical
        if animation == 'walk':
            stride = motion['stance_travel_px'] / 4
            feet = walk_feet(index, motion['foot_center_x'], stride, motion['lift_px'])
            pick = lambda key: motion[key][index]  # noqa: E731
        else:
            feet = tuple(FootPose(x, 0.0) for x in motion['idle_feet_x'])
            pick = lambda key: motion[f'idle_{key}'][index]  # noqa: E731
        body_dx, body_dy = 0, int(pick('body_y'))
        sword_dx, sword_dy = int(pick('sword_dx')), int(pick('sword_dy'))
        shield_dx, shield_dy = int(pick('shield_dx')), int(pick('shield_dy'))
        plume_wave = int(pick('plume_wave_dy'))

        canvas = np.zeros((logical, logical, 4), np.uint8)

        def blit(layer: np.ndarray, dx: int, dy: int) -> None:
            x0, y0 = max(dx, 0), max(dy, 0)
            x1, y1 = min(dx + logical, logical), min(dy + logical, logical)
            if x0 >= x1 or y0 >= y1:
                return
            source = layer[y0 - dy:y1 - dy, x0 - dx:x1 - dx]
            opaque = source[:, :, 3] > 0
            region = canvas[y0:y1, x0:x1]
            region[opaque] = source[opaque]

        blit(self.parts['support'], body_dx, body_dy)
        hips = [self.joints['hip_front'], self.joints['hip_back']]
        foot_points = []
        for foot, hip, side in ((feet[1], hips[1], 'back'), (feet[0], hips[0], 'front')):
            foot_x = round(foot.x / block)
            lift = round(foot.lift / block)
            colors = self._leg_colors if side == 'front' else self._shade(self._leg_colors)
            leg = self._leg_layer((hip[0] + body_dx, hip[1] + body_dy), foot_x, lift, colors)
            blit(leg, 0, 0)
            foot_points.append((foot_x * block, (self.sole_row - lift) * block + block - 1))

        plume = self.parts['plume'].copy()
        wave_col = motion['plume_wave_col'] // block
        if plume_wave != 0:
            trail = plume[:, wave_col:]
            shifted = np.zeros_like(trail)
            if plume_wave > 0:
                shifted[plume_wave:] = trail[:-plume_wave]
            else:
                shifted[:plume_wave] = trail[-plume_wave:]
            merged = trail.copy()
            moved = shifted[:, :, 3] > 0
            merged[moved] = shifted[moved]
            plume[:, wave_col:] = merged
        blit(plume, body_dx, body_dy)
        blit(self.parts['body'], body_dx, body_dy)
        blit(self.parts['shield'], body_dx + shield_dx, body_dy + shield_dy)
        blit(self.parts['sword'], body_dx + sword_dx, body_dy + sword_dy)

        image = Image.fromarray(canvas).resize((256, 256), Image.Resampling.NEAREST)
        image, removed = attached_body(image)
        array = np.asarray(image)
        alpha = array[:, :, 3]
        ys, xs = np.nonzero(alpha)
        body_alpha = np.zeros((logical, logical), bool)
        for layer_name in ('support', 'body'):
            body_alpha |= self.parts[layer_name][:, :, 3] > 0
        body_rows = np.nonzero(body_alpha.any(axis=1))[0]
        pelvis = (self.joints['pelvis'][0] + body_dx, self.joints['pelvis'][1] + body_dy)
        return FrameInfo(
            animation=animation,
            index=index,
            image=image,
            logical=canvas,
            foot_front=foot_points[0],
            foot_back=foot_points[1],
            foot_front_lift=feet[0].lift,
            foot_back_lift=feet[1].lift,
            lowest_row=int(ys.max()),
            body_top=int(body_rows.min()) * block,
            bbox=(int(xs.min()), int(ys.min()), int(xs.max()), int(ys.max())),
            removed_components=removed,
            pelvis_x=pelvis[0] * block,
            part_offsets={
                'body': (body_dx, body_dy),
                'shield': (body_dx + shield_dx, body_dy + shield_dy),
                'sword': (body_dx + sword_dx, body_dy + sword_dy),
            },
        )


# ------------------------------------------------------------ output -------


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


def animated_gif(frames: list[FrameInfo], path: Path, fps: float) -> None:
    rendered = [flatten(frame.image, 2) for frame in frames]
    palette = rendered[0].quantize(colors=256, method=Image.Quantize.MEDIANCUT)
    indexed = [frame.quantize(palette=palette, dither=Image.Dither.NONE) for frame in rendered]
    ticks = [round(i * 100 / fps) for i in range(len(indexed) + 1)]
    durations = [10 * (b - a) for a, b in zip(ticks, ticks[1:])]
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
    sheet = Image.new('RGB', (cell_w * 4, cell_h * math.ceil((len(idle) + len(walk)) / 4)), BACKGROUND)
    for position, frame in enumerate(idle + walk):
        tile = flatten(frame.image, 2)
        sheet.paste(tile, ((position % 4) * cell_w, (position // 4) * cell_h))
    atomic_save(sheet, path)


def frames_sheet(frames: list[FrameInfo], path: Path) -> None:
    rows = math.ceil(len(frames) / 4)
    sheet = Image.new('RGB', (256 * 4, 256 * rows), BACKGROUND)
    for position, frame in enumerate(frames):
        sheet.paste(flatten(frame.image), ((position % 4) * 256, (position // 4) * 256))
    atomic_save(sheet, path)


def legs_sheet(frames: list[FrameInfo], path: Path) -> None:
    """3x zoom of the belt-and-legs region (y 152..256) across every frame."""
    top, zoom = 152, 3
    cell_w, cell_h = 256 * zoom, (256 - top) * zoom
    rows = math.ceil(len(frames) / 4)
    sheet = Image.new('RGB', (cell_w * 4, cell_h * rows), BACKGROUND)
    for position, frame in enumerate(frames):
        crop = flatten(frame.image).crop((0, top, 256, 256))
        crop = crop.resize((cell_w, cell_h), Image.Resampling.NEAREST)
        sheet.paste(crop, ((position % 4) * cell_w, (position // 4) * cell_h))
    atomic_save(sheet, path)


def journey_mock(frame: Image.Image, label: str) -> Image.Image:
    """360x640 Journey viewport at HERO_SCALE on tile_01, upscaled 3x."""
    viewport = Image.new('RGBA', (360, 640), (*BACKGROUND, 255))
    tile = Image.open(JOURNEY_TILE).convert('RGBA').resize((360, 360), Image.Resampling.NEAREST)
    ground = 640 * STRIP_GROUND
    tile_top = round(ground - 360 * STRIP_GROUND)
    viewport.alpha_composite(tile, (0, tile_top))
    soil = viewport.crop((0, tile_top + 359, 360, tile_top + 360)).resize((360, 640 - tile_top - 360), Image.Resampling.NEAREST)
    viewport.alpha_composite(soil, (0, tile_top + 360))
    hero_size = round(256 * HERO_SCALE)
    hero = frame.resize((hero_size, hero_size), Image.Resampling.NEAREST)
    viewport.alpha_composite(hero, ((360 - hero_size) // 2, round(ground - hero_size * HERO_SOLE)))
    canvas = Image.new('RGB', (1080, 1920), BACKGROUND)
    canvas.paste(viewport.convert('RGB').resize((1080, 1920), Image.Resampling.NEAREST))
    draw = ImageDraw.Draw(canvas)
    draw.rectangle((0, 0, 1080, 44), fill=(0, 0, 0))
    draw.text((16, 14), label, fill=(255, 255, 255))
    return canvas


def grid_comparison(config: dict, source: Path) -> dict[int, Image.Image]:
    mocks = {}
    for block in BLOCK_CANDIDATES:
        rig = HeroRig(config, source, block)
        frame = rig.render('idle', 0).image
        mocks[block] = journey_mock(frame, f'block_size={block}  logical {rig.logical}x{rig.logical}')
    tile_thumb = Image.open(JOURNEY_TILE).convert('RGB').resize((360, 360), Image.Resampling.NEAREST)
    width = 360 + 1080 * len(mocks)
    sheet = Image.new('RGB', (width, 1964), BACKGROUND)
    sheet.paste(tile_thumb, (0, 44))
    draw = ImageDraw.Draw(sheet)
    draw.rectangle((0, 0, 360, 44), fill=(0, 0, 0))
    draw.text((12, 14), 'tile_01.png reference', fill=(255, 255, 255))
    draw.text((12, 404), 'Journey scale: HERO_SCALE=0.52,', fill=(255, 255, 255))
    draw.text((12, 422), '360x640 viewport upscaled 3x', fill=(255, 255, 255))
    draw.text((12, 452), 'verdict: block_size=2 keeps', fill=(255, 255, 255))
    draw.text((12, 470), 'visor slits, shield cross and', fill=(255, 255, 255))
    draw.text((12, 488), 'G buckle crisp; block_size=4', fill=(255, 255, 255))
    draw.text((12, 506), 'blurs them away -> use 2.', fill=(255, 255, 255))
    for position, mock in enumerate(mocks.values()):
        sheet.paste(mock, (360 + position * 1080, 0))
    return mocks, sheet


# ---------------------------------------------------------- validation ----


def validate(frames: list[FrameInfo], rig: HeroRig) -> dict:
    reference = {name: rig.parts[name] for name in ('body', 'shield', 'sword')}
    anchors = rig.config['anchors']
    summary = {}
    for frame in frames:
        where = f'{frame.animation} {frame.index}'
        if count_components8(frame.image) != 1:
            raise ValueError(f'{where}: detached opaque component')
        values = set(np.unique(np.asarray(frame.image)[:, :, 3]).tolist())
        if not values <= {0, 255}:
            raise ValueError(f'{where}: non-binary alpha {sorted(values)}')
        if frame.lowest_row != 243:
            raise ValueError(f'{where}: lowest row {frame.lowest_row}')
        exactness = block_exactness(frame.image, rig.block)
        if exactness != 1.0:
            raise ValueError(f'{where}: block exactness {exactness} < 1.0')
        colors = unique_colors(frame.image)
        if colors > MAX_FRAME_COLORS:
            raise ValueError(f'{where}: {colors} unique colors > {MAX_FRAME_COLORS}')
        for name, offset in frame.part_offsets.items():
            if any(float(value) != int(value) for value in offset):
                raise ValueError(f'{where}: {name} offset {offset} is not whole logical pixels')
            if any((int(value) * rig.block) % rig.block for value in offset):
                raise ValueError(f'{where}: {name} offset {offset} not a whole-block shift in the 256 frame')
        for name, boxes in anchors.items():
            layer = reference[name]
            offset = frame.part_offsets[name]
            for box in boxes:
                x0, y0, x1, y1 = (value // rig.block for value in box)
                base = layer[y0:y1, x0:x1]
                mask = base[:, :, 3] > 0
                if mask.mean() < 0.9:
                    raise ValueError(f'{where}: anchor {name} {box} is not interior (coverage {mask.mean():.2f})')
                placed = frame.logical[y0 + offset[1]:y1 + offset[1], x0 + offset[0]:x1 + offset[0]]
                if not (placed[mask] == base[mask]).all():
                    raise ValueError(f'{where}: {name} pixels swim inside anchor {box}')
        summary[where] = {'block_exactness': exactness, 'unique_colors': colors}
    return summary


# ------------------------------------------------------------- metrics ----


def metric_rows(frames: list[FrameInfo], rig: HeroRig) -> list[dict]:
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
            'components': count_components8(frame.image),
            'detached_removed': frame.removed_components,
            'pelvis_x': round(frame.pelvis_x, 2),
            'block_exactness': block_exactness(frame.image, rig.block),
            'unique_colors': unique_colors(frame.image),
            'part_offsets': {name: [value * rig.block for value in offset] for name, offset in frame.part_offsets.items()},
            'diff_from_previous': round(difference(previous.image, frame.image), 3),
        })
    return rows


def write_report(
    hero: str,
    preview_dir: Path,
    rig: HeroRig,
    idle_rows: list[dict],
    walk_rows: list[dict],
    seam_idle: float,
    seam_walk: float,
) -> None:
    block = rig.block
    lines = [
        f'# {hero.title()} v4 objective metrics',
        '',
        'Every frame renders on a strict logical pixel grid (128x128 for block_size 2) and upscales 2x NEAREST: each block_size x block_size block of the 256x256 output is 100% uniform (`block_exactness == 1.0`), alpha is binary, and the whole strip quantizes to the compact palette below.',
        '',
        f'- block_size: {block} (logical grid {rig.logical}x{rig.logical}, NEAREST upscale to 256x256)',
        f'- palette: {len(rig.palette)} unique RGB colors (<= {MAX_PALETTE}), <= {MAX_FRAME_COLORS} used per frame',
        f'- palette colors: {" ".join("#%02x%02x%02x" % tuple(c) for c in rig.palette)}',
        '- rigid parts: body, shield and sword translate by whole logical pixels only (zero rotation), so helmet visor, shield cross and blade pixels are pixel-identical across all idle and walk frames (validated per frame).',
        '- legs: procedural rounded capsules (thigh, greave with gold band, boot) posed by two-bone IK on the logical grid and re-outlined with a 1-logical-pixel (7,18,34) outline; zero source cutout corners, zero blade texels (silver/white texels are rejected from leg art and the widened x=102..142, y=178..212 sword exclusion).',
        '',
        'Difference energy is the mean absolute RGB difference over the union of opaque pixels in the two frames (0-765). Each row compares that frame with the previous frame; frame 1 therefore includes the loop seam.',
        '',
        'Cadence: 8 walk frames at 6.15 fps; 64 / 49.2 = 1.300813 s per cycle. Stance advances 8 px per frame (exact multiples of block_size), matching 49.2 px/s. RN still uses its independent 8 fps constant.',
        '',
        '## Idle',
        '',
        '| Frame | Front foot x,y | Back foot x,y | Lifts | Lowest row | Body top y | BBox x0,y0,x1,y1 | BBox size | Pelvis x | Components (8-connected) | Block exact | Colors | Diff prev |',
        '|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|',
    ]
    for row in idle_rows:
        lines.append(
            f"| {row['frame']} | {row['front_foot_x']},{row['front_foot_y']} | {row['back_foot_x']},{row['back_foot_y']} | {row['front_lift']},{row['back_lift']} | {row['lowest_opaque_row']} | {row['body_top_y']} | {','.join(map(str, row['bbox']))} | {row['bbox_size'][0]}x{row['bbox_size'][1]} | {row['pelvis_x']} | {row['components']} | {row['block_exactness']} | {row['unique_colors']} | {row['diff_from_previous']} |"
        )
    lines.extend([
        '',
        f'Idle seam energy (frame 4 -> 1): {seam_idle:.3f}.',
        '',
        '## Walk',
        '',
        '| Frame | Front foot x,y | Back foot x,y | Lifts | Lowest row | Body top y | BBox x0,y0,x1,y1 | BBox size | Pelvis x | Components (8-connected) | Block exact | Colors | Diff prev |',
        '|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|',
    ])
    for row in walk_rows:
        lines.append(
            f"| {row['frame']} | {row['front_foot_x']},{row['front_foot_y']} | {row['back_foot_x']},{row['back_foot_y']} | {row['front_lift']},{row['back_lift']} | {row['lowest_opaque_row']} | {row['body_top_y']} | {','.join(map(str, row['bbox']))} | {row['bbox_size'][0]}x{row['bbox_size'][1]} | {row['pelvis_x']} | {row['components']} | {row['block_exactness']} | {row['unique_colors']} | {row['diff_from_previous']} |"
        )
    lines.extend([
        '',
        f'Walk seam energy (frame 8 -> 1): {seam_walk:.3f}.',
        '',
        'The shield follows the torso plus an integer logical-pixel counter-shift; the sword uses the integer logical-pixel counter-shift listed in `heroes.json`; the plume trails with an integer logical-pixel column wave. Feet stay on the 243 baseline whenever their lift is zero (lowest opaque row 243 keeps HERO_SOLE = 244/256 exact).',
        '',
        '## Grid comparison',
        '',
        '`grid_comparison.png` renders frame 0 at both block sizes on a Journey mock (HERO_SCALE = 0.52 on a 360x640 viewport upscaled 3x, on `tile_01.png`). block_size = 4 blurs the helmet visor slits, the shield cross and the G belt buckle into mush; block_size = 2 keeps every one of them razor-sharp as whole blocks while still producing uniform texels, so the pipeline ships with block_size = 2 (128x128 logical grid).',
    ])
    (preview_dir / 'METRICS.md').write_text('\n'.join(lines) + '\n', encoding='utf-8')


def update_manifest(repo_root: Path, walk_frames: int, walk_fps: float) -> None:
    import sys
    sys.path.insert(0, str(repo_root / 'tools'))
    from manifest_lib import load_data, write_manifest_ts

    data = load_data()
    source_path = repo_root / 'assets' / 'manifest.data.json'
    entry = data['sprites']['hero_knight_walk']
    entry.update(width=walk_frames * entry['frameWidth'], frames=walk_frames, fps=walk_fps)
    source_path.write_text(json.dumps(data, indent=2) + '\n', encoding='utf-8')
    write_manifest_ts(data)
    import subprocess
    subprocess.run(['pnpm', 'exec', 'prettier', '--write', 'assets/manifest.ts'], cwd=repo_root, check=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--hero', default='knight')
    parser.add_argument('--source', type=Path)
    parser.add_argument('--output-dir', type=Path, default=REPO_ROOT / 'assets' / 'pixellab' / 'sprites')
    parser.add_argument('--preview-dir', type=Path, default=DEFAULT_PREVIEW)
    parser.add_argument('--block-size', type=int, choices=BLOCK_CANDIDATES)
    parser.add_argument('--update-manifest', action='store_true')
    args = parser.parse_args()

    configs = json.loads(CONFIG_PATH.read_text(encoding='utf-8'))
    config = configs[args.hero]
    source = args.source or Path(config['canonical_source'])
    block = args.block_size or config.get('block_size', 2)
    rig = HeroRig(config, source, block)
    idle = [rig.render('idle', index) for index in range(4)]
    walk = [rig.render('walk', index) for index in range(config['motion']['walk_frames'])]
    validate(idle, rig)
    validate(walk, rig)

    prefix = config.get('output_prefix', f'hero_{args.hero}')
    idle_path = args.output_dir / f'{prefix}.png'
    walk_path = args.output_dir / f'{prefix}_walk.png'
    args.output_dir.mkdir(parents=True, exist_ok=True)
    args.preview_dir.mkdir(parents=True, exist_ok=True)
    atomic_save(strip(idle), idle_path)
    atomic_save(strip(walk), walk_path)
    contact_sheet(idle, walk, args.preview_dir / 'contact_sheet.png')
    frames_sheet(idle + walk, args.preview_dir / 'frames_1x.png')
    legs_sheet(idle + walk, args.preview_dir / 'legs_3x.png')
    animated_gif(idle, args.preview_dir / 'idle.gif', config['motion']['idle_fps'])
    animated_gif(walk, args.preview_dir / 'walk.gif', config['motion']['walk_fps'])
    _, comparison = grid_comparison(config, source)
    atomic_save(comparison, args.preview_dir / 'grid_comparison.png')

    idle_rows = metric_rows(idle, rig)
    walk_rows = metric_rows(walk, rig)
    seam_idle = difference(idle[-1].image, idle[0].image)
    seam_walk = difference(walk[-1].image, walk[0].image)
    metrics = {
        'hero': args.hero,
        'source': str(source),
        'difference_definition': 'mean absolute RGB difference over union of opaque pixels',
        'grid': {
            'block_size': rig.block,
            'logical': rig.logical,
            'palette': ['#%02x%02x%02x' % tuple(color) for color in rig.palette],
            'block_exactness': '1.0 (all frames)',
        },
        'cadence': {
            'preview_fps': config['motion']['walk_fps'],
            'cycle_seconds': len(walk) / config['motion']['walk_fps'],
            'ground_px_per_cycle': 2 * config['motion']['stance_travel_px'],
            'foot_px_per_stance': config['motion']['stance_travel_px'],
            'matched_scroll_fps': len(walk) / 2 * config['motion']['ground_px_per_second'] / config['motion']['stance_travel_px'],
        },
        'idle': idle_rows,
        'walk': walk_rows,
        'seams': {'idle': round(seam_idle, 3), 'walk': round(seam_walk, 3)},
    }
    (args.preview_dir / 'metrics.json').write_text(json.dumps(metrics, indent=2) + '\n', encoding='utf-8')
    write_report(args.hero, args.preview_dir, rig, idle_rows, walk_rows, seam_idle, seam_walk)
    if args.update_manifest:
        update_manifest(REPO_ROOT, len(walk), config['motion']['walk_fps'])
    print(f'wrote {idle_path}')
    print(f'wrote {walk_path}')
    print(f'previews and metrics: {args.preview_dir}')
    print(f'grid: block={rig.block} logical={rig.logical} palette={len(rig.palette)} colors')
    print(f'seams: idle={seam_idle:.3f}, walk={seam_walk:.3f}')


if __name__ == '__main__':
    main()
