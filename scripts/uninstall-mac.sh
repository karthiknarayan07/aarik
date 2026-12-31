#!/usr/bin/env bash
# Clean, confirmation-gated macOS uninstaller.
# Moves the installed app bundle and its support, cache, preference, and config files
# to ~/.Trash instead of running destructive rm -rf.
#
# Usage: scripts/uninstall-mac.sh [--dry-run] [--yes]
#
# Options:
#   --dry-run   List every path that would be moved to ~/.Trash without modifying files.
#   --yes, -y   Skip the interactive confirmation prompt.
#   -h, --help  Show this help message and exit.
#
# Names and bundle identifiers come from Config/Brand.xcconfig; nothing here names the brand.
set -euo pipefail

script_dir=$(cd "$(dirname "$0")" && pwd)
repo_root=$(cd "$script_dir/.." && pwd)
brand_file="$repo_root/Config/Brand.xcconfig"
macos_config="$repo_root/Config/macOS.xcconfig"

usage() {
  sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
}

dry_run=0
assume_yes=0
while [[ $# -gt 0 ]]; do
  case $1 in
    --dry-run)
      dry_run=1
      shift
      ;;
    --yes|-y)
      assume_yes=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "uninstall-mac: unknown option '$1'" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ ! -f $brand_file ]]; then
  echo "uninstall-mac: brand config not found at $brand_file" >&2
  exit 1
fi

# Reads a KEY = value assignment from an xcconfig file.
config_value() {
  local file=$1 key=$2
  awk -F'=' -v key="$key" '
    $1 ~ "^[[:space:]]*" key "[[:space:]]*$" {
      v = $2; sub(/^[[:space:]]+/, "", v); sub(/[[:space:]]+$/, "", v); print v; exit
    }' "$file"
}

display_name=$(config_value "$brand_file" APP_DISPLAY_NAME)
product_name=$(config_value "$brand_file" APP_PRODUCT_NAME)
bundle_id_prefix=$(config_value "$brand_file" APP_BUNDLE_ID_PREFIX)

if [[ -z $display_name || -z $product_name || -z $bundle_id_prefix ]]; then
  echo "uninstall-mac: APP_DISPLAY_NAME / APP_PRODUCT_NAME / APP_BUNDLE_ID_PREFIX missing in $brand_file" >&2
  exit 1
fi

bundle_id="${bundle_id_prefix}.app"
if [[ -f $macos_config ]]; then
  raw_bundle_id=$(config_value "$macos_config" PRODUCT_BUNDLE_IDENTIFIER)
  if [[ -n $raw_bundle_id ]]; then
    bundle_id=${raw_bundle_id//\$(APP_BUNDLE_ID_PREFIX)/$bundle_id_prefix}
  fi
fi

applications_dir=${UNINSTALL_APPLICATIONS_DIR:-/Applications}
trash_dir="$HOME/.Trash"

if [[ -n ${XDG_CONFIG_HOME:-} && ${XDG_CONFIG_HOME} == /* ]]; then
  config_base=$XDG_CONFIG_HOME
else
  config_base="$HOME/.config"
fi

targets=(
  "$applications_dir/$product_name.app"
  "$HOME/Library/Application Support/$bundle_id"
  "$HOME/Library/Caches/$bundle_id"
  "$HOME/Library/Preferences/$bundle_id.plist"
  "$config_base/studio-config/settings.json"
)

echo "Uninstall plan for $display_name ($bundle_id):"
existing=()
for path in "${targets[@]}"; do
  if [[ -e $path || -L $path ]]; then
    printf '  [present]   %s -> %s\n' "$path" "$trash_dir"
    existing+=("$path")
  else
    printf '  [not found] %s\n' "$path"
  fi
done

if [[ ${#existing[@]} -eq 0 ]]; then
  echo "Nothing to remove."
  exit 0
fi

# Returns a collision-free destination path inside ~/.Trash.
planned_dests=()
dest_in_use() {
  local candidate=$1 p
  if [[ -e $candidate || -L $candidate ]]; then
    return 0
  fi
  for p in ${planned_dests[@]+"${planned_dests[@]}"}; do
    [[ $p == "$candidate" ]] && return 0
  done
  return 1
}

trash_destination() {
  local base=$1
  local dest="$trash_dir/$base"
  if ! dest_in_use "$dest"; then
    printf '%s\n' "$dest"
    return
  fi
  local stamp i=1
  stamp=$(date +%Y%m%d-%H%M%S)
  dest="$trash_dir/${base}.${stamp}"
  while dest_in_use "$dest"; do
    dest="$trash_dir/${base}.${stamp}.${i}"
    i=$((i + 1))
  done
  printf '%s\n' "$dest"
}

if [[ $dry_run -eq 1 ]]; then
  echo
  echo "Dry run — no files were moved. Planned actions:"
  for path in "${existing[@]}"; do
    base=$(basename "$path")
    dest=$(trash_destination "$base")
    planned_dests+=("$dest")
    printf '  mv -- %q %q\n' "$path" "$dest"
  done
  exit 0
fi

if [[ $assume_yes -ne 1 ]]; then
  if [[ ! -t 0 ]]; then
    echo "uninstall-mac: refusing to run without confirmation on non-interactive stdin (pass --yes or --dry-run)" >&2
    exit 1
  fi
  printf '\nMove %d item(s) above to %s? [y/N] ' "${#existing[@]}" "$trash_dir"
  IFS= read -r reply || reply=""
  case $reply in
    y|Y|yes|YES|Yes) ;;
    *)
      echo "Aborted. No files were changed."
      exit 0
      ;;
  esac
fi

mkdir -p "$trash_dir"
failed=0
for path in "${existing[@]}"; do
  base=$(basename "$path")
  dest=$(trash_destination "$base")
  if mv -- "$path" "$dest"; then
    printf 'Moved to Trash: %s -> %s\n' "$path" "$dest"
  else
    printf 'uninstall-mac: failed to move %s to %s\n' "$path" "$dest" >&2
    failed=1
  fi
done

if [[ $failed -ne 0 ]]; then
  echo "Completed with errors. Some items could not be moved to Trash." >&2
  exit 1
fi

echo "Done. All items were moved to $trash_dir."
