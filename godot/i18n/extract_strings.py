#!/usr/bin/env python3
"""Derive the gettext catalog source list and append missing entries.

Source of truth for the *English* msgids:

* ``src/ui/strings.ts`` and ``src/ui/stringsExtra.ts`` — the flat key/value
  table the React Native app uses (PLAN.md stage 2).
* ``src/ui/artifactsMeta.ts`` — user-facing artifact/cosmetic names that
  strings.ts does not own (item *ids* stay untranslated).
* Hard-coded copy that grep found in screens but strings.ts does not own
  (onboarding flow, chest caption) — listed in ``EXTRA_CODE_STRINGS``.
* Parameterised text built with template literals in screens — listed in
  ``DYNAMIC_STRINGS``. Each entry replaces a concatenation with one whole
  sentence, because PLAN.md stage 2 forbids gluing words together.

The script NEVER rewrites an existing entry: it only appends msgids that are
absent from a catalog, with an empty msgstr, and reports them. Translators
fill in the empty strings; ``check_catalogs.py`` fails until they do.

Usage:
    python3 godot/i18n/extract_strings.py            # add missing entries
    python3 godot/i18n/extract_strings.py --dry-run  # report only
    python3 godot/i18n/extract_strings.py --json     # dump derived entries
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

from po_utils import (
    PoEntry,
    PoParseError,
    append_entries,
    nplurals_from_header,
    parse_po,
    render_entry,
)

REPO_ROOT = Path(__file__).resolve().parents[2]
I18N_DIR = Path(__file__).resolve().parent
CATALOGS = ("en.po", "ru.po", "zh_Hans.po")

STRINGS_TS = REPO_ROOT / "src" / "ui" / "strings.ts"
STRINGS_EXTRA_TS = REPO_ROOT / "src" / "ui" / "stringsExtra.ts"
ARTIFACTS_META_TS = REPO_ROOT / "src" / "ui" / "artifactsMeta.ts"

#: One English word that needs different translations by context.
#: "Wake up" is a button on Home but a time-field label on Onboarding and in
#: the sleep-plan card; Russian needs "Проснуться" vs "Подъём".
CONTEXT_BY_KEY: dict[str, str] = {
    "home_wakeup": "action",
    "onboarding_wakeup": "time_field",
    "sleep_plan_waketime": "time_field",
}


@dataclass(frozen=True)
class SourceEntry:
    key: str
    msgid: str
    screen: str
    source: str
    context: str = ""
    plural: str | None = None
    note: str = ""


@dataclass
class CatalogEntry:
    """A unique (msgctxt, msgid) plus every source key that produced it."""

    msgid: str
    msgid_plural: str | None
    context: str
    sources: list[SourceEntry] = field(default_factory=list)

    @property
    def identity(self) -> tuple[str, str]:
        return (self.context, self.msgid)


# ---------------------------------------------------------------------------
# TypeScript sources
# ---------------------------------------------------------------------------

_KEY_LINE = re.compile(r"^\s{2}([A-Za-z_][A-Za-z0-9_]*):\s*(.*)$")
_SECTION_LINE = re.compile(r"^\s*//\s*(.+?)\s*$")


def _read_ts_literal(lines: list[str], index: int, rest: str) -> tuple[str, int]:
    """Read a single-quoted TS literal that may start on a later line."""
    buffer = rest
    end = index
    while True:
        quote_start = _find_unescaped_quote(buffer)
        if quote_start != -1:
            quote_end = _find_closing_quote(buffer, quote_start + 1)
            if quote_end != -1:
                return _unescape_ts(buffer[quote_start + 1 : quote_end]), end + 1
        end += 1
        if end >= len(lines):
            raise ValueError(f"unterminated string literal after line {index + 1}")
        buffer += "\n" + lines[end]


def _find_unescaped_quote(text: str) -> int:
    escaped = False
    for i, ch in enumerate(text):
        if escaped:
            escaped = False
        elif ch == "\\":
            escaped = True
        elif ch == "'":
            return i
    return -1


def _find_closing_quote(text: str, start: int) -> int:
    escaped = False
    for i in range(start, len(text)):
        ch = text[i]
        if escaped:
            escaped = False
        elif ch == "\\":
            escaped = True
        elif ch == "'":
            return i
    return -1


def _unescape_ts(value: str) -> str:
    table = {"n": "\n", "t": "\t", "r": "\r", "'": "'", '"': '"', "\\": "\\"}
    return re.sub(r"\\(.)", lambda m: table.get(m.group(1), m.group(1)), value)


def _rel(path: Path) -> str:
    return path.relative_to(REPO_ROOT).as_posix()


def parse_ts_strings(path: Path) -> list[SourceEntry]:
    """Parse a flat ``export const object = { key: 'text' }`` table."""
    lines = path.read_text(encoding="utf-8").splitlines()
    section = "General"
    entries: list[SourceEntry] = []
    index = 0
    while index < len(lines):
        line = lines[index]
        section_match = _SECTION_LINE.match(line)
        if section_match:
            section = section_match.group(1).strip()
            index += 1
            continue
        key_match = _KEY_LINE.match(line)
        if not key_match:
            index += 1
            continue
        key, rest = key_match.group(1), key_match.group(2)
        try:
            value, next_index = _read_ts_literal(lines, index, rest)
        except ValueError as exc:
            raise SystemExit(f"{_rel(path)}:{index + 1}: {exc}") from exc
        entries.append(
            SourceEntry(
                key=key,
                msgid=value,
                screen=section,
                source=f"{_rel(path)}:{index + 1}",
                context=CONTEXT_BY_KEY.get(key, ""),
            )
        )
        index = next_index
    return entries


_ID_RE = re.compile(r"\bid:\s*'([^']+)'")
_NAME_RE = re.compile(r"\bname:\s*'([^']+)'")


def parse_item_names(path: Path) -> list[SourceEntry]:
    """Pair artifact/cosmetic ``id`` + ``name`` fields from artifactsMeta.ts.

    Item ids are *not* translated (PLAN.md stage 2); only the display name is
    a catalog msgid. The id is kept in the source key for traceability.
    """
    lines = path.read_text(encoding="utf-8").splitlines()
    sequence: list[tuple[str, str, int]] = []
    for lineno, line in enumerate(lines, 1):
        for match in _ID_RE.finditer(line):
            sequence.append(("id", match.group(1), lineno))
        for match in _NAME_RE.finditer(line):
            sequence.append(("name", match.group(1), lineno))
    entries: list[SourceEntry] = []
    pending_id: tuple[str, int] | None = None
    for kind, value, lineno in sequence:
        if kind == "id":
            pending_id = (value, lineno)
        elif pending_id is not None:
            item_id, _ = pending_id
            screen = "Cosmetics" if item_id.startswith("cosmetic_") else "Items"
            entries.append(
                SourceEntry(
                    key=f"item_{item_id}",
                    msgid=value,
                    screen=screen,
                    source=f"{_rel(path)}:{lineno}",
                )
            )
            pending_id = None
    return entries


# ---------------------------------------------------------------------------
# Copy that grep found in screens but strings.ts does not own
# ---------------------------------------------------------------------------

EXTRA_CODE_STRINGS: list[SourceEntry] = [
    SourceEntry(
        "onb_choice_early",
        "BEFORE 22:00",
        "Onboarding",
        "src/screens/OnboardingParts.tsx:15",
    ),
    SourceEntry(
        "onb_choice_normal",
        "22:00 - 00:00",
        "Onboarding",
        "src/screens/OnboardingParts.tsx:16",
    ),
    SourceEntry(
        "onb_choice_late",
        "AFTER MIDNIGHT",
        "Onboarding",
        "src/screens/OnboardingParts.tsx:17",
    ),
    SourceEntry(
        "onb_your_window",
        "YOUR WINDOW",
        "Onboarding",
        "src/screens/OnboardingParts.tsx:18",
    ),
    SourceEntry(
        "onb_begin",
        "BEGIN",
        "Onboarding",
        "src/screens/OnboardingParts.tsx:19",
    ),
    SourceEntry(
        "onb_min_hours",
        "MIN 7 HOURS",
        "Onboarding",
        "src/screens/OnboardingParts.tsx:20",
    ),
    SourceEntry(
        "onb_title",
        "THE SLEEPY\nKNIGHT",
        "Onboarding",
        "src/screens/OnboardingParts.tsx:24",
        note="Two lines on purpose; see the source comment.",
    ),
    SourceEntry(
        "onb_question",
        "WHEN DO YOU USUALLY GO TO BED?",
        "Onboarding",
        "src/screens/OnboardingParts.tsx:25",
    ),
    SourceEntry(
        "onb_proposal",
        "HERE IS YOUR SLEEP WINDOW, ADVENTURER.",
        "Onboarding",
        "src/screens/OnboardingParts.tsx:26",
    ),
    SourceEntry(
        "onb_accept",
        "ACCEPT",
        "Onboarding",
        "src/screens/OnboardingParts.tsx:27",
    ),
    SourceEntry(
        "onb_adjust",
        "ADJUST",
        "Onboarding",
        "src/screens/OnboardingParts.tsx:28",
    ),
    SourceEntry(
        "chest_caption",
        "One chest every week. One item inside.",
        "Chest",
        "src/screens/ChestParts.tsx:10",
    ),
]


# ---------------------------------------------------------------------------
# Parameterised strings built with template literals in screens
# ---------------------------------------------------------------------------

DYNAMIC_STRINGS: list[SourceEntry] = [
    SourceEntry(
        "dyn_soul_round",
        "ROUND {round} OF {total}",
        "Soul Tether",
        "src/ui/SoulTetherSheet.tsx:195",
        note="Whole sentence: do not concatenate 'Round' + number + 'of'.",
    ),
    SourceEntry(
        "dyn_soul_hint",
        "TAP IN THE GOLD ZONE",
        "Soul Tether",
        "src/ui/SoulTetherSheet.tsx:21",
    ),
    SourceEntry(
        "dyn_duration_hm",
        "{hours}h {minutes}m",
        "Shared",
        "src/ui/window.ts:27",
        note="Used by settings, guide and journal durations.",
    ),
    SourceEntry(
        "dyn_hp_delta",
        "{delta} HP",
        "Journal",
        "src/screens/JournalScreen.tsx:71",
        note="delta is signed: +1, -2 or 0.",
    ),
    SourceEntry(
        "dyn_times_duration",
        "{bed} - {wake} · {duration}",
        "Journal / Guide",
        "src/screens/JournalScreen.tsx:67; src/screens/GuideScreen.tsx:25",
    ),
    SourceEntry(
        "dyn_window_range",
        "{bed} - {wake}",
        "Settings",
        "src/screens/SettingsScreen.tsx:95",
    ),
    SourceEntry(
        "dyn_oracle_window_strip",
        "Your window {bed} - {wake}",
        "Oracle onboarding",
        "src/ui/LumaTavernOverlays.tsx:101",
    ),
    SourceEntry(
        "dyn_mosaic_level",
        "★ LV {level} ★",
        "Mosaic",
        "src/screens/MosaicParts.tsx:115",
    ),
    SourceEntry(
        "dyn_mosaic_streak",
        "STREAK\n{streak}",
        "Mosaic",
        "src/screens/MosaicParts.tsx:116",
        note="Two lines: plaque label then value.",
    ),
    SourceEntry(
        "dyn_mosaic_perfect",
        "PERFECT\n{percent}%",
        "Mosaic",
        "src/screens/MosaicParts.tsx:117",
        note="Two lines: plaque label then value.",
    ),
    SourceEntry(
        "dyn_loot_artifact_armor",
        "Artifact – Armor",
        "Chest",
        "src/screens/ChestReveal.tsx:46",
    ),
    SourceEntry(
        "dyn_loot_artifact_utilities",
        "Artifact – Utilities",
        "Chest",
        "src/screens/ChestReveal.tsx:46",
    ),
    SourceEntry(
        "dyn_loot_cosmetic_charm",
        "Cosmetic – Charm",
        "Chest",
        "src/screens/ChestReveal.tsx:48",
    ),
    SourceEntry(
        "dyn_morning_streak",
        "STREAK {streak}",
        "Morning",
        "src/screens/MorningSheet.tsx:86",
    ),
    SourceEntry(
        "dyn_score_value",
        "Score: {score}",
        "Journal",
        "src/screens/JournalScreen.tsx:57",
    ),
    SourceEntry(
        "dyn_mifit_region",
        "Region: {region}",
        "Mi Fitness",
        "src/screens/MiFitnessParts.tsx:55",
    ),
    SourceEntry(
        "dyn_night_count",
        "{count} night",
        "Shared (plural)",
        "PLAN.md stage 2 (plural forms); template for count strings",
        plural="{count} nights",
        note=(
            "Plural example and reusable count phrase. Russian has three "
            "forms (1 ночь / 2 ночи / 5 ночей), Chinese one."
        ),
    ),
]


# ---------------------------------------------------------------------------
# Merge + report
# ---------------------------------------------------------------------------


def collect_source_entries() -> list[SourceEntry]:
    entries: list[SourceEntry] = []
    for path in (STRINGS_TS, STRINGS_EXTRA_TS):
        if not path.exists():
            raise SystemExit(f"missing source file: {_rel(path)}")
        entries.extend(parse_ts_strings(path))
    if ARTIFACTS_META_TS.exists():
        entries.extend(parse_item_names(ARTIFACTS_META_TS))
    entries.extend(EXTRA_CODE_STRINGS)
    entries.extend(DYNAMIC_STRINGS)
    return entries


def merge_entries(entries: list[SourceEntry]) -> list[CatalogEntry]:
    merged: dict[tuple[str, str], CatalogEntry] = {}
    order: list[tuple[str, str]] = []
    for source in entries:
        identity = (source.context, source.msgid)
        if identity not in merged:
            merged[identity] = CatalogEntry(
                msgid=source.msgid,
                msgid_plural=source.plural,
                context=source.context,
            )
            order.append(identity)
        else:
            existing = merged[identity]
            if existing.msgid_plural != source.plural:
                raise SystemExit(
                    f"conflicting plural for {source.msgid!r}: "
                    f"{existing.msgid_plural!r} vs {source.plural!r}"
                )
        merged[identity].sources.append(source)
    return [merged[identity] for identity in order]


def translator_comments(entry: CatalogEntry) -> list[str]:
    comments: list[str] = []
    for source in entry.sources:
        context = f" context={source.context}" if source.context else ""
        comments.append(
            f"#. key={source.key} screen={source.screen}{context} "
            f"source={source.source}"
        )
        if source.note:
            comments.append(f"#. NOTE: {source.note}")
    return comments


def existing_identities(entries: list[PoEntry]) -> set[tuple[str, str]]:
    return {entry.identity for entry in entries if not (entry.msgid == "" and entry.msgctxt is None)}


def run(dry_run: bool, as_json: bool) -> int:
    sources = collect_source_entries()
    catalog_entries = merge_entries(sources)
    if as_json:
        payload = [
            {
                "key": entry.sources[0].key,
                "keys": [source.key for source in entry.sources],
                "context": entry.context,
                "msgid": entry.msgid,
                "msgid_plural": entry.msgid_plural,
                "screens": [source.screen for source in entry.sources],
            }
            for entry in catalog_entries
        ]
        json.dump(payload, sys.stdout, ensure_ascii=False, indent=2)
        sys.stdout.write("\n")
        return 0

    print(f"Source keys parsed: {len(sources)}")
    print(f"Unique catalog entries: {len(catalog_entries)}")

    failures = 0
    for catalog_name in CATALOGS:
        path = I18N_DIR / catalog_name
        if not path.exists():
            print(f"{catalog_name}: MISSING (run with the catalogs in place)")
            failures += 1
            continue
        try:
            entries, header = parse_po(path)
            nplurals = nplurals_from_header(header)
        except PoParseError as exc:
            print(f"{catalog_name}: cannot parse: {exc}")
            failures += 1
            continue
        present = existing_identities(entries)
        missing = [
            entry for entry in catalog_entries if entry.identity not in present
        ]
        rendered = [
            render_entry(
                msgid=entry.msgid,
                msgid_plural=entry.msgid_plural,
                msgctxt=entry.context or None,
                nplurals=nplurals,
                comments=translator_comments(entry),
            )
            for entry in missing
        ]
        if not missing:
            print(f"{catalog_name}: complete ({len(present)} entries)")
            continue
        verb = "would append" if dry_run else "appended"
        print(f"{catalog_name}: {len(present)} present, {verb} {len(missing)} empty entries")
        for entry in missing:
            first_line = entry.msgid.splitlines()[0]
            context = f" [{entry.context}]" if entry.context else ""
            print(f"  + {first_line}{context}")
        if not dry_run:
            append_entries(path, rendered)
            print("    Fill their msgstr values before committing; check_catalogs.py")
            print("    fails while a translation is empty.")
    return failures


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--dry-run", action="store_true", help="report missing entries, write nothing"
    )
    parser.add_argument(
        "--json", action="store_true", help="dump derived entries as JSON and exit"
    )
    args = parser.parse_args(argv)
    return run(args.dry_run, args.json)


if __name__ == "__main__":
    raise SystemExit(main())
