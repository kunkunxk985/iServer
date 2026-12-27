#!/usr/bin/env bash
# Wrap iServer.app in a drag-to-Applications DMG.
set -euo pipefail
APP="${1:?Usage: package-dmg.sh /path/to/iServer.app [output.dmg]}"
[[ "$(basename "$APP")" == iServer.app && -x "$APP/Contents/MacOS/iServer" ]] || {
  echo "Expected a packaged iServer.app" >&2; exit 1;
}
VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
OUT="${2:-$(dirname "$APP")/iServer-$VERSION-macOS.dmg}"
[[ "$OUT" == *.dmg ]] || { echo "Expected a .dmg output path" >&2; exit 1; }
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/$(basename "$APP")"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "iServer" -srcfolder "$STAGE" -ov -format UDZO "$OUT"
echo "DMG: $OUT"
