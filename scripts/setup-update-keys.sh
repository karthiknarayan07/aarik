#!/usr/bin/env bash
# One-time setup for in-app updates. Run it yourself, on your Mac, from the repository root:
#   scripts/setup-update-keys.sh
# It creates (or reuses) the update signing key in your login keychain, stores a copy as the GitHub secret
# SPARKLE_ED_PRIVATE_KEY, and writes the public key into Config/macOS.xcconfig. The private key never touches the
# repository: its temporary export is deleted when the script ends. Needs the gh CLI, signed in.
set -euo pipefail
cd "$(dirname "$0")/.."

config="Config/macOS.xcconfig"
tools=build/derived/SourcePackages/artifacts/sparkle/Sparkle/bin
if [[ ! -x $tools/generate_keys ]]; then
  echo "==> Fetching Sparkle's tools (Swift packages)"
  xcodebuild -resolvePackageDependencies -project Apps/macOS/App.xcodeproj -scheme App -derivedDataPath build/derived >/dev/null
fi
[[ -x $tools/generate_keys ]] || { echo "setup: Sparkle's generate_keys not found under $tools" >&2; exit 1; }
command -v gh >/dev/null || { echo "setup: the gh CLI is required" >&2; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "setup: run 'gh auth login' first" >&2; exit 1; }

echo "==> Creating or finding the signing key (the keychain may ask you to allow access: choose Always Allow)"
"$tools/generate_keys" >/dev/null
public_key=$("$tools/generate_keys" -p)
[[ -n $public_key ]] || { echo "setup: no public key printed" >&2; exit 1; }

work=$(mktemp -d)
chmod 700 "$work"
trap 'rm -rf "$work"' EXIT
echo "==> Storing the private key as the repository secret SPARKLE_ED_PRIVATE_KEY"
"$tools/generate_keys" -x "$work/private-key"
gh secret set SPARKLE_ED_PRIVATE_KEY < "$work/private-key"

echo "==> Writing the public key to $config"
tmp=$(mktemp)
awk -v k="$public_key" '$1 == "APP_UPDATE_PUBLIC_KEY" && $2 == "=" { print "APP_UPDATE_PUBLIC_KEY = " k; next } { print }' "$config" > "$tmp"
cat "$tmp" > "$config"
rm -f "$tmp"

echo
echo "Done. Public key: $public_key"
echo "Back up the key (keychain item 'Sparkle', or: $tools/generate_keys -x <file>). If it is lost, installed copies can no longer update."
echo "Tell Claude it's done, or commit $config yourself and release."
