#!/usr/bin/env python3
"""Fast, deterministic static guardrails for repository hygiene and safety.

Runs four checks (pure Python 3 stdlib, zero external dependencies):
  1. SDEF Validation: parses Apps/macOS/Resources/Studio.sdef, checks valid XML,
     unique 8-char command codes, unique 4-char property codes, and zero brand names.
  2. Plist Validation: parses every Info.plist under Apps/ with plistlib and
     verifies Apps/macOS/Info.plist enables AppleScript with Studio.sdef.
  3. Localization Comment-Conflict Lint: scans Swift sources under Packages/ and Apps/
     for NSLocalizedString("key", comment: "...") and Text("key", comment: "...") and
     fails if the same key appears with conflicting non-empty comments.
  4. Blocking UserDefaults Observer Check: verifies zero Swift files under Apps/ or
     Packages/ combine UserDefaults.didChangeNotification with queue: .main.
"""

from __future__ import annotations

import os
import plistlib
import re
import sys
import xml.etree.ElementTree as ET
from collections import defaultdict
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
SKIP_DIRS = {".build", "checkouts", "DerivedData", ".git"}


def iter_swift_files(roots: list[Path]) -> list[Path]:
    found: list[Path] = []
    for root in roots:
        if not root.is_dir():
            continue
        for dirpath, dirnames, filenames in os.walk(root):
            dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
            for name in sorted(filenames):
                if name.endswith(".swift"):
                    found.append(Path(dirpath) / name)
    return found


def load_brand_tokens() -> list[str]:
    """Reads brand names from Config/Brand.xcconfig so this script stays brand-neutral."""
    brand_file = REPO_ROOT / "Config" / "Brand.xcconfig"
    if not brand_file.is_file():
        return []
    tokens: set[str] = set()
    for line in brand_file.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("//"):
            continue
        key, sep, value = stripped.partition("=")
        if not sep:
            continue
        if key.strip() in {"APP_DISPLAY_NAME", "APP_PRODUCT_NAME"}:
            token = value.strip()
            if token:
                tokens.add(token.lower())
    return sorted(tokens)


def check_sdef() -> list[str]:
    errors: list[str] = []
    sdef_path = REPO_ROOT / "Apps" / "macOS" / "Resources" / "Studio.sdef"
    if not sdef_path.is_file():
        return [f"Missing SDEF file: {sdef_path.relative_to(REPO_ROOT)}"]

    raw_text = sdef_path.read_text(encoding="utf-8")
    try:
        root = ET.fromstring(raw_text)
    except ET.ParseError as exc:
        return [f"{sdef_path.relative_to(REPO_ROOT)}: invalid XML ({exc})"]

    command_codes: dict[str, str] = {}
    commands = list(root.iter("command"))
    if not commands:
        errors.append(f"{sdef_path.relative_to(REPO_ROOT)}: expected at least one <command> element")
    for cmd in commands:
        name = cmd.attrib.get("name", "<unnamed>")
        code = cmd.attrib.get("code", "")
        if len(code) != 8:
            errors.append(
                f"{sdef_path.relative_to(REPO_ROOT)}: command '{name}' code '{code}' must be 8 characters"
            )
        elif code in command_codes:
            errors.append(
                f"{sdef_path.relative_to(REPO_ROOT)}: duplicate command code '{code}' "
                f"on '{command_codes[code]}' and '{name}'"
            )
        else:
            command_codes[code] = name

    property_codes: dict[str, str] = {}
    properties = list(root.iter("property"))
    if not properties:
        errors.append(f"{sdef_path.relative_to(REPO_ROOT)}: expected at least one <property> element")
    for prop in properties:
        name = prop.attrib.get("name", "<unnamed>")
        code = prop.attrib.get("code", "")
        if len(code) != 4:
            errors.append(
                f"{sdef_path.relative_to(REPO_ROOT)}: property '{name}' code '{code}' must be 4 characters"
            )
        elif code in property_codes:
            errors.append(
                f"{sdef_path.relative_to(REPO_ROOT)}: duplicate property code '{code}' "
                f"on '{property_codes[code]}' and '{name}'"
            )
        else:
            property_codes[code] = name

    brand_tokens = load_brand_tokens()
    if not brand_tokens:
        errors.append("Config/Brand.xcconfig: could not read APP_DISPLAY_NAME / APP_PRODUCT_NAME")
    else:
        lowered = raw_text.lower()
        for token in brand_tokens:
            if token in lowered:
                errors.append(
                    f"{sdef_path.relative_to(REPO_ROOT)}: contains brand name token (must stay brand-neutral)"
                )

    return errors


def check_plists() -> list[str]:
    errors: list[str] = []
    apps_dir = REPO_ROOT / "Apps"
    plists: list[Path] = []
    for dirpath, dirnames, filenames in os.walk(apps_dir):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
        for name in sorted(filenames):
            if name == "Info.plist":
                plists.append(Path(dirpath) / name)

    if not plists:
        return ["No Info.plist files found under Apps/"]

    mac_plist_path = REPO_ROOT / "Apps" / "macOS" / "Info.plist"
    mac_plist_seen = False

    for plist_path in plists:
        rel = plist_path.relative_to(REPO_ROOT)
        try:
            with plist_path.open("rb") as handle:
                data = plistlib.load(handle)
        except Exception as exc:  # noqa: BLE001
            errors.append(f"{rel}: failed to parse plist ({exc})")
            continue

        if not isinstance(data, dict):
            errors.append(f"{rel}: top-level plist object must be a dictionary")
            continue

        if plist_path == mac_plist_path:
            mac_plist_seen = True
            if data.get("NSAppleScriptEnabled") is not True:
                errors.append(f"{rel}: NSAppleScriptEnabled must be true")
            if data.get("OSAScriptingDefinition") != "Studio.sdef":
                errors.append(
                    f"{rel}: OSAScriptingDefinition must be 'Studio.sdef' "
                    f"(found {data.get('OSAScriptingDefinition')!r})"
                )

    if not mac_plist_seen:
        errors.append("Missing required Apps/macOS/Info.plist")

    return errors


def strip_swift_comments(source: str) -> str:
    """Replaces Swift // and nested /* */ comments with spaces while preserving line count and string literals."""
    out: list[str] = []
    i = 0
    n = len(source)

    while i < n:
        ch = source[i]
        # Line comment
        if source.startswith("//", i):
            while i < n and source[i] != "\n":
                out.append(" ")
                i += 1
            continue
        # Nested block comment
        if source.startswith("/*", i):
            depth = 1
            out.append("  ")
            i += 2
            while i < n and depth > 0:
                if source.startswith("/*", i):
                    depth += 1
                    out.append("  ")
                    i += 2
                elif source.startswith("*/", i):
                    depth -= 1
                    out.append("  ")
                    i += 2
                elif source[i] == "\n":
                    out.append("\n")
                    i += 1
                else:
                    out.append(" ")
                    i += 1
            continue
        # String literal (plain, multiline, raw)
        if ch in ('"', "#"):
            match = re.match(r'(#*)("""|")', source[i:])
            if match:
                hashes = len(match.group(1))
                quotes = match.group(2)
                close = quotes + ("#" * hashes)
                escape = "\\" + ("#" * hashes)
                start_len = len(match.group(0))
                out.append(source[i : i + start_len])
                i += start_len
                while i < n:
                    if source.startswith(close, i):
                        out.append(close)
                        i += len(close)
                        break
                    if source.startswith(escape, i):
                        nxt = i + len(escape)
                        if nxt < n and source[nxt] == "(":
                            out.append(source[i : nxt + 1])
                            i = nxt + 1
                            depth = 1
                            while i < n and depth > 0:
                                c = source[i]
                                if c == "(":
                                    depth += 1
                                elif c == ")":
                                    depth -= 1
                                out.append(c)
                                i += 1
                            continue
                        end_esc = min(nxt + 1, n)
                        out.append(source[i:end_esc])
                        i = end_esc
                        continue
                    out.append(source[i])
                    i += 1
                continue
        out.append(ch)
        i += 1

    return "".join(out)


def find_balanced_call_end(text: str, open_paren_index: int) -> int:
    """Returns the index of the matching ')' for text[open_paren_index] == '(', or -1 if unbalanced."""
    depth = 0
    i = open_paren_index
    n = len(text)
    while i < n:
        ch = text[i]
        if ch == '"':
            # Skip plain or multiline string literal
            if text.startswith('"""', i):
                i += 3
                while i < n and not text.startswith('"""', i):
                    if text[i] == "\\":
                        i += 2
                        continue
                    i += 1
                i += 3
                continue
            i += 1
            while i < n and text[i] != '"':
                if text[i] == "\\":
                    i += 2
                    continue
                i += 1
            i += 1
            continue
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


def parse_swift_string_literal(text: str, pos: int) -> tuple[str | None, int]:
    """Parses a single-line plain Swift string literal starting at pos. Returns (value_or_None, next_pos)."""
    n = len(text)
    while pos < n and text[pos].isspace():
        pos += 1
    if pos >= n or text[pos] != '"' or text.startswith('"""', pos):
        return None, pos
    i = pos + 1
    chars: list[str] = []
    while i < n:
        ch = text[i]
        if ch == "\\":
            if i + 1 < n and text[i + 1] == "(":
                # Interpolated string: not a static localization key/comment
                return None, i
            if i + 1 < n:
                esc = text[i + 1]
                mapping = {"n": "\n", "r": "\r", "t": "\t", '"': '"', "\\": "\\"}
                chars.append(mapping.get(esc, esc))
                i += 2
                continue
        if ch == '"':
            return "".join(chars), i + 1
        if ch == "\n":
            return None, i
        chars.append(ch)
        i += 1
    return None, n


LOCALIZED_CALL_RE = re.compile(r"\b(?:NSLocalizedString|Text)\s*\(")
COMMENT_ARG_RE = re.compile(r",\s*comment\s*:\s*")


def check_localization_comments() -> list[str]:
    roots = [REPO_ROOT / "Packages", REPO_ROOT / "Apps"]
    # key -> {comment -> [(rel_path, line_number), ...]}
    seen: dict[str, dict[str, list[tuple[str, int]]]] = defaultdict(lambda: defaultdict(list))

    for path in iter_swift_files(roots):
        source = path.read_text(encoding="utf-8")
        cleaned = strip_swift_comments(source)
        rel = str(path.relative_to(REPO_ROOT))

        for match in LOCALIZED_CALL_RE.finditer(cleaned):
            open_idx = match.end() - 1
            close_idx = find_balanced_call_end(cleaned, open_idx)
            if close_idx == -1:
                continue
            args = cleaned[open_idx + 1 : close_idx]
            key, next_pos = parse_swift_string_literal(args, 0)
            if not key:
                continue
            comment_match = COMMENT_ARG_RE.search(args, next_pos)
            if not comment_match:
                continue
            comment, _ = parse_swift_string_literal(args, comment_match.end())
            if not comment:
                continue
            line_num = cleaned.count("\n", 0, match.start()) + 1
            seen[key][comment].append((rel, line_num))

    errors: list[str] = []
    for key in sorted(seen):
        comments = seen[key]
        if len(comments) > 1:
            details = "; ".join(
                f"{comment!r} at {', '.join(f'{p}:{ln}' for p, ln in locs)}"
                for comment, locs in sorted(comments.items())
            )
            errors.append(f"Conflicting localization comments for key {key!r}: {details}")
    return errors


ADD_OBSERVER_RE = re.compile(r"\baddObserver\s*\(")
MAIN_QUEUE_RE = re.compile(r"\bqueue\s*:\s*(?:OperationQueue\s*\.)?\.?main\b")
DEFAULTS_DID_CHANGE_RE = re.compile(r"\bUserDefaults\.didChangeNotification\b")


def check_blocking_defaults_observers() -> list[str]:
    errors: list[str] = []
    roots = [REPO_ROOT / "Apps", REPO_ROOT / "Packages"]

    for path in iter_swift_files(roots):
        source = path.read_text(encoding="utf-8")
        if "UserDefaults.didChangeNotification" not in source:
            continue
        cleaned = strip_swift_comments(source)
        if not DEFAULTS_DID_CHANGE_RE.search(cleaned):
            continue
        rel = str(path.relative_to(REPO_ROOT))
        flagged_lines: set[int] = set()

        for match in ADD_OBSERVER_RE.finditer(cleaned):
            open_idx = match.end() - 1
            close_idx = find_balanced_call_end(cleaned, open_idx)
            if close_idx == -1:
                continue
            call_body = cleaned[open_idx : close_idx + 1]
            if DEFAULTS_DID_CHANGE_RE.search(call_body) and MAIN_QUEUE_RE.search(call_body):
                line_num = cleaned.count("\n", 0, match.start()) + 1
                flagged_lines.add(line_num)

        # Fallback: catch non-standard helper calls combining both tokens within a tight 6-line window.
        lines = cleaned.splitlines()
        for idx, line in enumerate(lines):
            if DEFAULTS_DID_CHANGE_RE.search(line):
                window = "\n".join(lines[max(0, idx - 3) : min(len(lines), idx + 4)])
                if MAIN_QUEUE_RE.search(window):
                    flagged_lines.add(idx + 1)

        for line_num in sorted(flagged_lines):
            errors.append(
                f"{rel}:{line_num}: UserDefaults.didChangeNotification must not use queue: .main "
                "(use DefaultsChangeObserver or queue: nil)"
            )

    return errors


def main() -> int:
    checks = [
        ("SDEF validation", check_sdef),
        ("Plist validation", check_plists),
        ("Localization comment-conflict lint", check_localization_comments),
        ("Blocking UserDefaults observer check", check_blocking_defaults_observers),
    ]

    failed = False
    for name, fn in checks:
        errors = fn()
        if errors:
            failed = True
            print(f"[FAIL] {name}")
            for err in errors:
                print(f"  - {err}")
        else:
            print(f"[PASS] {name}")

    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
