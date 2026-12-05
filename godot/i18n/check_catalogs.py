#!/usr/bin/env python3
"""Validate the three gettext catalogs. Exit non-zero on any problem.

Checks
------
* every PO file parses (UTF-8, balanced literals, no duplicate identities);
* every msgid present in one catalog is present in all three;
* no msgstr is empty, unless its identity is listed in the allow-empty flag
  file (``allow_empty.txt`` next to this script by default; see README);
* ``{name}`` placeholders are identical between msgid and every msgstr form;
* each language declares the right ``nplurals`` and a plural formula that
  produces the right categories (Russian 1/2/5/11/21…, Chinese always 0);
* plural entries carry exactly ``nplurals`` translations.

Standard library only — polib is not installed in this workspace.
"""

from __future__ import annotations

import argparse
import re
import sys
from collections import Counter
from pathlib import Path

from po_utils import (
    PoEntry,
    PoParseError,
    header_fields,
    parse_po,
)

I18N_DIR = Path(__file__).resolve().parent
CATALOGS = ("en.po", "ru.po", "zh_Hans.po")

EXPECTED: dict[str, dict[str, object]] = {
    "en.po": {
        "language": "en",
        "nplurals": 2,
        "plural_samples": {0: 1, 1: 0, 2: 1},
    },
    "ru.po": {
        "language": "ru",
        "nplurals": 3,
        "plural_samples": {
            0: 2,
            1: 0,
            2: 1,
            5: 2,
            11: 2,
            21: 0,
            22: 1,
            25: 2,
            101: 0,
            111: 2,
        },
    },
    "zh_Hans.po": {
        "language": "zh_hans",
        "nplurals": 1,
        "plural_samples": {0: 0, 1: 0, 5: 0, 11: 0, 21: 0},
    },
}

PLACEHOLDER = re.compile(r"\{([A-Za-z0-9_]+)\}")
PLURAL_HEADER = re.compile(
    r"nplurals\s*=\s*(\d+)\s*;\s*plural\s*=\s*([^;]+)", re.IGNORECASE
)


class FormulaError(ValueError):
    pass


# ---------------------------------------------------------------------------
# gettext plural formula evaluator (C/JS-like integer expressions)
# ---------------------------------------------------------------------------

_TOKEN = re.compile(
    r"(?:(\d+)|([A-Za-z_][A-Za-z0-9_]*)|(==|!=|<=|>=|&&|\|\||[-+*/%<>?:()]))"
)


def _tokenize(expression: str) -> list[tuple[str, str]]:
    tokens: list[tuple[str, str]] = []
    position = 0
    while position < len(expression):
        if expression[position].isspace():
            position += 1
            continue
        match = _TOKEN.match(expression, position)
        if not match:
            raise FormulaError(
                f"unexpected character {expression[position]!r} in {expression!r}"
            )
        number, ident, operator = match.groups()
        if number is not None:
            tokens.append(("number", number))
        elif ident is not None:
            tokens.append(("ident", ident))
        else:
            tokens.append(("op", operator))
        position = match.end()
    tokens.append(("eof", ""))
    return tokens


class _Parser:
    def __init__(self, expression: str) -> None:
        self.tokens = _tokenize(expression)
        self.index = 0

    def peek(self) -> tuple[str, str]:
        return self.tokens[self.index]

    def take(self) -> tuple[str, str]:
        token = self.tokens[self.index]
        self.index += 1
        return token

    def accept(self, value: str) -> bool:
        if self.peek() == ("op", value):
            self.index += 1
            return True
        return False

    def expect(self, value: str) -> None:
        if not self.accept(value):
            raise FormulaError(f"expected {value!r}, got {self.peek()!r}")

    def parse(self) -> int:
        value = self._ternary()
        if self.peek()[0] != "eof":
            raise FormulaError(f"trailing token {self.peek()!r}")
        return int(value)

    def _ternary(self) -> int:
        condition = self._or()
        if self.accept("?"):
            when_true = self._ternary()
            self.expect(":")
            when_false = self._ternary()
            return when_true if condition else when_false
        return condition

    def _or(self) -> int:
        value = self._and()
        while self.accept("||"):
            right = self._and()
            value = 1 if (value or right) else 0
        return value

    def _and(self) -> int:
        value = self._equality()
        while self.accept("&&"):
            right = self._equality()
            value = 1 if (value and right) else 0
        return value

    def _equality(self) -> int:
        value = self._relational()
        while True:
            if self.accept("=="):
                value = 1 if value == self._relational() else 0
            elif self.accept("!="):
                value = 1 if value != self._relational() else 0
            else:
                return int(value)

    def _relational(self) -> int:
        value = self._additive()
        while True:
            if self.accept("<"):
                value = 1 if value < self._additive() else 0
            elif self.accept(">"):
                value = 1 if value > self._additive() else 0
            elif self.accept("<="):
                value = 1 if value <= self._additive() else 0
            elif self.accept(">="):
                value = 1 if value >= self._additive() else 0
            else:
                return int(value)

    def _additive(self) -> int:
        value = self._multiplicative()
        while True:
            if self.accept("+"):
                value += self._multiplicative()
            elif self.accept("-"):
                value -= self._multiplicative()
            else:
                return int(value)

    def _multiplicative(self) -> int:
        value = self._unary()
        while True:
            if self.accept("*"):
                value *= self._unary()
            elif self.accept("/"):
                divisor = self._unary()
                if divisor == 0:
                    raise FormulaError("division by zero")
                value = int(value / divisor)
            elif self.accept("%"):
                divisor = self._unary()
                if divisor == 0:
                    raise FormulaError("modulo by zero")
                value %= divisor
            else:
                return int(value)

    def _unary(self) -> int:
        if self.accept("!"):
            return 0 if self._unary() else 1
        if self.accept("-"):
            return -self._unary()
        kind, value = self.take()
        if kind == "number":
            return int(value)
        if kind == "ident":
            if value != "n":
                raise FormulaError(f"unknown variable {value!r}; only 'n' is allowed")
            return self.n
        if (kind, value) == ("op", "("):
            result = self._ternary()
            self.expect(")")
            return result
        raise FormulaError(f"unexpected token {(kind, value)!r}")


def eval_formula(expression: str, n: int) -> int:
    parser = _Parser(expression)
    parser.n = n  # type: ignore[attr-defined]
    return parser.parse()


def placeholders(text: str) -> Counter[str]:
    return Counter(PLACEHOLDER.findall(text))


def load_allow_empty(path: Path | None) -> set[tuple[str, str]]:
    """Read ``context|msgid`` or bare ``msgid`` lines; '#' starts a comment."""
    allowed: set[tuple[str, str]] = set()
    if path is None or not path.exists():
        return allowed
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if "|" in line:
            context, msgid = line.split("|", 1)
            allowed.add((context.strip(), msgid.strip()))
        else:
            allowed.add(("", line))
    return allowed


def is_header(entry: PoEntry) -> bool:
    return entry.msgid == "" and entry.msgctxt is None


def check_catalog(
    path: Path,
    expected: dict[str, object],
    allow_empty: set[tuple[str, str]],
) -> tuple[dict[tuple[str, str], PoEntry], list[str]]:
    errors: list[str] = []
    try:
        entries, header = parse_po(path)
    except PoParseError as exc:
        return {}, [str(exc)]
    if not entries or not is_header(entries[0]):
        return {}, [f"{path.name}: missing PO header entry"]

    fields = header_fields(header)
    language = fields.get("Language", "")
    if language.replace("-", "_").lower() != str(expected["language"]):
        errors.append(
            f"{path.name}: header Language is {language!r}, expected "
            f"{expected['language']!r}"
        )
    charset = fields.get("Content-Type", "")
    if "charset=UTF-8" not in charset.replace("utf-8", "UTF-8"):
        errors.append(f"{path.name}: header Content-Type must declare charset=UTF-8")

    plural_match = PLURAL_HEADER.search(header)
    if not plural_match:
        errors.append(f"{path.name}: header has no usable Plural-Forms")
        nplurals = int(str(expected["nplurals"]))
    else:
        header_nplurals = int(plural_match.group(1))
        formula = plural_match.group(2).strip()
        if header_nplurals != int(str(expected["nplurals"])):
            errors.append(
                f"{path.name}: nplurals={header_nplurals}, expected "
                f"{expected['nplurals']}"
            )
        nplurals = header_nplurals
        samples: dict[int, int] = expected["plural_samples"]  # type: ignore[assignment]
        try:
            for n, want in samples.items():
                got = eval_formula(formula, n)
                if got != want:
                    errors.append(
                        f"{path.name}: plural formula gives {got} for n={n}, "
                        f"expected {want}"
                    )
            for n in range(0, 201):
                got = eval_formula(formula, n)
                if not 0 <= got < header_nplurals:
                    errors.append(
                        f"{path.name}: plural formula gives out-of-range "
                        f"index {got} for n={n}"
                    )
                    break
        except FormulaError as exc:
            errors.append(f"{path.name}: bad plural formula: {exc}")
        except ZeroDivisionError as exc:
            errors.append(f"{path.name}: bad plural formula: {exc}")

    by_identity: dict[tuple[str, str], PoEntry] = {}
    for entry in entries:
        if is_header(entry):
            continue
        by_identity[entry.identity] = entry
        label = entry.msgid.splitlines()[0] if entry.msgid else "(empty msgid)"
        if entry.msgctxt:
            label = f"[{entry.msgctxt}] {label}"
        if entry.msgid_plural is not None:
            if len(entry.msgstr) != nplurals:
                errors.append(
                    f"{path.name}:{entry.line}: {label!r} has "
                    f"{len(entry.msgstr)} plural forms, expected {nplurals}"
                )
        elif len(entry.msgstr) != 1:
            errors.append(
                f"{path.name}:{entry.line}: {label!r} is singular but has "
                f"{len(entry.msgstr)} msgstr values"
            )

        expected_placeholders = placeholders(entry.msgid)
        if entry.msgid_plural is not None:
            expected_placeholders |= placeholders(entry.msgid_plural)
        allowed = entry.identity in allow_empty or ("", entry.msgid) in allow_empty
        for index, msgstr in enumerate(entry.msgstr):
            suffix = f"[{index}]" if entry.msgid_plural is not None else ""
            if not msgstr.strip() and not allowed:
                errors.append(
                    f"{path.name}:{entry.line}: empty msgstr{suffix} for {label!r}"
                )
            actual = placeholders(msgstr)
            if actual != expected_placeholders:
                errors.append(
                    f"{path.name}:{entry.line}: placeholder mismatch for "
                    f"{label!r}: msgid has {dict(expected_placeholders)}, "
                    f"msgstr{suffix} has {dict(actual)}"
                )
    return by_identity, errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--allow-empty-file",
        type=Path,
        default=I18N_DIR / "allow_empty.txt",
        help="flag file with msgids allowed to stay untranslated",
    )
    args = parser.parse_args(argv)

    allow_empty = load_allow_empty(args.allow_empty_file)
    all_errors: list[str] = []
    catalogs: dict[str, dict[tuple[str, str], PoEntry]] = {}
    for name in CATALOGS:
        path = I18N_DIR / name
        if not path.exists():
            all_errors.append(f"{name}: file is missing")
            catalogs[name] = {}
            continue
        by_identity, errors = check_catalog(path, EXPECTED[name], allow_empty)
        catalogs[name] = by_identity
        all_errors.extend(errors)
        print(f"{name}: {len(by_identity)} entries, {len(errors)} local problem(s)")

    union: set[tuple[str, str]] = set()
    for by_identity in catalogs.values():
        union |= set(by_identity)
    for identity in sorted(union):
        missing_in = [name for name in CATALOGS if identity not in catalogs[name]]
        if missing_in:
            context, msgid = identity
            label = f"[{context}] {msgid}" if context else msgid
            all_errors.append(
                f"missing msgid {label!r} in {', '.join(missing_in)}"
            )

    if allow_empty:
        print(f"allow-empty identities: {len(allow_empty)}")
    if all_errors:
        print(f"\nFAILED: {len(all_errors)} problem(s)", file=sys.stderr)
        for error in all_errors:
            print(f"  - {error}", file=sys.stderr)
        return 1
    print(f"\nOK: {len(union)} msgids complete in all {len(CATALOGS)} catalogs")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
