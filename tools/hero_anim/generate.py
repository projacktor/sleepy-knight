#!/usr/bin/env python3
"""Generate strict pixel-grid idle and walk strips from a per-hero cutout rig.

Revision 7 renders every frame on a strict logical pixel grid (128x128 or
64x64 inside the 256x256 frame) and upscales with NEAREST, so every
block_size x block_size block in the output is 100% uniform. Rigid parts
(body, shield, sword) only ever translate by whole logical pixels -- zero
rotation, zero sub-block crawl. Legs are procedural shaded armor: a straight
thick steel column (thigh and shin within two logical pixels of each other, a
lighter knee plate) into a boot whose top edge reads light toe cap | gold
ankle cuff as wide as the shin | dark heel, with a rounded front-top corner,
a stepped-in heel and a dark sole row grounded on the baseline -- posed by
two-bone IK and re-outlined with a 1-logical-pixel dark outline, so no source cutout corner can ever poke out between the legs at any
hip/knee angle and no sword texel can ever leak into a leg. A lifted boot
pitches gently with the stride around the ankle (toe down/back at kick-off,
toe up on the forward reach) while the planted boot stays flat on the baseline.

Revision 7 also scrubs the shield cutout: the shield polygon is one simple
clockwise loop (no even-odd XOR holes), specular/steel texels clipped in
from the belt/blade mask boundary are painted back to shield field colors
(no white scratch across the shield rim) and every texel below the gold
tip is dropped (no speck under the tip), with a final frame cleanup that
strips any leftover island below the placed shield tip. Validation
asserts zero interior shield holes and that the composited shield pixels
match idle frame 0 in every frame at the placed offset.
"""

from __future__ import annotations

import argparse
import colorsys
import copy
import json
import math
import os
import re
import tempfile
import sys
from collections import deque
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

from silhouette import attached_body, components, count_components8

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_PREVIEW = Path('/home/projacktor/Projects/hack/advx26/sprite/knight_v5_preview')
sys.path.insert(0, str(REPO_ROOT / 'tools'))
import manifest_lib

PROFILE_DIR = Path(__file__).with_name('profiles')
BACKGROUND = (28, 31, 43)
OUTLINE = (7, 18, 34)
JOURNEY_TILE = Path('/home/projacktor/Projects/hack/advx26/advx2026-project/godot_assets/journey/tiles/tile_01.png')
HERO_SCALE = 0.52
STRIP_GROUND = 880 / 1024
HERO_SOLE = 244 / 256
BLOCK_CANDIDATES = (2, 4)
MAX_PALETTE = 32
MAX_FRAME_COLORS = 32
MIN_COMPONENT_PIXELS = 12
BODY_OWNER, FAR_LEG_OWNER, NEAR_LEG_OWNER, SUPPORT_OWNER = 2, 5, 6, 7

# Armor ramp stops (steel) and trim ramp stops (gold), bright to dark.  The
# far leg paints every stop one index darker for depth.
STEEL_HI, STEEL_LIT, STEEL_MID, STEEL_BODY, STEEL_SHADE, STEEL_SOLE, STEEL_DARK = range(7)
GOLD_HI, GOLD_MID, GOLD_SHADE, GOLD_DEEP = range(4)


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
    tip_swept: int
    pelvis_x: float
    part_offsets: dict[str, tuple[int, int]]
    hip_seam: dict | None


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


# ------------------------------------------------- shield cleanup ----------


def is_specular(color: np.ndarray) -> bool:
    """Light steel/white texel: brighter than any shield field blue.

    The shield art is navy field plus warm gold trim; every texel that is
    cooler and brighter than the field's brightest blue (#225583, sum 250)
    was clipped in from the belt/blade mask boundary and reads as a
    white/silver scratch across the rim.
    """
    r, g, b = (int(channel) for channel in color[:3])
    return b > g > r and (r + g + b) > 250


def is_gold(color: np.ndarray) -> bool:
    """Warm trim texel (any gold ramp stop, dark to bright)."""
    r, g, b = (int(channel) for channel in color[:3])
    return r >= 100 and r > g > b


def scrub_specular(layer: np.ndarray) -> tuple[np.ndarray, int]:
    """Repaint specular texels in a cutout to the nearest kept texel color."""
    out = layer.copy()
    opaque = out[:, :, 3] > 0
    light = np.zeros(opaque.shape, bool)
    for y, x in np.argwhere(opaque):
        if is_specular(out[y, x]):
            light[y, x] = True
    if not light.any():
        return out, 0
    kept = opaque & ~light
    yy, xx = np.nonzero(kept)
    colors = out[yy, xx, :3]
    for y, x in np.argwhere(light):
        nearest = int(np.argmin((xx - x) ** 2 + (yy - y) ** 2))
        out[y, x, :3] = colors[nearest]
    return out, int(light.sum())


def strip_below_gold_tip(layer: np.ndarray) -> tuple[np.ndarray, int]:
    """Drop every texel below the lowest gold trim row (the shield's bottom
    point): whatever trails below it is a stray island under the tip."""
    out = layer.copy()
    rows = [y for y, x in np.argwhere(out[:, :, 3] > 0) if is_gold(out[y, x])]
    if not rows:
        return out, 0
    tip_row = max(rows)
    below = out[:, :, 3] > 0
    below[:tip_row + 1] = False
    out[below] = 0
    return out, int(below.sum())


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


def luminance(rgb: np.ndarray) -> np.ndarray:
    return np.asarray(rgb) @ np.array([0.2126, 0.7152, 0.0722])


def garment_ramp(source: Image.Image, polygon: list[list[int]]) -> list[tuple[int, int, int]]:
    sample = np.asarray(cutout(source, [polygon]))
    colors, counts = np.unique(sample[sample[:, :, 3] > 0, :3], axis=0, return_counts=True)
    if not len(colors):
        raise ValueError('leg_colour_sample must cover opaque garment pixels')
    hsv = np.array([colorsys.rgb_to_hsv(*(color / 255)) for color in colors])
    # Let the garment's strongest hue set the range. Ignore stray trim, black
    # outlines and isolated highlights at the polygon boundary.
    hue_bins = np.arange(24) / 24
    distance = np.abs((hsv[:, 0, None] - hue_bins + 0.5) % 1 - 0.5)
    near = distance <= 1 / 12
    weight = counts * hsv[:, 1] * (hsv[:, 2] >= 0.04) * (hsv[:, 1] >= 0.12)
    if np.any(weight):
        keep = near[:, np.argmax(weight @ near)] & (hsv[:, 1] >= 0.12) & (hsv[:, 2] >= 0.04)
        colors, counts = colors[keep], counts[keep]
    order = np.argsort(luminance(colors))
    cumulative = np.cumsum(counts[order]) - counts[order] / 2
    # Weighted garment quantiles with interpolation for flat-coloured sources.
    positions = np.array([0.85, 0.65, 0.48, 0.32, 0.20, 0.10, 0.03]) * counts.sum()
    stops = np.stack([np.interp(positions, cumulative, colors[order, channel]) for channel in range(3)], axis=1)
    stops = np.rint(stops).astype(int)
    return [tuple(int(channel) for channel in color) for color in sorted(stops, key=luminance, reverse=True)]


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


def axis_frame(
    logical: int, p0: tuple[float, float], p1: tuple[float, float],
) -> tuple[np.ndarray, np.ndarray]:
    """(along, front) offsets of every cell against the p0->p1 axis.

    `front` is the signed distance across the axis, positive towards -x
    (the facing side), so segment shading can key off it.
    """
    yy, xx = np.mgrid[0:logical, 0:logical].astype(float)
    vx, vy = p1[0] - p0[0], p1[1] - p0[1]
    length = math.hypot(vx, vy) or 1.0
    ux, uy = vx / length, vy / length
    px, py = xx - p0[0], yy - p0[1]
    along = px * ux + py * uy
    nx, ny = -uy, ux
    if nx > 0:
        nx, ny = -nx, -ny
    front = px * nx + py * ny
    return along, front


# Side-view boot, read off the leg reference: a steel plate `toe_reach` logical
# pixels past the shin in front and `heel_reach` past it behind, `rows` tall,
# standing flat on the baseline.  Its outline is not a plain rectangle: the
# front-top corner steps back `toe_corner` pixel so the toe box reads rounded,
# and the heel steps in `heel_taper` pixels over the bottom `heel_taper_rows`
# rows.  The top `cuff_rows` read, left to right, as the light toe cap
# (STEEL_HI then STEEL_LIT), the gold ankle cuff exactly as wide as the shin,
# and the dark heel; the last row is the dark sole.  The whole boot rotates
# around the ankle when the foot is lifted.
BOOT_ROWS = 10
BOOT_TOE_REACH = 6
BOOT_HEEL_REACH = 3
BOOT_CUFF_ROWS = 2
BOOT_TOE_CORNER = 1
BOOT_HEEL_TAPER = 1
BOOT_HEEL_TAPER_ROWS = 4
BOOT_TOP_V = 2       # logical rows from the ankle joint to the boot top row

# The thigh and tasset reach two logical rows above the leg zone (source rows
# 178..181), where the leg layer paints over the torso support shapes, and the
# sprite contract freezes every texel outside x=70..176, y=182..243.  Rev 11's
# steel ramp and band structure are kept below so those rows can be reproduced
# exactly while the rest of the leg is repainted.
LEG_ZONE_TOP = 91    # first logical row the leg recolouring may change
LEGACY_STEEL = [(85, 113, 129), (44, 103, 151), (29, 74, 124), (21, 58, 105),
                (10, 36, 72), (8, 30, 60), (4, 19, 46)]
LEGACY_UPPER_BANDS = ((2.0, STEEL_LIT), (3.5, STEEL_MID))
LEGACY_LOWER_BANDS = ((1.0, STEEL_HI), (2.5, STEEL_LIT), (4.5, STEEL_MID))
BOOT_CAST_ROWS = 2   # rows of tasset cast shadow across the top of each leg
DEFAULT_BOOT_PITCH = {'behind': -12.0, 'mid': -4.0, 'forward': 12.0}

# Hip tasset / mail skirt piece: rows relative to the hip, x spans relative
# to the hip column.  The bottom two rows are the curved gold trim edge.
TASSET_SPANS = (
    (-4, 2), (-5, 3), (-5, 3), (-5, 3), (-5, 3), (-4, 2),
)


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
        config = copy.deepcopy(config)
        for neutral, legacy in [('headgear_accent', 'plume'), ('front_prop', 'shield'), ('weapon', 'sword'), ('weapon_widen', 'sword_widen'), ('front_prop_clear', 'shield_arch_clear')]:
            if neutral in config['parts']:
                config['parts'][legacy] = config['parts'][neutral]
        for neutral, legacy in [('weapon', 'sword'), ('front_prop', 'shield'), ('headgear_accent', 'plume')]:
            for suffix in ('dx', 'dy', 'wave_dy', 'wave_col'):
                for prefix in ('', 'idle_'):
                    key = f'{prefix}{neutral}_{suffix}'
                    if key in config['motion']:
                        config['motion'][f'{prefix}{legacy}_{suffix}'] = config['motion'][key]
        for neutral, legacy in [('front_prop', 'shield'), ('weapon', 'sword')]:
            if neutral in config.get('anchors', {}):
                config['anchors'][legacy] = config['anchors'].pop(neutral)
        motion = config['motion']
        self.legacy = config.get('legacy_upper_leg', False)
        self.sample_hips = bool(config.get('leg_colour_sample'))
        for prefix, count in (('', motion['walk_frames']), ('idle_', 4)):
            swing = [round(math.sin(2 * math.pi * index / count)) for index in range(count)]
            bob = motion.get(prefix + 'body_dy', motion.get(prefix + 'body_y', [0] * count))
            defaults = {
                'sword_dx': swing, 'sword_dy': [-value for value in bob],
                'shield_dx': [-value for value in swing], 'shield_dy': [-value for value in bob],
                'plume_wave_dy': swing,
                'back_cloth_dx': swing,
                'back_cloth_dy': [-value for value in bob],
                'back_cloth_wave_dy': swing,
            }
            for name in ('body', 'support', 'sword', 'shield', 'plume', 'back_cloth'):
                for axis in ('dx', 'dy', 'wave_dy'):
                    key = f'{name}_{axis}'
                    default = defaults.get(key, [0] * count) if not self.legacy else [0] * count
                    if key == 'body_dy':
                        default = bob
                    values = motion.setdefault(prefix + key, default)
                    if len(values) != count or any(type(value) is not int for value in values):
                        raise ValueError(f'{prefix + key} needs {count} integer pixel offsets')
        self.config = config
        self.outline = tuple(config.get('outline', OUTLINE))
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
        if 'steel' in config['leg']:
            self._steel = [tuple(value) for value in config['leg']['steel']]
        elif self.sample_hips:
            self._steel = garment_ramp(self.source, config['leg_colour_sample'])
        else:
            raise ValueError('provide leg.steel or leg_colour_sample')
        self._gold = [tuple(value) for value in config['leg']['gold']]
        if len(self._steel) != 7 or len(self._gold) < 5:
            raise ValueError('leg steel needs seven ramp stops and gold needs at least five')
        self._ramps = (self._steel, self._gold)
        boot = config['leg'].get('boot') or {}
        self._boot_rows = int(boot.get('rows', BOOT_ROWS))
        self._boot_top = float(boot.get('top', BOOT_TOP_V))
        self._toe_reach = int(boot.get('toe_reach', BOOT_TOE_REACH))
        self._heel_reach = int(boot.get('heel_reach', BOOT_HEEL_REACH))
        self._cuff_rows = int(boot.get('cuff_rows', BOOT_CUFF_ROWS))
        self._toe_corner = int(boot.get('toe_corner', BOOT_TOE_CORNER))
        self._heel_taper = int(boot.get('heel_taper', BOOT_HEEL_TAPER))
        self._heel_taper_rows = int(boot.get('heel_taper_rows', BOOT_HEEL_TAPER_ROWS))
        self._cast_rows = int(config['leg'].get('cast_rows', BOOT_CAST_ROWS))
        pitch = dict(DEFAULT_BOOT_PITCH)
        pitch.update(boot.get('pitch_deg') or {})
        self._pitch_deg = {key: float(value) for key, value in pitch.items()}
        self._tasset_spans = config['leg'].get('tasset_spans', () if self.sample_hips else TASSET_SPANS)
        if (config['leg']['upper_radius'], config['leg']['lower_radius'], self._boot_rows,
                self._toe_reach, self._heel_reach) != (17, 15, 10, 6, 3):
            raise ValueError('leg and boot dimensions must match the approved knight')
        self.parts = self._build_parts()
        self.decorations = []
        for stamp in config.get('leg_decorations', []):
            name = f'decoration_{len(self.decorations)}'
            layer = pixelate(cutout(self.source, [stamp['polygon']]), self.block)
            ys, xs = np.nonzero(layer[:, :, 3])
            if not len(xs):
                raise ValueError(f'{name} has no opaque cells at block size {block}')
            x, y = (round(value / block) for value in stamp['offset'])
            self.decorations.append((name, x, y))
            self.parts[name] = layer[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
        self.palette = self._build_palette()
        self.far_decorations = {
            name: self._darken_stamp(self.parts[name]) for name, _, _ in self.decorations
        }

    # ------------------------------------------------------------ build ----

    def _stop(self, ramp: list[tuple[int, int, int]], index: int, dark: int = 0) -> tuple[int, int, int]:
        """One palette ramp stop; `dark` shifts the back leg one step down."""
        return ramp[min(index + dark, len(ramp) - 1)]

    def _sword_masks(self) -> tuple[np.ndarray, np.ndarray]:
        """(sword part mask, exclusion mask). The exclusion is wider: the full
        x=102..142, y=178..212 tip/edge window plus every silver/white blade
        texel connected to the blade, so zero blade pixels can leak into the
        body or the legs."""
        polygons = self.config['parts']
        if not polygons.get('sword'):
            empty = np.zeros((self.size[1], self.size[0]), dtype=bool)
            return empty, empty
        sword_poly = np.asarray(polygon_mask(self.size, [polygons['sword']])) > 0
        if not polygons.get('sword_widen'):
            return sword_poly, sword_poly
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
        empty = Image.new('RGBA', size)
        plume = cutout(self.source, [polygons['plume']]) if polygons.get('plume') else empty.copy()
        if polygons.get('plume') and self.config.get('plume_color'):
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
        shield = cutout(self.source, [polygons['shield']]) if polygons.get('shield') else empty.copy()
        shield_array = np.asarray(shield).copy()
        self.shield_scrubbed = self.shield_tip_stripped = 0
        if polygons.get('shield') and self.config.get('shield_cleanup', False):
            shield_array, self.shield_scrubbed = scrub_specular(shield_array)
            shield_array, self.shield_tip_stripped = strip_below_gold_tip(shield_array)
        shield = Image.fromarray(shield_array)
        sword_mask, sword_exclusion = self._sword_masks()
        sword = cutout(self.source, mask=Image.fromarray(sword_mask.astype(np.uint8) * 255)) if polygons.get('sword') else empty.copy()
        cloth = cutout(self.source, [polygons['back_cloth']]) if polygons.get('back_cloth') else empty.copy()
        leg_clear = polygon_mask(size, [polygons['legs_clear']]) if polygons.get('legs_clear') else Image.new('L', size)
        plume_alpha = Image.fromarray(((np.asarray(plume)[:, :, 3] > 0) * 255).astype(np.uint8))
        part_exclusions = combined_mask(size, [
            plume_alpha,
            polygon_mask(size, [polygons['shield']]) if polygons.get('shield') else Image.new('L', size),
            Image.fromarray(sword_exclusion.astype(np.uint8) * 255),
            cloth.getchannel('A'),
        ])
        arch_clear = polygon_mask(size, [polygons['shield_arch_clear']]) if polygons.get('shield_arch_clear') else Image.new('L', size)
        body_exclusions = combined_mask(size, [part_exclusions, leg_clear, arch_clear])
        body = cutout(self.source, [polygons['body']], body_exclusions) if polygons.get('body') else empty.copy()
        support_mask = polygon_mask(size, [polygons[name] for name in ('torso_support', 'head_support', 'pelvis_support') if polygons.get(name)])
        support = Image.new('RGBA', size, (0, 0, 0, 0))
        support.paste(Image.new('RGBA', size, (*self.outline, 255)), mask=support_mask)
        if not self.legacy and polygons.get('head_support'):
            head_bottom = max(y for _, y in polygons['head_support']) + 1
            support.paste(cutout(support, mask=self.source.getchannel('A')).crop(
                (0, 0, size[0], head_bottom)
            ), (0, 0))
        parts = {
            name: pixelate(part, self.block)
            for name, part in {
                'body': body, 'support': support, 'plume': plume,
                'shield': shield, 'sword': sword,
            }.items()
        }
        if polygons.get('back_cloth'):
            parts['back_cloth'] = pixelate(cloth, self.block)
        # Replace the exposed topmost texel of each column with a crisp outline.
        # Restrict this to the upper rim so the shield's point stays untouched.
        shield_logical = parts['shield']
        for x in range(shield_logical.shape[1] if self.config.get('shield_cleanup', False) else 0):
            ys = np.flatnonzero(shield_logical[:, x, 3])
            if len(ys) and ys[0] < 145 // self.block:
                shield_logical[ys[0], x] = (*self.outline, 255)
        return parts

    def _build_palette(self) -> np.ndarray:
        block_colors = np.concatenate([
            layer[:, :, :3].reshape(-1, 3)[layer[:, :, 3].reshape(-1) > 0]
            for layer in self.parts.values()
        ])
        required = [tuple(int(v) for v in color) for color in self.config.get('palette_required', [])]
        forced = [self.outline, *self._steel, *self._gold, *required]
        forced = list(dict.fromkeys(forced))
        if len(forced) >= MAX_PALETTE:
            raise ValueError('required colors must leave room for the sampled palette')
        # `palette_extra` keeps the colours the rigid parts already snap to even
        # after the leg ramps stop using them, so re-quantising the legs cannot
        # move a single texel outside the leg zone.  It is added after the cut so
        # it never shrinks the cut budget, and dropped only when a coarser block
        # size (the grid-comparison probe) cannot carry it.
        extra = [tuple(int(v) for v in color) for color in self.config.get('palette_extra', [])]
        cuts = median_cut(block_colors, min(24, MAX_PALETTE - len(forced)))
        base = [tuple(c) for c in cuts] + forced
        for candidate in (base + extra, base):
            palette = np.array(list(dict.fromkeys(candidate)), dtype=np.uint8)
            if len(palette) <= MAX_PALETTE:
                break
        else:
            raise ValueError(f'palette too large: {len(palette)} > {MAX_PALETTE}')
        snapped = {name: snap_palette(layer, palette) for name, layer in self.parts.items()}
        self.parts = snapped
        return palette

    def _palette_index(self, color: tuple[int, int, int]) -> tuple[int, int, int]:
        distances = ((self.palette.astype(int) - np.array(color)) ** 2).sum(axis=1)
        return tuple(int(v) for v in self.palette[distances.argmin()])

    def _darken_stamp(self, layer: np.ndarray) -> np.ndarray:
        result = layer.copy()
        opaque = layer[:, :, 3] > 0
        colors = layer[opaque, :3]
        palette = self.palette.astype(float)
        allowed = luminance(palette)[None, :] < luminance(colors)[:, None]
        distance = ((colors[:, None, :] * 0.72 - palette[None, :, :]) ** 2).sum(axis=2)
        choices = np.where(allowed, distance, np.inf).argmin(axis=1)
        result[opaque, :3] = np.where(allowed.any(axis=1)[:, None], self.palette[choices], colors)
        return result

    # ------------------------------------------------------------ legs -----

    def _leg_layer(
        self,
        hip: tuple[float, float],
        foot_x: float,
        lift: float,
        dark: int,
        center_x: float,
        legacy: bool = False,
    ) -> np.ndarray:
        """Shaded armored leg: a straight thick steel column (thigh and shin
        within two logical pixels of each other, lighter knee plate) into a boot
        whose top edge reads light toe cap | gold ankle cuff exactly as wide as
        the shin | dark heel, with the front-top corner stepped back and the heel
        stepped in over the bottom rows, and a dark sole row flat on the baseline.
        It pitches gently with the stride when lifted, and the hip tasset keeps
        its gold trim -- all painted on the logical grid and re-outlined with one
        logical pixel of OUTLINE.  `dark` shifts every armor/gold ramp one step down for
        the far leg."""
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

        # Stride pitch: the planted foot stays flat on the baseline; the
        # swinging foot rotates around the ankle -- toe down/back at
        # kick-off, a neutral hang at mid-swing, toe up on the forward
        # heel-strike reach.
        delta = foot_x - center_x
        if lift <= 0:
            pitch_deg = 0.0
        elif delta > 0.5:
            pitch_deg = self._pitch_deg['behind']
        elif delta < -0.5:
            pitch_deg = self._pitch_deg['forward']
        else:
            pitch_deg = self._pitch_deg['mid']
        pitch = math.radians(pitch_deg)
        cos_p, sin_p = math.cos(pitch), math.sin(pitch)

        # Column and boot geometry, all in logical pixels around the ankle
        # column: the shin is `lower_radius` wide, the boot reaches
        # `toe_reach` past it towards -x and `heel_reach` behind it, and sits
        # `boot_top` rows under the ankle so its sole lands on the baseline.
        shin_w = int(round(2 * config['lower_radius'] / self.block))
        shin_x0 = ankle[0] - shin_w // 2
        shin_x1 = shin_x0 + shin_w - 1
        boot_top = ankle[1] + int(round(self._boot_top))
        boot_bottom = boot_top + self._boot_rows - 1
        u_min, u_max = shin_x0 - self._toe_reach - ankle[0], shin_x1 + self._heel_reach - ankle[0]
        cuff_lo, cuff_hi = shin_x0 - ankle[0], shin_x1 - ankle[0]

        fills = np.zeros((logical, logical, 4), np.uint8)

        steel = LEGACY_STEEL if legacy else self._steel

        def paint(mask: np.ndarray, ramp: list[tuple[int, int, int]], index: int) -> None:
            fills[mask] = (*self._stop(ramp, index, dark), 255)

        def shade_segment(
            p0: tuple[float, float], p1: tuple[float, float], radius_px: float,
            bands: tuple[tuple[float, int], ...] | None = None,
        ) -> np.ndarray:
            """Capsule shaded like the torso: a one-logical-pixel lit edge on
            the front (-x), the mid tone over most of the column, the back third
            in shade.  The deep core shadow on the very back edge is applied
            once over the whole column later."""
            radius = radius_px / self.block
            mask = capsule_mask(logical, p0, p1, radius)
            _, front = axis_frame(logical, p0, p1)
            if bands is not None:  # Rev 11 structure, for the frozen rows
                painted = np.zeros((logical, logical), bool)
                for width, index in bands:
                    band = mask & ~painted & (front >= radius - width)
                    paint(band, steel, index)
                    painted |= band
                back = mask & ~painted & (front <= -(radius - 2.0))
                paint(back, steel, STEEL_SHADE)
                painted |= back
                paint(mask & ~painted, steel, STEEL_BODY)
                return mask
            lit = mask & (front >= radius - 1.0)
            shade = mask & ~lit & (front <= -(radius / 3.0))
            paint(mask & ~lit & ~shade, steel, STEEL_LIT)
            paint(shade, steel, STEEL_SHADE)
            paint(lit, steel, STEEL_HI)
            return mask

        upper = shade_segment(
            hip, knee, config['upper_radius'],
            LEGACY_UPPER_BANDS if legacy else None,
        )

        rows_grid, cols_grid = np.mgrid[0:logical, 0:logical].astype(float)

        # Shin: a capsule of the same radius family as the thigh, so the two
        # meet at the knee as one constant-width column instead of bulging or
        # notching.
        lower = shade_segment(
            knee, ankle, config['lower_radius'],
            LEGACY_LOWER_BANDS if legacy else None,
        )

        # Knee plate: lit on its front half, shaded on its back half.
        plate = (
            (cols_grid >= shin_x0) & (cols_grid <= shin_x1)
            & (rows_grid >= knee[1]) & (rows_grid <= knee[1] + 2) & (upper | lower)
        )
        column_edge = cols_grid - shin_x0
        front_half = plate & (column_edge < shin_w / 2)
        paint(plate & ~front_half, steel, STEEL_SHADE)
        paint(front_half, steel, STEEL_HI)

        # Boot, rotated around the ankle by the stride pitch.  Per-row spans:
        # the front-top corner steps back so the toe box reads rounded, and the
        # heel steps in over the bottom rows so the heel is narrower than the
        # widest row.  The top edge reads light cap | gold cuff | dark heel.
        boot = np.zeros((logical, logical), bool)
        du = cols_grid - ankle[0]
        dv = rows_grid - ankle[1]
        u = du * cos_p + dv * sin_p
        v = -du * sin_p + dv * cos_p
        rel = v - self._boot_top
        last = self._boot_rows - 1
        for index in range(self._boot_rows):
            lo = u_min + (self._toe_corner if index == 0 else 0)
            hi = u_max - (self._heel_taper if index >= last - self._heel_taper_rows + 1 else 0)
            row = (rel >= index) & (rel < index + 1) & (u >= lo) & (u <= hi)
            boot |= row
            toe = row & (u < cuff_lo)
            middle = row & (u >= cuff_lo) & (u <= cuff_hi)
            back = row & (u > cuff_hi)
            if index == last:
                paint(toe | middle | (back & (u < hi)), steel, STEEL_SOLE)
                paint(row & (u >= hi), steel, STEEL_DARK)
            elif index < self._cuff_rows:
                paint(toe, steel, STEEL_HI if index == 0 else STEEL_LIT)
                paint(back, steel, STEEL_SHADE)
                paint(middle, self._gold, GOLD_MID)
                paint(middle & (u <= cuff_lo + 1), self._gold, GOLD_HI)
                paint(middle & (u >= cuff_hi - 1), self._gold, GOLD_SHADE)
            else:
                shade = row & (u >= hi - 7)
                field = STEEL_LIT if index < self._cuff_rows + 5 else STEEL_MID
                paint(toe | (middle & ~shade), steel, field)
                paint(shade, steel, STEEL_SHADE)
                paint(row & (u >= hi), steel, STEEL_SOLE)
                if index == self._cuff_rows:
                    paint(middle, steel, STEEL_SHADE)

        # The tasset throws a short cast shadow across the top of each leg, and
        # the column gets one pixel of deep core shadow down its back edge.
        if not legacy:
            cast_top = hip[1] + len(self._tasset_spans)
            cast = np.zeros((logical, logical), bool)
            cast[cast_top:cast_top + self._cast_rows] = True
            paint(cast & (upper | lower) & ~plate, steel, STEEL_SHADE)
            right = np.zeros((logical, logical), bool)
            right[:, :-1] = (upper | lower)[:, 1:]
            paint((upper | lower) & ~right, steel, STEEL_SOLE)

        # hip tasset: curved guard under the belt with a gold trim edge
        tasset = np.zeros((logical, logical), bool)
        trim_rows = len(self._tasset_spans) - 2
        for dy, (x0, x1) in enumerate(self._tasset_spans):
            y = hip[1] + dy
            if not 0 <= y < logical:
                continue
            row = (rows_grid == y) & (cols_grid >= hip[0] + x0) & (cols_grid <= hip[0] + x1)
            tasset |= row
            if dy >= trim_rows:
                shift = 1 if dy == len(self._tasset_spans) - 1 else 0
                for offset, index in ((1, GOLD_SHADE), (4, GOLD_HI), (6, GOLD_MID)):
                    band = row & (cols_grid <= hip[0] + x0 + offset)
                    paint(band, self._gold, index + shift)
                    row = row & ~band
                paint(row, self._gold, GOLD_DEEP + shift)
            else:
                if dy == 0:
                    paint(row, steel, STEEL_MID)
                else:
                    body_row = row & (cols_grid > hip[0] + x0) & (cols_grid < hip[0] + x1)
                    paint(row & (cols_grid == hip[0] + x0), steel, STEEL_LIT)
                    paint(row & (cols_grid == hip[0] + x1), steel, STEEL_SHADE)
                    paint(body_row, steel, STEEL_BODY)

        # A hyperflexed knee on a lifted foot can push the thigh capsule below
        # the boot it enters; drop anything under the sole that is not boot or
        # tasset so the boot keeps one clean flat bottom edge.
        painted = upper | lower | boot | tasset
        silhouette = painted.copy()
        silhouette[boot_bottom + 1:] &= (boot | tasset)[boot_bottom + 1:]
        fills[~silhouette & painted] = 0
        outline = dilate8(silhouette) & ~silhouette
        fills[outline] = (*self.outline, 255)
        fills[self.sole_row + 1:] = 0
        if self.decorations:
            stamps = self.far_decorations if dark else self.parts
            for name, dx, dy in self.decorations:
                stamp = stamps[name]
                height, width = stamp.shape[:2]
                xs = knee[0] + dx + np.arange(width)
                ys = knee[1] + dy + np.arange(height)
                yy, xx = np.meshgrid(ys, xs, indexing='ij')
                valid = (stamp[:, :, 3] > 0) & (xx >= 0) & (xx < logical) & (yy >= 0) & (yy <= self.sole_row)
                yy, xx, pixels = yy[valid], xx[valid], stamp[valid]
                inside = silhouette[yy, xx]
                fills[yy[inside], xx[inside]] = pixels[inside]
        return fills

    # ---------------------------------------------------------- render ----

    def _pose_part(self, layer: np.ndarray, name: str, prefix: str, index: int) -> np.ndarray:
        amount = self.motion[prefix + name + '_wave_dy'][index]
        if not amount or not layer[:, :, 3].any():
            return layer
        _, xs = np.nonzero(layer[:, :, 3])
        default_start = round((int(xs.min()) + int(xs.max())) * 0.5) * self.block
        start = self.motion.get(prefix + name + '_wave_col',
                                self.motion.get(name + '_wave_col', default_start)) // self.block
        start = min(self.logical, max(0, start))
        result = layer.copy()
        trail = layer[:, start:]
        shifted = np.zeros_like(trail)
        if 0 < amount < self.logical:
            shifted[amount:] = trail[:-amount]
        elif -self.logical < amount < 0:
            shifted[:amount] = trail[-amount:]
        if self.legacy:
            moved = shifted[:, :, 3] > 0
            result[:, start:][moved] = shifted[moved]
        else:
            result[:, start:] = shifted
        return result

    def _hip_contacts(
        self, leg: np.ndarray, torso: np.ndarray, hip_y: float, dx: int, dy: int,
    ) -> list[tuple[int, int, int, np.ndarray]]:
        """Find the leg texels that continue the hem in the same column."""
        contacts = []
        radius = math.ceil(self.config['leg']['upper_radius'] / self.block)
        for x in np.flatnonzero(leg[:, :, 3].any(axis=0)):
            tx = x - dx
            if not 0 <= tx < self.logical:
                continue
            # Start at the lowest torso pixel in this column near the hip.
            rows = np.flatnonzero(torso[:, tx, 3]) + dy
            rows = rows[(rows >= 0) & (rows < self.logical - 1) & (np.abs(rows - hip_y) <= radius)]
            if not len(rows):
                continue
            hem_row = rows[-1]
            hem = torso[hem_row - dy, tx, :3]
            for y in range(hem_row + 1, min(hem_row + 3, self.logical)):
                if not leg[y, x, 3]:
                    break
                contacts.append((y, x, hem_row, hem))
        return contacts

    def _measure_hip_seam(self, canvas, ownership, contacts, garment) -> dict:
        expected, actual, hems = [], [], []
        for owner, pixels in contacts.items():
            for y, x, hem_y, color in pixels:
                if ownership[y, x] == owner and ownership[hem_y, x] == BODY_OWNER:
                    expected.append(color)
                    actual.append(canvas[y, x, :3])
                    # Measure the hem fabric as well as its bottom edge, which
                    # can have an intentionally much darker outline.
                    rows = slice(max(0, hem_y - 5), hem_y + 1)
                    torso_colors = canvas[rows, x, :3]
                    fabric = (luminance(torso_colors) >= 8) & np.any(torso_colors != self.outline, axis=1)
                    hems.extend(torso_colors[(ownership[rows, x] == BODY_OWNER) & fabric])
        leg_mask = np.zeros(ownership.shape, bool)
        for owner, mask in garment.items():
            leg_mask |= (ownership == owner) & mask
        count = len(expected)
        leg_colors = canvas[leg_mask, :3]
        return {
            'pixels': count,
            'different_stops': int(np.any(np.array(actual) != expected, axis=1).sum()) if count else 0,
            'max_luma_gap': round(float(np.abs(luminance(actual) - luminance(expected)).max()), 2) if count else None,
            'hem_median': round(float(np.median(luminance(hems or expected))), 2) if count else None,
            'leg_median': round(float(np.median(luminance(leg_colors))), 2) if len(leg_colors) else None,
        }

    def _strip_tip_strays(self, canvas: np.ndarray, shield_dx: int, shield_dy: int) -> int:
        """Final frame cleanup around the shield tip: erase every texel the
        shield does not own in the window below its placed gold tip (stray
        islands under the bottom point)."""
        shield = self.parts['shield']
        gold_rows = [y for y, x in np.argwhere(shield[:, :, 3] > 0) if is_gold(shield[y, x])]
        if not gold_rows:
            return 0
        tip_source_row = max(gold_rows)
        tip_row = tip_source_row + shield_dy
        tip_xs = np.nonzero(shield[tip_source_row, :, 3] > 0)[0]
        x0 = max(0, int(tip_xs.min()) + shield_dx - 6)
        x1 = min(canvas.shape[1], int(tip_xs.max()) + shield_dx + 7)
        removed = 0
        for y in range(max(0, tip_row + 1), min(tip_row + 9, canvas.shape[0])):
            for x in range(x0, x1):
                sy, sx = y - shield_dy, x - shield_dx
                owned = (
                    0 <= sy < shield.shape[0] and 0 <= sx < shield.shape[1]
                    and shield[sy, sx, 3] > 0
                )
                if canvas[y, x, 3] > 0 and not owned:
                    canvas[y, x] = 0
                    removed += 1
        return removed

    def render(self, animation: str, index: int) -> FrameInfo:
        motion = self.motion
        block, logical = self.block, self.logical
        prefix = '' if animation == 'walk' else 'idle_'
        def pick(key: str) -> int:
            return motion[prefix + key][index]

        if animation == 'walk':
            stride = motion['stance_travel_px'] / 4
            feet = walk_feet(index, motion['foot_center_x'], stride, motion['lift_px'])
        else:
            feet = tuple(FootPose(x, 0.0) for x in motion['idle_feet_x'])
        body_dx, body_dy = pick('body_dx'), pick('body_dy')

        def place(name: str) -> tuple[np.ndarray, int, int]:
            dx, dy = body_dx, body_dy
            if name != 'body':
                dx += pick(f'{name}_dx')
                dy += pick(f'{name}_dy')
            return self._pose_part(self.parts[name], name, prefix, index), dx, dy

        canvas = np.zeros((logical, logical, 4), np.uint8)
        ownership = np.zeros((logical, logical), np.uint8)
        rigid_placements = []

        def blit(layer: np.ndarray, dx: int, dy: int, owner: int = 0, rigid: bool = False) -> None:
            x0, y0 = max(dx, 0), max(dy, 0)
            x1, y1 = min(dx + logical, logical), min(dy + logical, logical)
            if x0 >= x1 or y0 >= y1:
                return
            source = layer[y0 - dy:y1 - dy, x0 - dx:x1 - dx]
            opaque = source[:, :, 3] > 0
            region = canvas[y0:y1, x0:x1]
            region[opaque] = source[opaque]
            ownership[y0:y1, x0:x1][opaque] = owner
            if rigid:
                rigid_placements.append((owner, layer, dx, dy))

        support, support_dx, support_dy = place('support')
        blit(support, support_dx, support_dy, SUPPORT_OWNER)
        hips = [self.joints['hip_front'], self.joints['hip_back']]
        foot_points = []
        contacts, garment = {}, {}
        torso, _, _ = place('body')
        for owner, foot, hip, dark in (
            (FAR_LEG_OWNER, feet[1], hips[1], 1), (NEAR_LEG_OWNER, feet[0], hips[0], 0),
        ):
            foot_x = round(foot.x / block)
            lift = round(foot.lift / block)
            placed_hip = (hip[0] + body_dx, hip[1] + body_dy)
            leg = self._leg_layer(
                placed_hip, foot_x, lift, dark, round(motion['foot_center_x'] / block),
            )
            if self.legacy:
                frozen = self._leg_layer(
                    placed_hip, foot_x, lift, dark, round(motion['foot_center_x'] / block), legacy=True,
                )
                leg[:LEG_ZONE_TOP] = frozen[:LEG_ZONE_TOP]
            if self.sample_hips:
                garment[owner] = np.any(np.all(leg[:, :, None, :3] == self._steel, axis=3), axis=2)
                garment[owner] &= leg[:, :, 3] > 0
                contacts[owner] = self._hip_contacts(leg, torso, placed_hip[1], body_dx, body_dy)
                for y, x, _, color in contacts[owner]:
                    leg[y, x, :3] = color
                    garment[owner][y, x] = False
            blit(leg, 0, 0, owner)
            if dark and 'back_cloth' in self.parts:
                cloth, cloth_dx, cloth_dy = place('back_cloth')
                blit(cloth, cloth_dx, cloth_dy)
            foot_points.append((foot_x * block, (self.sole_row - lift) * block + block - 1))

        layers = {
            'headgear_accent': ('plume', 1),
            'body': ('body', BODY_OWNER),
            'front_prop': ('shield', 3),
            'weapon': ('sword', 4),
        }
        order = self.config.get('blit_order', ['headgear_accent', 'body', 'front_prop', 'weapon'])
        if sorted(order) != sorted(layers):
            raise ValueError('blit_order must contain each of headgear_accent, body, front_prop and weapon once')
        part_offsets = {}
        for name in order:
            part, owner = layers[name]
            layer, dx, dy = place(part)
            part_offsets[part] = (dx, dy)
            blit(layer, dx, dy, owner, rigid=layer is self.parts[part])
        part_offsets['support'] = (support_dx, support_dy)
        if 'back_cloth' in self.parts:
            part_offsets['back_cloth'] = cloth_dx, cloth_dy
        for owner, layer, dx, dy in rigid_placements:
            y, x = np.nonzero(ownership == owner)
            if len(x) and not np.array_equal(canvas[y, x], layer[y - dy, x - dx]):
                raise ValueError(f'{animation} {index}: rigid part changed during composition')
        tip_swept = 0
        if self.config['parts'].get('shield') and self.config.get('shield_cleanup', False):
            tip_swept = self._strip_tip_strays(canvas, *part_offsets['shield'])

        removed = 0
        if not self.legacy:
            head = self.config['parts'].get('head_support')
            if head:
                head_rows = max(0, (max(y for _, y in head) + block) // block + support_dy)
                exposed_support = ownership[:head_rows] == SUPPORT_OWNER
                canvas[:head_rows][exposed_support] = 0
            _, *detached = components(Image.fromarray(canvas))
            for area, mask in detached:
                if area < MIN_COMPONENT_PIXELS:
                    island = np.asarray(mask) > 0
                    canvas[island] = 0
                    ownership[island] = 0
                    removed += 1
                else:
                    raise ValueError(
                        f'{animation} {index}: detached cutout of {area} logical pixels at {mask.getbbox()}'
                    )
        image = Image.fromarray(canvas).resize((256, 256), Image.Resampling.NEAREST)
        if self.legacy:
            image, removed = attached_body(image)
        hip_seam = self._measure_hip_seam(canvas, ownership, contacts, garment) if self.sample_hips else None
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
            tip_swept=tip_swept,
            pelvis_x=pelvis[0] * block,
            part_offsets=part_offsets,
            hip_seam=hip_seam,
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


def animated_gif(frames: list[FrameInfo], path: Path, fps: float, flip: bool = False) -> None:
    rendered = [
        flatten(frame.image.transpose(Image.Transpose.FLIP_LEFT_RIGHT) if flip else frame.image, 2)
        for frame in frames
    ]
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


def walk_in_game_strip(frames: list[FrameInfo], path: Path) -> None:
    """3x contact strip of the walk frames horizontally flipped (flip_h as
    in JourneyCarousel, facing right) standing on tile_01.png ground."""
    zoom = 3
    cell = 256
    rows = math.ceil(len(frames) / 4)
    sheet = Image.new('RGB', (cell * zoom * 4, cell * zoom * rows), BACKGROUND)
    tile = Image.open(JOURNEY_TILE).convert('RGBA').resize((cell, cell), Image.Resampling.NEAREST)
    tile_top = round(HERO_SOLE * cell - cell * STRIP_GROUND)
    for position, frame in enumerate(frames):
        viewport = Image.new('RGBA', (cell, cell), (*BACKGROUND, 255))
        viewport.alpha_composite(tile, (0, tile_top))
        hero = frame.image.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
        viewport.alpha_composite(hero, (0, 0))
        crop = viewport.convert('RGB').resize((cell * zoom, cell * zoom), Image.Resampling.NEAREST)
        sheet.paste(crop, ((position % 4) * cell * zoom, (position // 4) * cell * zoom))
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


def interior_hole_pixels(opaque: np.ndarray) -> int:
    """Count transparent cells enclosed by the opaque mask (8-connected
    background flood from the bounding-box border)."""
    ys, xs = np.nonzero(opaque)
    crop = opaque[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
    height, width = crop.shape
    outside = np.zeros_like(crop, bool)
    queue = deque()
    for y in range(height):
        for x in (0, width - 1):
            if not crop[y, x] and not outside[y, x]:
                outside[y, x] = True
                queue.append((y, x))
    for x in range(width):
        for y in (0, height - 1):
            if not crop[y, x] and not outside[y, x]:
                outside[y, x] = True
                queue.append((y, x))
    while queue:
        y, x = queue.popleft()
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                ny, nx = y + dy, x + dx
                if 0 <= ny < height and 0 <= nx < width and not crop[ny, nx] and not outside[ny, nx]:
                    outside[ny, nx] = True
                    queue.append((ny, nx))
    return int(((~crop) & ~outside).sum())


def shield_crop(frame: FrameInfo, rig: HeroRig) -> tuple[np.ndarray, np.ndarray]:
    """Composited pixels and mask of the shield at its placed offset."""
    shield = rig.parts['shield']
    opaque = shield[:, :, 3] > 0
    ys, xs = np.nonzero(opaque)
    y0, y1, x0, x1 = ys.min(), ys.max() + 1, xs.min(), xs.max() + 1
    dx, dy = frame.part_offsets['shield']
    region = frame.logical[y0 + dy:y1 + dy, x0 + dx:x1 + dx]
    return region, opaque[y0:y1, x0:x1]


def validate_shield(idle: list[FrameInfo], walk: list[FrameInfo], rig: HeroRig) -> None:
    """The shield must be one simple loop (no even-odd XOR holes) and its
    composited pixels must be identical across frames at the placed offset."""
    if not rig.config['parts'].get('shield') or not rig.config.get('shield_cleanup', False):
        return
    holes = interior_hole_pixels(rig.parts['shield'][:, :, 3] > 0)
    if holes:
        raise ValueError(f'shield alpha has {holes} interior hole pixels (self-intersecting polygon)')
    baseline, mask = shield_crop(idle[0], rig)
    for frame in idle + walk:
        region, _ = shield_crop(frame, rig)
        if region.shape != baseline.shape or not (region[mask] == baseline[mask]).all():
            raise ValueError(
                f'{frame.animation} {frame.index}: shield region differs from idle 0 '
                f'at offset {frame.part_offsets["shield"]}'
            )


def validate(frames: list[FrameInfo], rig: HeroRig) -> dict:
    anchors = rig.config.get('anchors', {})
    summary = {}
    failed_seams = []
    for frame in frames:
        where = f'{frame.animation} {frame.index}'
        if frame.hip_seam is not None:
            seam = frame.hip_seam
            print(f'{where} hip seam: {seam["different_stops"]}/{seam["pixels"]} '
                  f'different stops, max luma gap={seam["max_luma_gap"]}, '
                  f'leg median={seam["leg_median"]}, hem median={seam["hem_median"]}')
            if not seam['pixels'] or seam['leg_median'] is None:
                failed_seams.append(f'{where} has no visible hip seam or leg garment to measure')
            elif seam['different_stops'] or seam['leg_median'] > seam['hem_median']:
                failed_seams.append(f'{where} leg palette breaks at the hip')
        if count_components8(frame.image) != 1 or len(components(frame.image)) != 1:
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
            layer = rig.parts[name]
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
        tip_strays = shield_tip_strays(frame, rig) if rig.config['parts'].get('shield') and rig.config.get('shield_cleanup', False) else 0
        if tip_strays:
            raise ValueError(f'{where}: {tip_strays} stray pixels below the shield gold tip')
        summary[where] = {
            'block_exactness': exactness,
            'unique_colors': colors,
            'tip_swept': frame.tip_swept,
        }
    if failed_seams:
        raise ValueError(', '.join(failed_seams))
    return summary


def shield_tip_strays(frame: FrameInfo, rig: HeroRig) -> int:
    """Opaque texels in the frame below the placed shield's gold tip that
    the shield does not own (nothing may live under the bottom point)."""
    shield = rig.parts['shield']
    gold_rows = [y for y, x in np.argwhere(shield[:, :, 3] > 0) if is_gold(shield[y, x])]
    if not gold_rows:
        return 0
    offset = frame.part_offsets['shield']
    tip_row = max(gold_rows) + offset[1]
    canvas = frame.logical
    strays = 0
    for y in range(max(0, tip_row + 1), canvas.shape[0]):
        for x in range(canvas.shape[1]):
            sy, sx = y - offset[1], x - offset[0]
            owned = 0 <= sy < shield.shape[0] and 0 <= sx < shield.shape[1] and shield[sy, sx, 3] > 0
            if canvas[y, x, 3] > 0 and not owned and x < 44:
                strays += 1
    return strays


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
            'tip_swept': frame.tip_swept,
            'pelvis_x': round(frame.pelvis_x, 2),
            'block_exactness': block_exactness(frame.image, rig.block),
            'unique_colors': unique_colors(frame.image),
            'part_offsets': {name: [value * rig.block for value in offset] for name, offset in frame.part_offsets.items()},
            'hip_seam': frame.hip_seam,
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
    if not rig.legacy:
        lines = [
            f'# {hero.title()} animation metrics',
            '',
            f'All twelve frames validated on the {rig.logical}×{rig.logical} logical grid.',
            f'Loop RGB difference energy is {seam_idle:.3f} for idle and {seam_walk:.3f} for walk.',
            '',
        ]
        if rig.sample_hips:
            lines.extend([
                '| Animation | Frame | Hip samples | Different stops | Max luma gap | Leg median | Hem median |',
                '|---|---:|---:|---:|---:|---:|---:|',
            ])
            for animation, rows in (('Idle', idle_rows), ('Walk', walk_rows)):
                for row in rows:
                    hip = row['hip_seam']
                    lines.append(
                        f"| {animation} | {row['frame']} | {hip['pixels']} | {hip['different_stops']} | "
                        f"{hip['max_luma_gap']} | {hip['leg_median']} | {hip['hem_median']} |"
                    )
            lines.append('')
        lines.append('Frame offsets, palette, silhouette cleanup counts and timing are in `metrics.json`.')
        (preview_dir / 'METRICS.md').write_text('\n'.join(lines) + '\n', encoding='utf-8')
        return
    lines = [
        f'# {hero.title()} v6 objective metrics',
        '',
        'Every frame renders on a strict logical pixel grid (128x128 for block_size 2) and upscales 2x NEAREST: each block_size x block_size block of the 256x256 output is 100% uniform (`block_exactness == 1.0`), alpha is binary, and the whole strip quantizes to the compact palette below.',
        '',
        f'- block_size: {block} (logical grid {rig.logical}x{rig.logical}, NEAREST upscale to 256x256)',
        f'- palette: {len(rig.palette)} unique RGB colors (<= {MAX_PALETTE}), <= {MAX_FRAME_COLORS} used per frame',
        f'- palette colors: {" ".join("#%02x%02x%02x" % tuple(c) for c in rig.palette)}',
        '- rigid parts: body, shield and sword translate by whole logical pixels only (zero rotation), so helmet visor, shield cross and blade pixels are pixel-identical across all idle and walk frames (validated per frame).',
        '- legs: procedural shaded armor posed by two-bone IK on the logical grid, painted only in blues that exist on the torso and helmet of the same frame (the leg ramp is the armour ramp: #2c6797 lit, #1d4a7c mid, #153f6b, #153a69, #102e53 shade, #0a2448 core shadow, #081e3c sole; the old #557181 grey-cyan steel is gone). A 17-logical-pixel thigh capsule (upper_radius 17 source px) and a 15-logical-pixel shin capsule (lower_radius 15 source px) meet at the knee as one straight thick column, shaded like the torso: a one-logical-pixel lit edge on the front (-x), the mid tone over most of the column, the back third in shade and one pixel of deep core shadow along the back (+x) edge, with a three-row knee plate lit on its front half and shaded on its back half and a two-row tasset cast shadow across the top of each leg. The boot is 24 logical pixels wide at its widest row and 10 rows tall, front-top corner stepped back 1 pixel, heel stepped in 1 pixel over the bottom 4 rows; its top edge reads light toe cap (#2c6797, then #1d4a7c under it) | gold ankle cuff exactly as wide as the shin (#deaf31/#c1962f/#ae7405) | dark heel (#102e53), then a one-row shadow under the cuff, a #1d4a7c/#153f6b field, a shaded back third and one dark sole row (#0a2448/#081e3c) flat on row 243. A lifted boot pitches around the ankle with the stride (-12/-4/+12 deg); the planted boot stays flat so lowest_row == 243. The far leg paints every ramp one stop darker. Each leg is re-outlined with a 1-logical-pixel (7,18,34) outline. The two rows of thigh and tasset above the leg zone (source rows 178..181) still render with Rev 11\'s ramp and band structure, because the leg layer paints over the torso support shapes there and the contract freezes every texel outside x=70..176, y=182..243.',
        '- shield cleanup: specular/steel texels clipped in from the belt/blade mask boundary are repainted to shield field colors (zero light texels in the shield cutout), every texel below the gold tip is stripped from the cutout, and the final frame cleanup sweeps the window below the placed shield tip (the "Tip swept" column reports how many stray island pixels it removed per frame).',
        '',
        'Difference energy is the mean absolute RGB difference over the union of opaque pixels in the two frames (0-765). Each row compares that frame with the previous frame; frame 1 therefore includes the loop seam.',
        '',
        'Cadence: 8 walk frames at 6.15 fps; 64 / 49.2 = 1.300813 s per cycle. Stance advances 8 px per frame (exact multiples of block_size), matching 49.2 px/s. RN still uses its independent 8 fps constant.',
        '',
        '## Idle',
        '',
        '| Frame | Front foot x,y | Back foot x,y | Lifts | Lowest row | Body top y | BBox x0,y0,x1,y1 | BBox size | Pelvis x | Components (8-connected) | Tip swept | Block exact | Colors | Diff prev |',
        '|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|',
    ]
    for row in idle_rows:
        lines.append(
            f"| {row['frame']} | {row['front_foot_x']},{row['front_foot_y']} | {row['back_foot_x']},{row['back_foot_y']} | {row['front_lift']},{row['back_lift']} | {row['lowest_opaque_row']} | {row['body_top_y']} | {','.join(map(str, row['bbox']))} | {row['bbox_size'][0]}x{row['bbox_size'][1]} | {row['pelvis_x']} | {row['components']} | {row['tip_swept']} | {row['block_exactness']} | {row['unique_colors']} | {row['diff_from_previous']} |"
        )
    lines.extend([
        '',
        f'Idle seam energy (frame 4 -> 1): {seam_idle:.3f}.',
        '',
        '## Walk',
        '',
        '| Frame | Front foot x,y | Back foot x,y | Lifts | Lowest row | Body top y | BBox x0,y0,x1,y1 | BBox size | Pelvis x | Components (8-connected) | Tip swept | Block exact | Colors | Diff prev |',
        '|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|',
    ])
    for row in walk_rows:
        lines.append(
            f"| {row['frame']} | {row['front_foot_x']},{row['front_foot_y']} | {row['back_foot_x']},{row['back_foot_y']} | {row['front_lift']},{row['back_lift']} | {row['lowest_opaque_row']} | {row['body_top_y']} | {','.join(map(str, row['bbox']))} | {row['bbox_size'][0]}x{row['bbox_size'][1]} | {row['pelvis_x']} | {row['components']} | {row['tip_swept']} | {row['block_exactness']} | {row['unique_colors']} | {row['diff_from_previous']} |"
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


def update_manifest(repo_root: Path, configs: dict[str, dict]) -> None:
    """Refresh only the specified heroes' colour-strip entries."""
    data = manifest_lib.load_data()
    for hero, config in configs.items():
        for suffix, frames in [('', 4), ('_walk', config['motion']['walk_frames'])]:
            key = f'hero_{hero}{suffix}'
            entry = data['sprites'].setdefault(key, {})
            entry.update(frameWidth=256, frameHeight=256, width=256 * frames, height=256,
                         frames=frames, path=f'pixellab/sprites/{key}.png')
            if suffix:
                entry['fps'] = config['motion']['walk_fps']
    manifest_lib.save_data(data)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--hero', default='knight')
    parser.add_argument('--source', type=Path)
    parser.add_argument('--output-dir', type=Path, default=REPO_ROOT / 'assets' / 'pixellab' / 'sprites')
    parser.add_argument('--preview-dir', type=Path)
    parser.add_argument('--block-size', type=int, choices=BLOCK_CANDIDATES)
    parser.add_argument('--update-manifest', action='store_true')
    parser.add_argument('--all', action='store_true', help='update manifest entries for all profiles')
    args = parser.parse_args()
    if not re.fullmatch(r'[a-z][a-z0-9_]*', args.hero):
        parser.error('--hero must be a lowercase class name')

    if args.all:
        if not args.update_manifest:
            parser.error('--all requires --update-manifest')
        configs = {}
        for path in PROFILE_DIR.glob('*.json'):
            config = json.loads(path.read_text(encoding='utf-8'))
            idle_path = REPO_ROOT / 'assets' / 'pixellab' / 'sprites' / f'hero_{path.stem}.png'
            walk_path = idle_path.with_name(f'hero_{path.stem}_walk.png')
            if not idle_path.exists() or not walk_path.exists():
                continue
            with Image.open(idle_path) as idle_image, Image.open(walk_path) as walk_image:
                if idle_image.size != (1024, 256) or walk_image.size != (256 * config['motion']['walk_frames'], 256):
                    print(f'skipping {path.stem}: strips do not match profile')
                    continue
            configs[path.stem] = config
        update_manifest(REPO_ROOT, configs)
        return
    config = json.loads((PROFILE_DIR / f'{args.hero}.json').read_text(encoding='utf-8'))
    if args.preview_dir is None:
        args.preview_dir = DEFAULT_PREVIEW if args.hero == 'knight' else DEFAULT_PREVIEW.parent / 'heroes_v12_preview' / args.hero
    source = args.source or Path(config['canonical_source'])
    block = args.block_size or config.get('block_size', 2)
    rig = HeroRig(config, source, block)
    idle = [rig.render('idle', index) for index in range(4)]
    walk = [rig.render('walk', index) for index in range(config['motion']['walk_frames'])]
    validate(idle + walk, rig)
    validate_shield(idle, walk, rig)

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
    animated_gif(idle, args.preview_dir / 'idle.gif', 2.0)
    animated_gif(walk, args.preview_dir / 'walk.gif', config['motion']['walk_fps'])
    animated_gif(walk, args.preview_dir / 'walk_right.gif', config['motion']['walk_fps'], flip=True)
    walk_in_game_strip(walk, args.preview_dir / 'walk_in_game_right_3x.png')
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
        'shield_cleanup': {
            'specular_texels_repainted': rig.shield_scrubbed,
            'texels_below_gold_tip_stripped': rig.shield_tip_stripped,
        },
    }
    (args.preview_dir / 'metrics.json').write_text(json.dumps(metrics, indent=2) + '\n', encoding='utf-8')
    write_report(args.hero, args.preview_dir, rig, idle_rows, walk_rows, seam_idle, seam_walk)
    if args.update_manifest:
        update_manifest(REPO_ROOT, {args.hero: config})
    print(f'wrote {idle_path}')
    print(f'wrote {walk_path}')
    print(f'previews and metrics: {args.preview_dir}')
    print(f'grid: block={rig.block} logical={rig.logical} palette={len(rig.palette)} colors')
    print(f'seams: idle={seam_idle:.3f}, walk={seam_walk:.3f}')


if __name__ == '__main__':
    main()
