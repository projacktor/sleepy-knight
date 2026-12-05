#!/usr/bin/env python3
"""Bake the release version and optional API origin into tracked Godot files.

Used by .github/workflows/build-app.yml before an Android export, so the APK
carries the tag version and (when DEPLOY_DOMAIN/DEPLOY_HOST is configured) the
deployed backend origin. Godot reads ProjectSettings at runtime on Android,
where CI environment variables do not exist.

Standard library only. Exits non-zero with a short message on any problem.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PRESETS = ROOT / "godot/export_presets.cfg"
PROJECT = ROOT / "godot/project.godot"
VERSION_RE = re.compile(r"^[0-9A-Za-z][0-9A-Za-z.+-]*$")
ORIGIN_RE = re.compile(r"^https?://[^\s\"\\]+$")


def fail(message: str) -> None:
    sys.exit(f"sync_build_config: {message}")


def quoted(value: str) -> str:
    return '"' + value.strip().strip('"') + '"'


def section_bounds(lines: list[str], section: str) -> tuple[int, int]:
    """Return (header index, exclusive end index) of a `[section]` block."""
    start = None
    for index, line in enumerate(lines):
        stripped = line.strip()
        if stripped == f"[{section}]":
            start = index
        elif start is not None and stripped.startswith("[") and stripped.endswith("]"):
            return start, index
    if start is None:
        fail(f"missing [{section}] section")
    return start, len(lines)


def replace_or_insert(lines: list[str], section: str, key: str, value: str, after: str | None = None) -> None:
    start, end = section_bounds(lines, section)
    want = f"{key}={value}"
    for index in range(start + 1, end):
        if lines[index].split("=", 1)[0].strip() == key:
            lines[index] = want + "\n"
            return
    insert_at = start + 1
    if after is not None:
        for index in range(start + 1, end):
            if lines[index].split("=", 1)[0].strip() == after:
                insert_at = index + 1
                break
    lines.insert(insert_at, want + "\n")


def sync_presets(version: str) -> None:
    lines = PRESETS.read_text(encoding="utf-8").splitlines(keepends=True)
    updated = 0
    for index, line in enumerate(lines):
        if line.split("=", 1)[0].strip() == "version/name":
            lines[index] = f"version/name={quoted(version)}\n"
            updated += 1
    if updated == 0:
        fail("no version/name entries in export_presets.cfg")
    PRESETS.write_text("".join(lines), encoding="utf-8")


def sync_project(version: str, origin: str) -> None:
    lines = PROJECT.read_text(encoding="utf-8").splitlines(keepends=True)
    replace_or_insert(lines, "application", "config/version", quoted(version), after="config/name")
    if origin:
        if any(line.strip() == "[eightbitsleep]" for line in lines):
            replace_or_insert(lines, "eightbitsleep", "api_origin", quoted(origin))
        else:
            if lines and not lines[-1].endswith("\n"):
                lines[-1] += "\n"
            lines.extend(["\n", "[eightbitsleep]\n", "\n", f"api_origin={quoted(origin)}\n"])
    PROJECT.write_text("".join(lines), encoding="utf-8")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", required=True, help="release version, e.g. 1.2.3")
    parser.add_argument("--api-origin", default="", help="optional baked API origin")
    args = parser.parse_args()

    version = args.version.strip()
    origin = args.api_origin.strip().rstrip("/")
    if not VERSION_RE.match(version):
        fail(f"invalid version {version!r}")
    if origin and not ORIGIN_RE.match(origin):
        fail(f"invalid API origin {origin!r}")

    sync_presets(version)
    sync_project(version, origin)
    print(f"Baked version {version}" + (f" and API origin {origin}" if origin else ""))


if __name__ == "__main__":
    main()
