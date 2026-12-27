#!/usr/bin/env bash
# Build exactly the same artifacts on a developer Mac and on the tag runner.
set -euo pipefail
cd "$(dirname "$0")/.."

version="$(plutil -extract CFBundleShortVersionString raw packaging/Info.plist)"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Invalid CFBundleShortVersionString: $version" >&2
  exit 1
fi
if (( $# > 0 )); then
  [[ "$1" == "v$version" ]] || { echo "Expected tag v$version, got $1" >&2; exit 1; }
  [[ -s "Docs/ReleaseNotes/$version.md" ]] || { echo "Missing release notes for $version" >&2; exit 1; }
fi

out="$PWD/.build/Release"
app="$out/iServer.app"
name="iServer-$version-macOS.dmg"
mkdir -p "$out"
ISERVER_CI_RELEASE=1 ISERVER_SIGNING_IDENTITY=- ISERVER_APP_OUTPUT="$app" \
  bash scripts/package-app.sh
cmp packaging/Info.plist "$app/Contents/Info.plist"
codesign --verify --deep --strict "$app"
# Xcode 26 treats all arguments after -verify_arch as architecture names.
lipo "$app/Contents/MacOS/iServer" -verify_arch arm64
bash scripts/verify-credential-bridge.sh "$app/Contents/Resources/BandwagonCredentialBridge"
bash scripts/package-dmg.sh "$app" "$out/$name"
hdiutil verify "$out/$name"
(
  cd "$out"
  shasum -a 256 "$name" > "$name.sha256"
  shasum -a 256 -c "$name.sha256"
)
