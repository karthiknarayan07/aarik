#!/usr/bin/env bash
# Builds or packages a macOS .app bundle into a compressed, read-only UDZO DMG
# with an /Applications symlink.
#
# Usage: scripts/make-dmg.sh [--app <path.app>] [--out <path.dmg>]
#
# Without --app, builds the Release app (arm64), ad-hoc signs it, and writes
# build/dist/<product>-<version>.dmg (used by the release workflow).
# With --app, packages the given .app bundle directly without rebuilding.
#
# Options:
#   --app <path.app>   Existing .app bundle to package into the DMG.
#   --out <path.dmg>   Output DMG path (default: build/dist/<product>-<version>.dmg).
#   -h, --help         Show this help message and exit.
#
# Environment:
#   BUILD_NUMBER       When building Release, overrides CURRENT_PROJECT_VERSION.
#
# Names come from Config/Brand.xcconfig and Info.plist; nothing here names the brand.
set -euo pipefail

script_dir=$(cd "$(dirname "$0")" && pwd)
repo_root=$(cd "$script_dir/.." && pwd)
brand_file="$repo_root/Config/Brand.xcconfig"

usage() {
  sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'
}

app_arg=""
out_arg=""
while [[ $# -gt 0 ]]; do
  case $1 in
    --app)
      [[ $# -ge 2 ]] || { echo "make-dmg: --app requires a path" >&2; exit 2; }
      app_arg=$2
      shift 2
      ;;
    --app=*)
      app_arg=${1#--app=}
      shift
      ;;
    --out)
      [[ $# -ge 2 ]] || { echo "make-dmg: --out requires a path" >&2; exit 2; }
      out_arg=$2
      shift 2
      ;;
    --out=*)
      out_arg=${1#--out=}
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "make-dmg: unknown option '$1'" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ ! -f $brand_file ]]; then
  echo "make-dmg: brand config not found at $brand_file" >&2
  exit 1
fi

# Reads a KEY = value assignment from the brand config file.
brand_value() {
  awk -F'=' -v key="$1" '
    $1 ~ "^[[:space:]]*" key "[[:space:]]*$" {
      v = $2; sub(/^[[:space:]]+/, "", v); sub(/[[:space:]]+$/, "", v); print v; exit
    }' "$brand_file"
}

display_name=$(brand_value APP_DISPLAY_NAME)
product_name=$(brand_value APP_PRODUCT_NAME)
if [[ -z $display_name || -z $product_name ]]; then
  echo "make-dmg: APP_DISPLAY_NAME / APP_PRODUCT_NAME missing in $brand_file" >&2
  exit 1
fi

staging=""
cleanup() {
  if [[ -n $staging && -d $staging ]]; then
    rm -rf -- "$staging"
  fi
}
trap cleanup EXIT

read_plist_version() {
  local plist="$1/Contents/Info.plist"
  if [[ -x /usr/libexec/PlistBuddy && -f $plist ]]; then
    /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist" 2>/dev/null || true
  fi
}

version=""
if [[ -n $app_arg ]]; then
  app_path=${app_arg%/}
  if [[ -z $app_path || ! -d $app_path ]]; then
    echo "make-dmg: app bundle not found at '$app_arg'" >&2
    exit 1
  fi
  bundle_name=${app_path##*/}
  if [[ $bundle_name != *.app && ! -f "$app_path/Contents/Info.plist" ]]; then
    echo "make-dmg: '$app_arg' does not look like a macOS .app bundle" >&2
    exit 1
  fi
  if [[ $bundle_name != *.app ]]; then
    bundle_name="$product_name.app"
  fi
  version=$(read_plist_version "$app_path")
else
  project="$repo_root/Apps/macOS/App.xcodeproj"
  scheme="App"
  derived="$repo_root/build/derived"
  mkdir -p "$derived"

  overrides=(CODE_SIGNING_ALLOWED=NO)
  if [[ -n ${BUILD_NUMBER:-} ]]; then
    if [[ ! $BUILD_NUMBER =~ ^[0-9]+$ ]]; then
      echo "make-dmg: BUILD_NUMBER must be a whole number, got '$BUILD_NUMBER'" >&2
      exit 1
    fi
    overrides+=("CURRENT_PROJECT_VERSION=$BUILD_NUMBER")
  fi

  echo "==> Building $display_name (Release, arm64)"
  xcodebuild -project "$project" -scheme "$scheme" -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$derived" \
    "${overrides[@]}" build

  app_path="$derived/Build/Products/Release/$product_name.app"
  if [[ ! -d $app_path ]]; then
    echo "make-dmg: built app not found at $app_path" >&2
    exit 1
  fi

  version=$(read_plist_version "$app_path")
  if [[ -z $version ]]; then
    echo "make-dmg: CFBundleShortVersionString missing from built Info.plist" >&2
    exit 1
  fi

  echo "==> Ad-hoc signing"
  codesign --force --deep -s - "$app_path"
  codesign --verify --deep --strict "$app_path"
  bundle_name="$product_name.app"
fi

if [[ -n $out_arg ]]; then
  dmg=$out_arg
elif [[ -n $version ]]; then
  dmg="$repo_root/build/dist/$product_name-$version.dmg"
else
  dmg="$repo_root/build/dist/$product_name.dmg"
fi

if ! command -v hdiutil >/dev/null 2>&1; then
  echo "make-dmg: hdiutil is required (macOS only)" >&2
  exit 1
fi

mkdir -p "$(dirname "$dmg")"
staging=$(mktemp -d "${TMPDIR:-/tmp}/make-dmg.XXXXXX")

echo "==> Staging $bundle_name"
if command -v ditto >/dev/null 2>&1; then
  ditto "$app_path" "$staging/$bundle_name"
else
  cp -R "$app_path" "$staging/$bundle_name"
fi
ln -s /Applications "$staging/Applications"

rm -f -- "$dmg"
echo "==> Creating $dmg"
hdiutil create -volname "$display_name" -srcfolder "$staging" -fs HFS+ -format UDZO -ov "$dmg"

echo "==> Done: $dmg"
