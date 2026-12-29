#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=xcode-env.sh
source "$ROOT_DIR/scripts/xcode-env.sh"
xcode_env
ROOT="$ROOT_DIR"
CI_RELEASE="${ISERVER_CI_RELEASE:-0}"
APP="${ISERVER_APP_OUTPUT:-$ROOT/.build/Release/iServer.app}"
ICONSET="$ROOT/packaging/icon.iconset"
mkdir -p "$ROOT/.build"
PACKAGING_DIR="$(mktemp -d "$ROOT/.build/packaging.XXXXXXXX")"
STAGE="$PACKAGING_DIR/iServer.app"
ICNS="$PACKAGING_DIR/AppIcon.icns"
SIGNER="${ISERVER_SIGNING_IDENTITY:-Bandwagon Local Code Signing}"

cleanup() { rm -rf "$PACKAGING_DIR"; }
trap cleanup EXIT

cd "$ROOT"
if [[ "$CI_RELEASE" == 1 ]]; then
  bash "$ROOT/scripts/verify-credential-bridge.sh" "$ROOT/ReleaseAssets/BandwagonCredentialBridge-v1"
else
  bash "$ROOT/scripts/verify-credential-bridge.sh"
fi
if [[ "$HAS_SWIFTUI_MACROS" == 1 ]]; then
  echo "Building iServer with SwiftPM and native SwiftUI macros"
  swift build -c release --disable-sandbox --product iServer -j 6
  BIN="$(swift build -c release --disable-sandbox --show-bin-path)/iServer"
else
  # A timestamp cache misses deleted sources and checkouts with older mtimes.
  swiftui_sources "$PACKAGING_DIR/src"
  BIN="$PACKAGING_DIR/iServer"
  "$SWIFTC" "${SWIFT_FLAGS[@]}" -O -parse-as-library \
    -Xlinker -platform_version -Xlinker macos -Xlinker 26.0 -Xlinker 27.0 \
    "${SWIFTUI_SOURCES[@]}" -o "$BIN"
fi

mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
cp "$BIN" "$STAGE/Contents/MacOS/iServer"
chmod +x "$STAGE/Contents/MacOS/iServer"
printf 'APPL????' > "$STAGE/Contents/PkgInfo"
cp -p "$ROOT/ReleaseAssets/BandwagonCredentialBridge-v1" "$STAGE/Contents/Resources/BandwagonCredentialBridge"
chmod 700 "$STAGE/Contents/Resources/BandwagonCredentialBridge"

if [[ -d "$ICONSET" ]]; then
  if ! iconutil -c icns "$ICONSET" -o "$ICNS" 2>/dev/null; then
    python3 - "$ICONSET" "$ICNS" << 'PYICNS'
import os, struct, sys
iconset, out_icns = sys.argv[1], sys.argv[2]
chunks = [
    ("icp4", "icon_16x16.png"),
    ("ic11", "icon_16x16@2x.png"),
    ("icp5", "icon_32x32.png"),
    ("ic12", "icon_32x32@2x.png"),
    ("ic07", "icon_128x128.png"),
    ("ic13", "icon_128x128@2x.png"),
    ("ic08", "icon_256x256.png"),
    ("ic14", "icon_256x256@2x.png"),
    ("ic09", "icon_512x512.png"),
    ("ic10", "icon_512x512@2x.png"),
]
body = bytearray()
for ostype, fname in chunks:
    with open(os.path.join(iconset, fname), "rb") as f:
        data = f.read()
    body += ostype.encode("ascii") + struct.pack(">I", 8 + len(data)) + data
with open(out_icns, "wb") as f:
    f.write(b"icns" + struct.pack(">I", 8 + len(body)) + body)
PYICNS
  fi
  cp "$ICNS" "$STAGE/Contents/Resources/AppIcon.icns"
fi

plutil -lint "$ROOT/packaging/Info.plist" >/dev/null
cp "$ROOT/packaging/Info.plist" "$STAGE/Contents/Info.plist"

xattr -cr "$STAGE" 2>/dev/null || true
if [[ "$SIGNER" == "-" ]]; then
  # Ad-hoc deep signing re-signs the embedded credential helper and breaks its
  # pinned release digest + certificate; shallow sign the app bundle only.
  codesign --force --sign "-" --timestamp=none "$STAGE/Contents/MacOS/iServer"
  codesign --force --sign "-" --timestamp=none "$STAGE"
  bash "$ROOT/scripts/verify-credential-bridge.sh" "$STAGE/Contents/Resources/BandwagonCredentialBridge"
else
  # Sign main executable and app bundle without re-signing the pre-signed
  # embedded BandwagonCredentialBridge (preserving its pinned SHA-256 digest).
  codesign --force --sign "$SIGNER" "$STAGE/Contents/MacOS/iServer"
  codesign --force --sign "$SIGNER" "$STAGE"
  codesign --verify --deep --strict "$STAGE"
  bash "$ROOT/scripts/verify-credential-bridge.sh" "$STAGE/Contents/Resources/BandwagonCredentialBridge"
fi
[[ -f "$STAGE/Contents/Resources/AppIcon.icns" ]] || { printf 'AppIcon.icns missing\n' >&2; exit 1; }
[[ -f "$STAGE/Contents/Resources/BandwagonCredentialBridge" ]] || { printf 'Embedded BandwagonCredentialBridge missing\n' >&2; exit 1; }
[[ "$(basename "$APP")" == iServer.app ]] || { printf 'Output must be named iServer.app\n' >&2; exit 1; }
mkdir -p "$(dirname "$APP")"
rm -rf "$APP"
mv "$STAGE" "$APP"
echo "Built: $APP (signed with $SIGNER)"
