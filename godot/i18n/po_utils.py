"""Minimal gettext PO reader/writer used by the i18n tooling.

Standard library only: polib is intentionally not a dependency of this
project (see task brief, deliverable 3). The parser understands the subset
of PO that Godot 4.7 imports for us: msgctxt, msgid, msgid_plural,
msgstr[n], translator/extracted comments and multi-line string literals.

Why hand-rolled: the catalogs are generated and checked in CI and on
developer machines that only have Python 3. Godot itself is the consumer;
this module is not shipped into the APK.
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field
from pathlib import Path


class PoParseError(Exception):
    """Raised when a catalog cannot be parsed unambiguously."""


@dataclass
class PoEntry:
    """One message entry (the header entry is returned too)."""

    msgid: str
    msgstr: list[str]
    msgctxt: str | None = None
    msgid_plural: str | None = None
    comments: list[str] = field(default_factory=list)
    line: int = 0

    @property
    def identity(self) -> tuple[str, str]:
        """Identity is (msgctxt, msgid); Godot looks translations up by both."""
        return (self.msgctxt or "", self.msgid)

    @property
    def is_plural(self) -> bool:
        return self.msgid_plural is not None


_DIRECTIVE = re.compile(
    r'^(msgctxt|msgid_plural|msgid|msgstr)(?:\[(\d+)\])?\s+"(.*)"\s*$'
)
_IDENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")

_ESCAPES = {
    "a": "\a",
    "b": "\b",
    "f": "\f",
    "n": "\n",
    "r": "\r",
    "t": "\t",
    "v": "\v",
    "\\": "\\",
    '"': '"',
    "'": "'",
}


def unescape_po(value: str) -> str:
    """Decode the C-style escapes used inside PO string literals."""
    out: list[str] = []
    i = 0
    while i < len(value):
        ch = value[i]
        if ch != "\\":
            out.append(ch)
            i += 1
            continue
        i += 1
        if i >= len(value):
            raise PoParseError("dangling backslash in PO string")
        esc = value[i]
        if esc in _ESCAPES:
            out.append(_ESCAPES[esc])
            i += 1
        elif esc.isdigit():
            digits = value[i : i + 3]
            if len(digits) != 3 or not digits.isdigit():
                raise PoParseError(f"bad octal escape \\{digits!r}")
            out.append(chr(int(digits, 8)))
            i += 3
        else:
            raise PoParseError(f"unknown escape \\{esc}")
    return "".join(out)


def escape_po(value: str) -> str:
    """Encode a string for a PO literal (catalogs stay single-line per string)."""
    return (
        value.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\n", "\\n")
        .replace("\r", "\\r")
        .replace("\t", "\\t")
    )


def parse_po(path: Path) -> tuple[list[PoEntry], str]:
    """Parse *path* and return (entries, header_text).

    The header entry (``msgid ""``) is included in *entries*; callers can use
    :func:`header_fields` on it. Raises :class:`PoParseError` on anything
    ambiguous instead of guessing.
    """
    try:
        raw = path.read_text(encoding="utf-8-sig")
    except UnicodeDecodeError as exc:
        raise PoParseError(f"{path}: not valid UTF-8: {exc}") from exc
    except OSError as exc:
        raise PoParseError(f"{path}: cannot read: {exc}") from exc

    entries: list[PoEntry] = []
    fields: dict[str, str] = {}
    index_msgstr: dict[int, str] = {}
    comments: list[str] = []
    start_line = 0
    last: tuple[str, int | None] | None = None
    seen: set[tuple[str, str]] = set()

    def begin(lineno: int) -> None:
        nonlocal fields, index_msgstr, comments, start_line, last
        if not fields and not index_msgstr and not comments:
            start_line = lineno
            fields = {}
            index_msgstr = {}
            comments = []
            last = None

    def finish(lineno: int) -> None:
        nonlocal fields, index_msgstr, comments, last
        if not fields and not index_msgstr:
            comments = []
            last = None
            return
        if "msgid" not in fields:
            raise PoParseError(f"{path}:{start_line}: entry has no msgid")
        if index_msgstr:
            if "msgid_plural" not in fields:
                raise PoParseError(
                    f"{path}:{start_line}: msgstr[n] without msgid_plural"
                )
            count = max(index_msgstr) + 1
            if sorted(index_msgstr) != list(range(count)):
                raise PoParseError(
                    f"{path}:{start_line}: plural msgstr indices are not contiguous"
                )
            msgstr = [index_msgstr[i] for i in range(count)]
        elif "msgstr" in fields:
            msgstr = [fields["msgstr"]]
        else:
            raise PoParseError(f"{path}:{start_line}: entry has no msgstr")
        entry = PoEntry(
            msgid=fields["msgid"],
            msgstr=msgstr,
            msgctxt=fields.get("msgctxt"),
            msgid_plural=fields.get("msgid_plural"),
            comments=list(comments),
            line=start_line,
        )
        if not (entry.msgid == "" and entry.msgctxt is None):
            if entry.identity in seen:
                raise PoParseError(
                    f"{path}:{start_line}: duplicate entry for "
                    f"context={entry.msgctxt!r} msgid={entry.msgid!r}"
                )
            seen.add(entry.identity)
        entries.append(entry)
        fields, index_msgstr, comments, last = {}, {}, [], None

    lines = raw.splitlines()
    for lineno, raw_line in enumerate(lines, 1):
        line = raw_line.strip()
        if not line:
            finish(lineno)
            continue
        if line.startswith("#"):
            # #~ marks an obsolete entry in gettext; Godot does not load it,
            # so keep it out of the identity set but leave it untouched.
            begin(lineno)
            if not line.startswith("#~"):
                comments.append(raw_line.rstrip())
            continue
        if line.startswith('"'):
            if last is None:
                raise PoParseError(f"{path}:{lineno}: string continuation without directive")
            name, idx = last
            value = unescape_po(_literal_value(line, path, lineno))
            if idx is None:
                fields[name] += value
            else:
                index_msgstr[idx] += value
            continue
        match = _DIRECTIVE.match(line)
        if not match:
            raise PoParseError(f"{path}:{lineno}: cannot parse line {line!r}")
        begin(lineno)
        name, idx_raw, literal = match.group(1), match.group(2), match.group(3)
        value = unescape_po(literal)
        if name == "msgstr" and idx_raw is not None:
            idx = int(idx_raw)
            if idx in index_msgstr:
                raise PoParseError(f"{path}:{lineno}: duplicate msgstr[{idx}]")
            index_msgstr[idx] = value
            last = (name, idx)
        else:
            if name in fields:
                raise PoParseError(f"{path}:{lineno}: duplicate {name}")
            fields[name] = value
            last = (name, None)
    finish(len(lines) + 1)

    header = ""
    if entries and entries[0].msgid == "" and entries[0].msgctxt is None:
        header = entries[0].msgstr[0]
    return entries, header


def _literal_value(line: str, path: Path, lineno: int) -> str:
    match = re.match(r'^"(.*)"\s*$', line)
    if not match:
        raise PoParseError(f"{path}:{lineno}: malformed string literal")
    return match.group(1)


def header_fields(header_text: str) -> dict[str, str]:
    """Split a PO header msgstr into ``Key: value`` pairs."""
    fields: dict[str, str] = {}
    for line in header_text.splitlines():
        if ":" not in line:
            continue
        key, value = line.split(":", 1)
        fields[key.strip()] = value.strip()
    return fields


def nplurals_from_header(header_text: str) -> int:
    """Read ``nplurals=N`` from a Plural-Forms header."""
    match = re.search(r"Plural-Forms\s*:\s*(.+)", header_text)
    if not match:
        raise PoParseError("header has no Plural-Forms")
    number = re.search(r"nplurals\s*=\s*(\d+)", match.group(1))
    if not number:
        raise PoParseError("Plural-Forms has no nplurals")
    return int(number.group(1))


def render_entry(
    *,
    msgid: str,
    msgid_plural: str | None = None,
    msgctxt: str | None = None,
    nplurals: int = 1,
    comments: list[str] | None = None,
) -> str:
    """Render an entry with empty msgstr values (used by extract_strings.py)."""
    out: list[str] = list(comments or [])
    if msgctxt is not None:
        out.append(f'msgctxt "{escape_po(msgctxt)}"')
    out.append(f'msgid "{escape_po(msgid)}"')
    if msgid_plural is not None:
        out.append(f'msgid_plural "{escape_po(msgid_plural)}"')
        for index in range(nplurals):
            out.append(f'msgstr[{index}] ""')
    else:
        out.append('msgstr ""')
    return "\n".join(out)


def append_entries(path: Path, rendered: list[str]) -> None:
    """Append entries to *path* without touching a single existing byte."""
    if not rendered:
        return
    text = path.read_text(encoding="utf-8")
    if text and not text.endswith("\n"):
        text += "\n"
    if text and not text.endswith("\n\n"):
        text += "\n"
    text += "\n\n".join(rendered) + "\n"
    path.write_text(text, encoding="utf-8")
