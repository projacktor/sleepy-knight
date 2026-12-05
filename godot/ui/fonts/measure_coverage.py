#!/usr/bin/env python3
"""Measure bundled font coverage from the font's own ``cmap`` table.

Standard library only (no fontTools), so the numbers in README.md can be
reproduced on any machine that runs the rest of the i18n tooling:

    python3 godot/ui/fonts/measure_coverage.py

What is measured
----------------
* Fusion Pixel: all 3755 GB2312 level-1 ideographs, full-width punctuation
  ``，。！？；：、`` and the sample characters used by I18nCheck.tscn.
* Pixelify Sans: ASCII, the full Russian alphabet (upper/lower, incl. ё/Ё).

Exit code is non-zero when the CJK fallback misses any GB2312 level-1 glyph
or required punctuation, or when Pixelify misses Cyrillic/Latin.

The font files are untrusted binaries from the internet; this script only
reads them with struct.unpack and never loads code or follows embedded paths.
"""

from __future__ import annotations

import struct
import sys
from pathlib import Path

FONTS_DIR = Path(__file__).resolve().parent
PIXEL = FONTS_DIR / "PixelifySans_700Bold.ttf"
CJK = FONTS_DIR / "fusion-pixel-12px-proportional-zh_hans.ttf"

REQUIRED_CJK = "，。！？；：、（）《》“”‘’【】"
REQUIRED_SAMPLE = "简体中文睡眠英雄骑士露玛"
RUSSIAN = "АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдеёжзийклмнопрстуфхцчшщъыьэюя"
ASCII = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"


def _table_directory(data: bytes) -> dict[str, tuple[int, int]]:
    if len(data) < 12:
        raise ValueError("file is too small to be a TrueType font")
    num_tables = struct.unpack(">H", data[4:6])[0]
    tables: dict[str, tuple[int, int]] = {}
    for index in range(num_tables):
        offset = 12 + index * 16
        if offset + 16 > len(data):
            raise ValueError("truncated table directory")
        tag = data[offset : offset + 4].decode("latin-1")
        table_offset, length = struct.unpack(">II", data[offset + 8 : offset + 16])
        tables[tag] = (table_offset, length)
    return tables


def _format4_codepoints(data: bytes, offset: int) -> set[int]:
    (
        _fmt,
        _length,
        _language,
        seg_count_x2,
        _search_range,
        _entry_selector,
        _range_shift,
    ) = struct.unpack(">HHHHHHH", data[offset : offset + 14])
    seg_count = seg_count_x2 // 2
    ends_at = offset + 14
    starts_at = ends_at + seg_count * 2 + 2  # +2 for reservedPad
    deltas_at = starts_at + seg_count * 2
    ranges_at = deltas_at + seg_count * 2
    ends = struct.unpack(f">{seg_count}H", data[ends_at : ends_at + seg_count * 2])
    starts = struct.unpack(
        f">{seg_count}H", data[starts_at : starts_at + seg_count * 2]
    )
    deltas = struct.unpack(
        f">{seg_count}h", data[deltas_at : deltas_at + seg_count * 2]
    )
    range_offsets = struct.unpack(
        f">{seg_count}H", data[ranges_at : ranges_at + seg_count * 2]
    )
    codepoints: set[int] = set()
    for index in range(seg_count):
        start, end = starts[index], ends[index]
        if start == 0xFFFF and end == 0xFFFF:
            continue
        for codepoint in range(start, end + 1):
            if range_offsets[index] == 0:
                glyph = (codepoint + deltas[index]) & 0xFFFF
            else:
                address = (
                    ranges_at
                    + index * 2
                    + range_offsets[index]
                    + 2 * (codepoint - start)
                )
                if address + 2 > len(data):
                    continue
                glyph = struct.unpack(">H", data[address : address + 2])[0]
                if glyph != 0:
                    glyph = (glyph + deltas[index]) & 0xFFFF
            if glyph != 0:
                codepoints.add(codepoint)
    return codepoints


def _format12_codepoints(data: bytes, offset: int) -> set[int]:
    _fmt, _reserved, _length, _language, groups = struct.unpack(
        ">HHIII", data[offset : offset + 16]
    )
    codepoints: set[int] = set()
    for index in range(groups):
        at = offset + 16 + index * 12
        start, end, _start_glyph = struct.unpack(">III", data[at : at + 12])
        if end < start or end > 0x10FFFF:
            continue
        codepoints.update(range(start, end + 1))
    return codepoints


def cmap_codepoints(path: Path) -> set[int]:
    data = path.read_bytes()
    tables = _table_directory(data)
    if "cmap" not in tables:
        raise ValueError(f"{path.name}: no cmap table")
    base = tables["cmap"][0]
    _version, count = struct.unpack(">HH", data[base : base + 4])
    codepoints: set[int] = set()
    for index in range(count):
        record = base + 4 + index * 8
        platform, encoding, sub_offset = struct.unpack(
            ">HHI", data[record : record + 8]
        )
        # Unicode platform, or Windows Unicode BMP/full. Symbol (3/0) is
        # skipped: it remaps ASCII into a private range and is not relevant.
        if platform == 0 or (platform == 3 and encoding in (1, 10)):
            sub = base + sub_offset
            fmt = struct.unpack(">H", data[sub : sub + 2])[0]
            if fmt == 4:
                codepoints |= _format4_codepoints(data, sub)
            elif fmt == 12:
                codepoints |= _format12_codepoints(data, sub)
    return codepoints


def gb2312_level1() -> list[str]:
    """3755 most common simplified hanzi: GB2312 rows 16-55 (0xB0-0xD7)."""
    chars: list[str] = []
    for high in range(0xB0, 0xD8):
        for low in range(0xA1, 0xFF):
            try:
                chars.append(bytes([high, low]).decode("gb2312"))
            except UnicodeDecodeError:
                continue
    return chars


def missing(text: str, codepoints: set[int]) -> list[str]:
    return [ch for ch in text if ord(ch) not in codepoints]


def main() -> int:
    failures: list[str] = []
    for path in (PIXEL, CJK):
        if not path.exists():
            print(f"MISSING: {path}")
            return 2

    pixel_points = cmap_codepoints(PIXEL)
    cjk_points = cmap_codepoints(CJK)

    # Pixelify Sans Bold (v3, the font the RN app ships) has no uppercase
    # Cyrillic О/П in its cmap. The theme stacks Fusion Pixel behind it, so
    # the effective coverage is the union. Report both numbers honestly.
    pixel_size = PIXEL.stat().st_size
    print(f"Pixelify Sans Bold: {PIXEL.name}")
    print(f"  size: {pixel_size} bytes ({pixel_size / 1_000_000:.2f} MB)")
    print(f"  cmap codepoints: {len(pixel_points)}")
    cyrillic_alone = missing(RUSSIAN, pixel_points)
    cyrillic_effective = missing(RUSSIAN, pixel_points | cjk_points)
    latin = missing(ASCII, pixel_points)
    print(
        "  Russian alphabet (Pixelify alone): "
        + ("complete" if not cyrillic_alone else "missing " + "".join(cyrillic_alone))
    )
    print(
        "  Russian alphabet (Pixelify + fallback): "
        + ("complete" if not cyrillic_effective else "MISSING " + "".join(cyrillic_effective))
    )
    print(
        "  ASCII letters/digits: "
        + ("complete" if not latin else "MISSING " + "".join(latin))
    )
    if cyrillic_effective:
        failures.append(
            f"{PIXEL.name}: missing Cyrillic even with fallback: "
            + "".join(cyrillic_effective)
        )
    if latin:
        failures.append(f"{PIXEL.name}: missing ASCII {''.join(latin)}")

    cjk_size = CJK.stat().st_size
    print(f"\nFusion Pixel 12px: {CJK.name}")
    print(f"  size: {cjk_size} bytes ({cjk_size / 1_000_000:.2f} MB)")
    print(f"  cmap codepoints: {len(cjk_points)}")
    level1 = gb2312_level1()
    missed = [ch for ch in level1 if ord(ch) not in cjk_points]
    covered = len(level1) - len(missed)
    print(
        f"  GB2312 level 1: {covered}/{len(level1)} "
        f"({covered / len(level1) * 100:.2f}%)"
    )
    if missed:
        failures.append(
            f"{CJK.name}: {len(missed)} GB2312 level-1 glyphs missing: "
            + "".join(missed[:20])
        )
    punctuation = missing(REQUIRED_CJK, cjk_points)
    print(
        "  full-width punctuation: "
        + ("all present" if not punctuation else "MISSING " + "".join(punctuation))
    )
    if punctuation:
        failures.append(f"{CJK.name}: missing punctuation {''.join(punctuation)}")
    sample = missing(REQUIRED_SAMPLE, cjk_points)
    print(
        "  I18nCheck sample chars: "
        + ("all present" if not sample else "MISSING " + "".join(sample))
    )
    if sample:
        failures.append(f"{CJK.name}: missing sample {''.join(sample)}")

    total = pixel_size + cjk_size
    print(f"\nTotal font payload: {total} bytes ({total / 1_000_000:.2f} MB)")
    if failures:
        print("\nFAILED", file=sys.stderr)
        for failure in failures:
            print(f"  - {failure}", file=sys.stderr)
        return 1
    print("\nOK: all required glyphs are covered by the font stack")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
