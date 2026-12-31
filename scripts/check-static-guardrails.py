#!/usr/bin/env python3
"""Fast, deterministic static guardrails for repository hygiene and safety.

Runs eight checks (pure Python 3 stdlib, zero external dependencies):
  1. SDEF Validation: parses Apps/macOS/Resources/Studio.sdef, checks valid XML,
     unique 8-char command codes, unique 4-char property codes, and zero brand names.
  2. Plist Validation: parses every Info.plist under Apps/ with plistlib and
     verifies Apps/macOS/Info.plist enables AppleScript with Studio.sdef.
  3. Localization Comment-Conflict Lint: scans Swift sources under Packages/ and Apps/
     for NSLocalizedString("key", comment: "...") and Text("key", comment: "...") and
     fails if the same key appears with conflicting non-empty comments.
  4. Blocking UserDefaults Observer Check: verifies zero Swift files under Apps/ or
     Packages/ combine UserDefaults.didChangeNotification with queue: .main.
  5. Single File-Importer Coordinator Gate: forbids raw .fileImporter( outside
     FileImporterCoordinator.swift to prevent stacked iOS sheet regressions.
  6. PDFAction <-> Info.plist NSServices & PDFOverview Parity: verifies every PDFAction
     matches Apps/macOS/Info.plist performPDFAction entries, serviceTitle, and PDFOverview.
  7. FileLabAction <-> FileLabOverview Parity: verifies every FileLabAction appears in
     FileLabOverview Category.actions and keywords(for:).
  8. Duplicate Non-Private Top-Level Type Detector: verifies no two files in the same
     Swift module declare the same non-private top-level type under overlapping platforms.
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


STRING_OPEN_RE = re.compile(r'(#*)("""|")')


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
            match = STRING_OPEN_RE.match(source, i)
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


def mask_swift_comments_and_strings(source: str) -> str:
    """Replaces comments and string literal contents with spaces while preserving line count."""
    out: list[str] = []
    i = 0
    n = len(source)

    while i < n:
        ch = source[i]
        if source.startswith("//", i):
            while i < n and source[i] != "\n":
                out.append(" ")
                i += 1
            continue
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
        if ch in ('"', "#"):
            match = STRING_OPEN_RE.match(source, i)
            if match:
                hashes = len(match.group(1))
                quotes = match.group(2)
                close = quotes + ("#" * hashes)
                escape = "\\" + ("#" * hashes)
                start_len = len(match.group(0))
                out.append(" " * start_len)
                i += start_len
                while i < n:
                    if source.startswith(close, i):
                        out.append(" " * len(close))
                        i += len(close)
                        break
                    if source.startswith(escape, i):
                        nxt = i + len(escape)
                        if nxt < n and source[nxt] == "(":
                            out.append(" " * (len(escape) + 1))
                            i = nxt + 1
                            depth = 1
                            while i < n and depth > 0:
                                c = source[i]
                                if c == "(":
                                    depth += 1
                                elif c == ")":
                                    depth -= 1
                                out.append("\n" if c == "\n" else " ")
                                i += 1
                            continue
                        end_esc = min(nxt + 1, n)
                        for c in source[i:end_esc]:
                            out.append("\n" if c == "\n" else " ")
                        i = end_esc
                        continue
                    out.append("\n" if source[i] == "\n" else " ")
                    i += 1
                continue
        out.append(ch)
        i += 1

    return "".join(out)


def find_balanced_delimiter_end(masked: str, open_idx: int, open_ch: str, close_ch: str) -> int:
    """Returns matching close_ch index for masked[open_idx] == open_ch, or -1 if unbalanced."""
    depth = 0
    for idx in range(open_idx, len(masked)):
        ch = masked[idx]
        if ch == open_ch:
            depth += 1
        elif ch == close_ch:
            depth -= 1
            if depth == 0:
                return idx
    return -1


def extract_enum_cases(source: str, enum_name: str) -> dict[str, str]:
    """Parses top-level Swift enum cases into {case_name: raw_value}."""
    cleaned = strip_swift_comments(source)
    masked = mask_swift_comments_and_strings(source)
    enum_re = re.compile(rf"\benum\s+{re.escape(enum_name)}\b[^{{]*\{{")
    match = enum_re.search(masked)
    if not match:
        return {}

    open_brace = match.end() - 1
    close_brace = find_balanced_delimiter_end(masked, open_brace, "{", "}")
    if close_brace == -1:
        return {}

    body_cleaned = cleaned[open_brace + 1 : close_brace]
    body_masked = masked[open_brace + 1 : close_brace]

    cases: dict[str, str] = {}
    depth = 0
    for raw_line, masked_line in zip(body_cleaned.splitlines(), body_masked.splitlines()):
        stripped = raw_line.strip()
        if depth == 0:
            case_match = re.match(r"^(?:indirect\s+)?case\s+(.+)$", stripped)
            if case_match and not stripped.startswith("case ."):
                for item in case_match.group(1).split(","):
                    entry = item.strip()
                    if not entry:
                        continue
                    item_match = re.match(
                        r'^([A-Za-z_][A-Za-z0-9_]*)(?:\s*=\s*"([^"]*)")?$',
                        entry,
                    )
                    if item_match:
                        name = item_match.group(1)
                        raw_val = item_match.group(2) if item_match.group(2) is not None else name
                        cases[name] = raw_val
        depth += masked_line.count("{") - masked_line.count("}")
        if depth < 0:
            depth = 0
    return cases


def extract_service_titles(source: str) -> dict[str, str]:
    """Parses `var serviceTitle: String` switch cases from PDFServiceRequest.swift."""
    cleaned = strip_swift_comments(source)
    masked = mask_swift_comments_and_strings(source)
    prop_match = re.search(r"\bvar\s+serviceTitle\s*:\s*String\s*\{", masked)
    if not prop_match:
        return {}

    open_brace = prop_match.end() - 1
    close_brace = find_balanced_delimiter_end(masked, open_brace, "{", "}")
    if close_brace == -1:
        return {}

    body = cleaned[open_brace + 1 : close_brace]
    titles: dict[str, str] = {}
    case_re = re.compile(r"\bcase\s+\.([A-Za-z_][A-Za-z0-9_]*)\s*:\s*(?:return\s+)?")
    for match in case_re.finditer(body):
        title, _ = parse_swift_string_literal(body, match.end())
        if title is not None:
            titles[match.group(1)] = title
    return titles


def extract_overview_actions_and_keywords(
    source: str, action_type: str
) -> tuple[list[str], list[str], list[str]]:
    """Extracts action names from `var actions: [ActionType]` and `func keywords(for action: ActionType)`."""
    masked = mask_swift_comments_and_strings(source)
    parse_errors: list[str] = []

    actions_list: list[str] = []
    actions_match = re.search(rf"\bvar\s+actions\s*:\s*\[\s*{re.escape(action_type)}\s*\]\s*\{{", masked)
    if not actions_match:
        parse_errors.append(f"could not locate `var actions: [{action_type}]`")
    else:
        open_brace = actions_match.end() - 1
        close_brace = find_balanced_delimiter_end(masked, open_brace, "{", "}")
        if close_brace == -1:
            parse_errors.append(f"unbalanced braces in `var actions: [{action_type}]`")
        else:
            body = masked[open_brace + 1 : close_brace]
            idx = 0
            while idx < len(body):
                bracket_open = body.find("[", idx)
                if bracket_open == -1:
                    break
                bracket_close = find_balanced_delimiter_end(body, bracket_open, "[", "]")
                if bracket_close == -1:
                    break
                array_chunk = body[bracket_open + 1 : bracket_close]
                actions_list.extend(re.findall(r"(?<![A-Za-z0-9_])\.([A-Za-z_][A-Za-z0-9_]*)\b", array_chunk))
                idx = bracket_close + 1

    keywords_list: list[str] = []
    keywords_match = re.search(
        rf"\bfunc\s+keywords\s*\(\s*for\s+[A-Za-z_][A-Za-z0-9_]*\s*:\s*{re.escape(action_type)}\s*\)[^{{]*\{{",
        masked,
    )
    if not keywords_match:
        parse_errors.append(f"could not locate `func keywords(for ...: {action_type})`")
    else:
        open_brace = keywords_match.end() - 1
        close_brace = find_balanced_delimiter_end(masked, open_brace, "{", "}")
        if close_brace == -1:
            parse_errors.append(f"unbalanced braces in `func keywords(for ...: {action_type})`")
        else:
            body = masked[open_brace + 1 : close_brace]
            for case_match in re.finditer(r"\bcase\s+([^:\n]+):", body):
                keywords_list.extend(
                    re.findall(r"(?<![A-Za-z0-9_])\.([A-Za-z_][A-Za-z0-9_]*)\b", case_match.group(1))
                )

    return actions_list, keywords_list, parse_errors


def check_no_raw_file_importer() -> list[str]:
    """Check 5: forbids raw `.fileImporter(` outside FileImporterCoordinator.swift."""
    errors: list[str] = []
    roots = [REPO_ROOT / "Packages", REPO_ROOT / "Apps"]

    for path in iter_swift_files(roots):
        if path.name == "FileImporterCoordinator.swift":
            continue
        source = path.read_text(encoding="utf-8")
        if ".fileImporter(" not in source:
            continue
        cleaned = strip_swift_comments(source)
        rel = path.relative_to(REPO_ROOT)
        for line_num, (raw_line, clean_line) in enumerate(
            zip(source.splitlines(), cleaned.splitlines()), start=1
        ):
            raw_stripped = raw_line.lstrip()
            if raw_stripped.startswith("//") or raw_stripped.startswith("*"):
                continue
            if ".fileImporter(" in clean_line:
                errors.append(
                    f"{rel}:{line_num}: raw .fileImporter( is forbidden outside FileImporterCoordinator.swift "
                    "(use .studioFileImporter(...))"
                )

    return errors


def check_pdf_action_parity() -> list[str]:
    """Check 6: verifies PDFAction <-> Apps/macOS/Info.plist NSServices <-> PDFOverview parity."""
    errors: list[str] = []
    action_path = REPO_ROOT / "Packages" / "Tools" / "PDF" / "Sources" / "PDFTool" / "PDFAction.swift"
    service_path = REPO_ROOT / "Packages" / "Tools" / "PDF" / "Sources" / "PDFTool" / "PDFServiceRequest.swift"
    overview_path = REPO_ROOT / "Packages" / "Tools" / "PDF" / "Sources" / "PDFTool" / "PDFOverview.swift"
    plist_path = REPO_ROOT / "Apps" / "macOS" / "Info.plist"

    for required in (action_path, service_path, overview_path, plist_path):
        if not required.is_file():
            errors.append(f"Missing required file: {required.relative_to(REPO_ROOT)}")
    if errors:
        return errors

    actions = extract_enum_cases(action_path.read_text(encoding="utf-8"), "PDFAction")
    if not actions:
        return [f"{action_path.relative_to(REPO_ROOT)}: failed to parse PDFAction cases"]

    service_titles = extract_service_titles(service_path.read_text(encoding="utf-8"))
    if not service_titles:
        errors.append(f"{service_path.relative_to(REPO_ROOT)}: failed to parse PDFAction.serviceTitle")
    else:
        for case_name in sorted(actions):
            if case_name not in service_titles:
                errors.append(
                    f"{service_path.relative_to(REPO_ROOT)}: missing serviceTitle for PDFAction.{case_name}"
                )
        for case_name in sorted(service_titles):
            if case_name not in actions:
                errors.append(
                    f"{service_path.relative_to(REPO_ROOT)}: stale serviceTitle for unknown PDFAction.{case_name}"
                )

    try:
        with plist_path.open("rb") as handle:
            plist_data = plistlib.load(handle)
    except Exception as exc:  # noqa: BLE001
        return [f"{plist_path.relative_to(REPO_ROOT)}: failed to parse plist ({exc})"]

    plist_services: dict[str, str] = {}
    for entry in plist_data.get("NSServices", []):
        if not isinstance(entry, dict) or entry.get("NSMessage") != "performPDFAction":
            continue
        user_data = entry.get("NSUserData")
        menu_item = entry.get("NSMenuItem")
        menu_title = menu_item.get("default") if isinstance(menu_item, dict) else None
        if not isinstance(user_data, str) or not user_data:
            errors.append(
                f"{plist_path.relative_to(REPO_ROOT)}: performPDFAction NSServices entry missing NSUserData"
            )
            continue
        if user_data in plist_services:
            errors.append(
                f"{plist_path.relative_to(REPO_ROOT)}: duplicate performPDFAction NSUserData '{user_data}'"
            )
            continue
        plist_services[user_data] = menu_title if isinstance(menu_title, str) else ""

    raw_to_case = {raw: case_name for case_name, raw in actions.items()}
    for case_name, raw_val in sorted(actions.items()):
        if raw_val not in plist_services:
            errors.append(
                f"{plist_path.relative_to(REPO_ROOT)}: missing performPDFAction NSServices entry "
                f"for PDFAction.{case_name} (NSUserData '{raw_val}')"
            )
        elif case_name in service_titles:
            plist_title = plist_services[raw_val]
            expected_title = service_titles[case_name]
            if plist_title != expected_title:
                errors.append(
                    f"{plist_path.relative_to(REPO_ROOT)}: NSServices NSMenuItem.default for '{raw_val}' "
                    f"is {plist_title!r}, expected {expected_title!r} (from PDFAction.serviceTitle)"
                )

    for user_data in sorted(plist_services):
        if user_data not in raw_to_case:
            errors.append(
                f"{plist_path.relative_to(REPO_ROOT)}: extra stale performPDFAction NSServices entry "
                f"with NSUserData '{user_data}'"
            )

    overview_source = overview_path.read_text(encoding="utf-8")
    overview_actions, overview_keywords, parse_errors = extract_overview_actions_and_keywords(
        overview_source, "PDFAction"
    )
    overview_rel = overview_path.relative_to(REPO_ROOT)
    for err in parse_errors:
        errors.append(f"{overview_rel}: {err}")

    overview_action_set = set(overview_actions)
    overview_keyword_set = set(overview_keywords)
    for case_name in sorted(actions):
        if case_name not in overview_action_set:
            errors.append(f"{overview_rel}: PDFAction.{case_name} omitted from Category.actions")
        if case_name not in overview_keyword_set:
            errors.append(f"{overview_rel}: PDFAction.{case_name} omitted from keywords(for:)")

    for extra in sorted(overview_action_set - set(actions)):
        errors.append(f"{overview_rel}: unknown PDFAction.{extra} in Category.actions")

    return errors


def check_filelab_action_parity() -> list[str]:
    """Check 7: verifies FileLabAction <-> FileLabOverview parity in Category.actions and keywords(for:)."""
    errors: list[str] = []
    action_path = REPO_ROOT / "Packages" / "Tools" / "FileLab" / "Sources" / "FileLabTool" / "FileLabAction.swift"
    overview_path = (
        REPO_ROOT / "Packages" / "Tools" / "FileLab" / "Sources" / "FileLabTool" / "FileLabOverview.swift"
    )

    for required in (action_path, overview_path):
        if not required.is_file():
            errors.append(f"Missing required file: {required.relative_to(REPO_ROOT)}")
    if errors:
        return errors

    actions = extract_enum_cases(action_path.read_text(encoding="utf-8"), "FileLabAction")
    if not actions:
        return [f"{action_path.relative_to(REPO_ROOT)}: failed to parse FileLabAction cases"]

    overview_source = overview_path.read_text(encoding="utf-8")
    overview_actions, overview_keywords, parse_errors = extract_overview_actions_and_keywords(
        overview_source, "FileLabAction"
    )
    overview_rel = overview_path.relative_to(REPO_ROOT)
    for err in parse_errors:
        errors.append(f"{overview_rel}: {err}")

    action_names = set(actions)
    overview_action_set = set(overview_actions)
    overview_keyword_set = set(overview_keywords)

    for case_name in sorted(action_names):
        if case_name not in overview_action_set:
            errors.append(f"{overview_rel}: FileLabAction.{case_name} omitted from Category.actions")
        if case_name not in overview_keyword_set:
            errors.append(f"{overview_rel}: FileLabAction.{case_name} omitted from keywords(for:)")

    for extra in sorted(overview_action_set - action_names):
        errors.append(f"{overview_rel}: unknown FileLabAction.{extra} in Category.actions")
    for extra in sorted(overview_keyword_set - action_names):
        errors.append(f"{overview_rel}: unknown FileLabAction.{extra} in keywords(for:)")

    return errors


ALL_PLATFORMS: frozenset[str] = frozenset({"macOS", "iOS", "tvOS", "watchOS", "visionOS", "Linux"})

TOP_LEVEL_TYPE_RE = re.compile(
    r"^(?:(?:@[A-Za-z_][A-Za-z0-9_.]*(?:\([^)]*\))?)\s+)*"
    r"(?:(?:public|internal|package|open|private|fileprivate|final|indirect|nonisolated|distributed)\s+)*"
    r"(struct|class|enum|actor|protocol)\s+([A-Za-z_][A-Za-z0-9_]*)\b"
)
NON_TYPE_FOLLOWERS = {"func", "var", "let", "subscript", "init"}


def parse_condition_platforms(expr: str) -> frozenset[str] | None:
    """Maps simple Swift `#if` OS/platform guards to the set of platforms where they are active."""
    cleaned = expr.strip()
    if cleaned.startswith("(") and cleaned.endswith(")"):
        cleaned = cleaned[1:-1].strip()
    if "&&" in cleaned:
        result = set(ALL_PLATFORMS)
        known = False
        for part in cleaned.split("&&"):
            sub = parse_condition_platforms(part)
            if sub is not None:
                result &= sub
                known = True
        return frozenset(result) if known else None
    if "||" in cleaned:
        result: set[str] = set()
        for part in cleaned.split("||"):
            sub = parse_condition_platforms(part)
            if sub is None:
                return None
            result |= sub
        return frozenset(result)

    negated = cleaned.startswith("!")
    if negated:
        cleaned = cleaned[1:].strip()
        if cleaned.startswith("(") and cleaned.endswith(")"):
            cleaned = cleaned[1:-1].strip()

    os_match = re.fullmatch(r"os\(\s*([A-Za-z0-9_]+)\s*\)", cleaned)
    if os_match:
        target = frozenset({os_match.group(1)})
        return (ALL_PLATFORMS - target) if negated else target

    can_import_match = re.fullmatch(r"canImport\(\s*([A-Za-z0-9_]+)\s*\)", cleaned)
    if can_import_match:
        framework = can_import_match.group(1)
        mapping = {
            "AppKit": frozenset({"macOS"}),
            "UIKit": frozenset({"iOS", "tvOS", "visionOS"}),
            "WatchKit": frozenset({"watchOS"}),
        }
        if framework in mapping:
            target = mapping[framework]
            return (ALL_PLATFORMS - target) if negated else target

    return None


def iter_swift_module_roots() -> list[Path]:
    """Lists every Swift target source folder under Packages/**/Sources/*/ and Apps/*/Sources/."""
    modules: list[Path] = []
    for pkg in sorted(REPO_ROOT.glob("Packages/**/Package.swift")):
        if any(part in SKIP_DIRS for part in pkg.parts):
            continue
        sources_dir = pkg.parent / "Sources"
        if sources_dir.is_dir():
            for target_dir in sorted(p for p in sources_dir.iterdir() if p.is_dir() and p.name not in SKIP_DIRS):
                modules.append(target_dir)

    apps_dir = REPO_ROOT / "Apps"
    if apps_dir.is_dir():
        for app_dir in sorted(p for p in apps_dir.iterdir() if p.is_dir() and p.name not in SKIP_DIRS):
            sources_dir = app_dir / "Sources"
            if not sources_dir.is_dir():
                continue
            if (app_dir / "Package.swift").is_file():
                for target_dir in sorted(
                    p for p in sources_dir.iterdir() if p.is_dir() and p.name not in SKIP_DIRS
                ):
                    modules.append(target_dir)
            else:
                modules.append(sources_dir)
    return modules


def check_duplicate_top_level_types() -> list[str]:
    """Check 8: detects duplicate non-private top-level types across files in the same Swift module."""
    errors: list[str] = []

    for module_root in iter_swift_module_roots():
        module_rel = module_root.relative_to(REPO_ROOT)
        # type_name -> [(rel_path, line_num, kind, active_platforms, branch_tags)]
        declarations: dict[
            str, list[tuple[str, int, str, frozenset[str], dict[tuple[str, int], int]]]
        ] = defaultdict(list)

        for swift_path in iter_swift_files([module_root]):
            rel_path = str(swift_path.relative_to(REPO_ROOT))
            masked = mask_swift_comments_and_strings(swift_path.read_text(encoding="utf-8"))

            depth = 0
            next_group_id = 0
            # Stack entries: (group_id, branch_index, branch_platforms, prior_platforms)
            if_stack: list[tuple[int, int, frozenset[str] | None, set[str]]] = []

            for line_num, line in enumerate(masked.splitlines(), start=1):
                stripped = line.strip()
                if stripped.startswith("#if ") or stripped == "#if":
                    expr = stripped[3:].strip()
                    plats = parse_condition_platforms(expr)
                    prior = set(plats) if plats is not None else set()
                    if_stack.append((next_group_id, 0, plats, prior))
                    next_group_id += 1
                    continue
                if stripped.startswith("#elseif "):
                    if if_stack:
                        group_id, branch_idx, _, prior = if_stack[-1]
                        plats = parse_condition_platforms(stripped[8:].strip())
                        if plats is not None:
                            effective = plats - prior
                            prior = prior | plats
                        else:
                            effective = None
                        if_stack[-1] = (group_id, branch_idx + 1, effective, prior)
                    continue
                if stripped.startswith("#else"):
                    if if_stack:
                        group_id, branch_idx, _, prior = if_stack[-1]
                        effective = (ALL_PLATFORMS - prior) if prior else None
                        if_stack[-1] = (group_id, branch_idx + 1, effective, set(ALL_PLATFORMS))
                    continue
                if stripped.startswith("#endif"):
                    if if_stack:
                        if_stack.pop()
                    continue

                if depth == 0:
                    match = TOP_LEVEL_TYPE_RE.match(stripped)
                    if match:
                        prefix = stripped[: match.start(1)]
                        kind = match.group(1)
                        name = match.group(2)
                        if name not in NON_TYPE_FOLLOWERS and not re.search(
                            r"\b(?:private|fileprivate)\b", prefix
                        ):
                            active = set(ALL_PLATFORMS)
                            branch_tags: dict[tuple[str, int], int] = {}
                            for group_id, branch_idx, plats, _ in if_stack:
                                if plats is not None:
                                    active &= plats
                                branch_tags[(rel_path, group_id)] = branch_idx
                            declarations[name].append(
                                (rel_path, line_num, kind, frozenset(active), branch_tags)
                            )

                depth += line.count("{") - line.count("}")
                if depth < 0:
                    depth = 0

        for type_name, entries in sorted(declarations.items()):
            if len(entries) < 2:
                continue
            for i in range(len(entries)):
                path_a, line_a, kind_a, plats_a, branches_a = entries[i]
                for j in range(i + 1, len(entries)):
                    path_b, line_b, kind_b, plats_b, branches_b = entries[j]
                    # Disjoint platform guards (e.g. #if os(macOS) vs #if os(iOS)) are legal twins.
                    if not (plats_a & plats_b):
                        continue
                    # Mutually exclusive branches of the same #if/#elseif/#else block in one file.
                    if path_a == path_b and any(
                        branches_a[k] != branches_b[k] for k in branches_a.keys() & branches_b.keys()
                    ):
                        continue
                    errors.append(
                        f"{module_rel}: duplicate non-private top-level type '{type_name}' "
                        f"({kind_a} at {path_a}:{line_a} and {kind_b} at {path_b}:{line_b})"
                    )

    return errors


def main() -> int:
    checks = [
        ("SDEF validation", check_sdef),
        ("Plist validation", check_plists),
        ("Localization comment-conflict lint", check_localization_comments),
        ("Blocking UserDefaults observer check", check_blocking_defaults_observers),
        ("Single File-Importer Coordinator gate", check_no_raw_file_importer),
        ("PDFAction <-> Info.plist NSServices & PDFOverview parity", check_pdf_action_parity),
        ("FileLabAction <-> FileLabOverview parity", check_filelab_action_parity),
        ("Duplicate non-private top-level type detector", check_duplicate_top_level_types),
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
