#!/usr/bin/env bash
# Symbolicates macOS 15+/26 and iOS 18+/26 JSON .ips crash reports against local .dSYM bundles or .xcarchive folders.
#
# Usage:
#   scripts/symbolicate-crash.sh --crash <file.ips|file.crash> --dsym <dSYM-or-xcarchive-path> [--out <output-file>]
#
# Options:
#   --crash <path>   Path to a JSON .ips (or .crash) report to symbolicate (required).
#   --dsym <path>    Path to a .dSYM bundle or a directory / .xcarchive containing .dSYM bundles (required).
#   --out <path>     Write symbolicated output to this file instead of stdout (optional).
#   -h, --help       Show this help text and exit.
#
# Compatible with the bash 3.2 that ships with macOS. Uses Python 3 stdlib, dwarfdump, and atos.
set -euo pipefail

CRASH_FILE=""
DSYM_PATH=""
OUT_FILE=""

usage() {
  sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
  case $1 in
    --crash)
      CRASH_FILE=${2:?--crash requires a file path}
      shift 2
      ;;
    --crash=*)
      CRASH_FILE=${1#--crash=}
      shift
      ;;
    --dsym)
      DSYM_PATH=${2:?--dsym requires a path}
      shift 2
      ;;
    --dsym=*)
      DSYM_PATH=${1#--dsym=}
      shift
      ;;
    --out)
      OUT_FILE=${2:?--out requires a file path}
      shift 2
      ;;
    --out=*)
      OUT_FILE=${1#--out=}
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "symbolicate-crash: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ -z "$CRASH_FILE" || -z "$DSYM_PATH" ]]; then
  echo "symbolicate-crash: --crash and --dsym are required." >&2
  usage >&2
  exit 2
fi

if [[ ! -f "$CRASH_FILE" ]]; then
  echo "symbolicate-crash: crash file not found: $CRASH_FILE" >&2
  exit 1
fi

if [[ ! -e "$DSYM_PATH" ]]; then
  echo "symbolicate-crash: dSYM path not found: $DSYM_PATH" >&2
  exit 1
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "symbolicate-crash: python3 is required." >&2
  exit 1
fi

run_symbolicator() {
  python3 - "$CRASH_FILE" "$DSYM_PATH" <<'PYEOF'
import json
import os
import re
import shutil
import subprocess
import sys
from collections import defaultdict
from pathlib import Path


def normalize_uuid(raw: str | None) -> str:
    if not raw:
        return ""
    return re.sub(r"[^0-9A-Fa-f]", "", raw).upper()


def parse_ips_report(path: Path) -> tuple[dict, dict]:
    raw = path.read_text(encoding="utf-8", errors="replace").strip()
    if not raw:
        raise ValueError(f"Crash report is empty: {path}")

    # Apple JSON .ips reports have a single-line JSON header followed by a multi-line JSON body.
    decoder = json.JSONDecoder()
    try:
        first_obj, end_idx = decoder.raw_decode(raw)
    except json.JSONDecodeError as exc:
        raise ValueError(
            f"{path} is not a JSON .ips crash report (failed to parse JSON: {exc}). "
            "Export a JSON .ips report from Console or Xcode Organizer."
        ) from exc

    rest = raw[end_idx:].lstrip()
    if rest:
        try:
            second_obj, _ = decoder.raw_decode(rest)
            return first_obj, second_obj
        except json.JSONDecodeError as exc:
            raise ValueError(f"{path}: failed to parse JSON payload after header ({exc})") from exc

    if isinstance(first_obj, dict) and ("threads" in first_obj or "usedImages" in first_obj):
        return {}, first_obj
    raise ValueError(f"{path}: JSON file does not contain crash threads or usedImages")


def discover_dsym_bundles(root: Path) -> list[Path]:
    if root.is_dir() and root.name.endswith(".dSYM"):
        return [root]
    if not root.is_dir():
        return []
    bundles: list[Path] = []
    for dirpath, dirnames, _ in os.walk(root):
        kept = []
        for d in sorted(dirnames):
            full = Path(dirpath) / d
            if d.endswith(".dSYM"):
                bundles.append(full)
            else:
                kept.append(d)
        dirnames[:] = kept
    return bundles


UUID_LINE_RE = re.compile(r"^UUID:\s*([0-9A-Fa-f-]+)\s*\(([^)]+)\)\s+(.+)$")


def index_dsyms(dsym_root: Path) -> dict[str, tuple[str, str]]:
    """Returns mapping of normalized UUID -> (arch, dwarf_binary_path)."""
    mapping: dict[str, tuple[str, str]] = {}
    bundles = discover_dsym_bundles(dsym_root)
    if not bundles:
        return mapping

    dwarfdump = shutil.which("dwarfdump")
    if not dwarfdump:
        print(
            "symbolicate-crash: warning: dwarfdump not found on PATH; frames will remain unsymbolicated.",
            file=sys.stderr,
        )
        return mapping

    for bundle in bundles:
        proc = subprocess.run(
            [dwarfdump, "--uuid", str(bundle)],
            capture_output=True,
            text=True,
            check=False,
        )
        for line in proc.stdout.splitlines():
            match = UUID_LINE_RE.match(line.strip())
            if not match:
                continue
            uuid_norm = normalize_uuid(match.group(1))
            arch = match.group(2).strip()
            dwarf_path = match.group(3).strip()
            if uuid_norm and dwarf_path:
                mapping[uuid_norm] = (arch, dwarf_path)
    return mapping


def infer_default_arch(payload: dict, header: dict) -> str:
    cpu = str(payload.get("cpuType") or header.get("cpuType") or "").lower()
    if "arm64e" in cpu:
        return "arm64e"
    if "arm-64" in cpu or "arm64" in cpu:
        return "arm64"
    if "x86-64" in cpu or "x86_64" in cpu:
        return "x86_64"
    return "arm64"


def run_atos_batch(arch: str, dwarf_path: str, load_addr: int, addrs: list[int]) -> dict[int, str]:
    atos = shutil.which("atos")
    if not atos or not addrs:
        return {}
    unique_addrs = sorted(set(addrs))
    cmd = [
        atos,
        "-arch",
        arch,
        "-o",
        dwarf_path,
        "-l",
        hex(load_addr),
        *[hex(a) for a in unique_addrs],
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
    if proc.returncode != 0:
        return {}
    lines = proc.stdout.splitlines()
    if len(lines) != len(unique_addrs):
        return {}
    return {addr: sym.strip() for addr, sym in zip(unique_addrs, lines)}


def format_report(header: dict, payload: dict, dsym_index: dict[str, tuple[str, str]]) -> str:
    used_images = payload.get("usedImages") or []
    threads = payload.get("threads") or []
    default_arch = infer_default_arch(payload, header)

    # Collect addresses per image index for batched atos lookup.
    addrs_by_image: dict[int, list[int]] = defaultdict(list)
    for thread in threads:
        for frame in thread.get("frames") or []:
            img_idx = frame.get("imageIndex")
            offset = frame.get("imageOffset")
            if isinstance(img_idx, int) and 0 <= img_idx < len(used_images) and isinstance(offset, int):
                img = used_images[img_idx]
                base = img.get("base")
                if isinstance(base, int):
                    addrs_by_image[img_idx].append(base + offset)

    # Run atos per matched image.
    symbols: dict[tuple[int, int], str] = {}
    matched_count = 0
    for img_idx, addrs in addrs_by_image.items():
        img = used_images[img_idx]
        uuid_norm = normalize_uuid(img.get("uuid"))
        if uuid_norm not in dsym_index:
            continue
        arch, dwarf_path = dsym_index[uuid_norm]
        base = img.get("base")
        if not isinstance(base, int):
            continue
        matched_count += 1
        img_arch = arch or img.get("arch") or default_arch
        resolved = run_atos_batch(img_arch, dwarf_path, base, addrs)
        for addr, sym in resolved.items():
            symbols[(img_idx, addr)] = sym

    out: list[str] = []
    proc_name = payload.get("procName") or header.get("app_name") or "<unknown>"
    app_ver = header.get("app_version") or (payload.get("bundleInfo") or {}).get("CFBundleShortVersionString") or "?"
    build_ver = header.get("build_version") or (payload.get("bundleInfo") or {}).get("CFBundleVersion") or "?"
    os_ver = header.get("os_version") or (payload.get("osVersion") or {}).get("train") or "?"
    timestamp = header.get("timestamp") or payload.get("captureTime") or "?"

    out.append(f"Process:          {proc_name}")
    out.append(f"Version:          {app_ver} ({build_ver})")
    out.append(f"OS Version:       {os_ver}")
    out.append(f"Timestamp:        {timestamp}")
    out.append(f"Matched dSYMs:    {matched_count} image(s) (indexed {len(dsym_index)} UUID(s))")

    exception = payload.get("exception") or {}
    if exception:
        exc_type = exception.get("type", "")
        exc_signal = exception.get("signal", "")
        exc_codes = exception.get("codes", "")
        out.append(f"Exception:        {exc_type} ({exc_signal}) {exc_codes}".rstrip())

    termination = payload.get("termination") or {}
    if termination:
        ns = termination.get("namespace", "")
        code = termination.get("code", "")
        indicator = termination.get("indicator", "")
        out.append(f"Termination:      {ns} {code} {indicator}".strip())

    faulting = payload.get("faultingThread")
    if faulting is not None:
        out.append(f"Faulting Thread:  {faulting}")

    out.append("")

    for t_idx, thread in enumerate(threads):
        t_id = thread.get("id", t_idx)
        t_name = thread.get("name") or thread.get("queue") or ""
        triggered = " Crashed" if thread.get("triggered") or t_idx == faulting else ""
        suffix = f" ({t_name})" if t_name else ""
        out.append(f"Thread {t_idx}{triggered}{suffix} [id={t_id}]:")

        for f_idx, frame in enumerate(thread.get("frames") or []):
            img_idx = frame.get("imageIndex")
            offset = frame.get("imageOffset")
            img_name = "<unknown>"
            addr_str = "0x0"
            symbol_str = ""

            if isinstance(img_idx, int) and 0 <= img_idx < len(used_images):
                img = used_images[img_idx]
                img_name = img.get("name") or Path(img.get("path") or "<unknown>").name
                base = img.get("base")
                if isinstance(base, int) and isinstance(offset, int):
                    abs_addr = base + offset
                    addr_str = f"0x{abs_addr:016x}"
                    symbol_str = symbols.get((img_idx, abs_addr), "")

            if not symbol_str:
                raw_sym = frame.get("symbol")
                sym_loc = frame.get("symbolLocation")
                if raw_sym:
                    symbol_str = f"{raw_sym} + {sym_loc}" if sym_loc is not None else raw_sym
                elif isinstance(offset, int):
                    symbol_str = f"{img_name} + {offset}"
                else:
                    symbol_str = "<unsymbolicated>"

            source_file = frame.get("sourceFile")
            source_line = frame.get("sourceLine")
            loc_suffix = f" ({source_file}:{source_line})" if source_file and source_line else ""
            out.append(f"  {f_idx:<3d} {img_name:<30s} {addr_str} {symbol_str}{loc_suffix}")

        out.append("")

    return "\n".join(out)


def main() -> int:
    crash_path = Path(sys.argv[1])
    dsym_path = Path(sys.argv[2])

    try:
        header, payload = parse_ips_report(crash_path)
    except ValueError as exc:
        print(f"symbolicate-crash: {exc}", file=sys.stderr)
        return 1

    dsym_index = index_dsyms(dsym_path)
    sys.stdout.write(format_report(header, payload, dsym_index))
    return 0


if __name__ == "__main__":
    sys.exit(main())
PYEOF
}

if [[ -n "$OUT_FILE" ]]; then
  mkdir -p "$(dirname "$OUT_FILE")"
  run_symbolicator >"$OUT_FILE"
else
  run_symbolicator
fi
