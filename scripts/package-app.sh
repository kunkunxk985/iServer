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
PACKAGING_DIR="$ROOT/.build/packaging"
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
SWIFTC="$(xcrun --find swiftc)"
PLUGINS="$(cd "$(dirname "$SWIFTC")/../lib/swift/host/plugins" 2>/dev/null && pwd || true)"
if [[ -n "$PLUGINS" && -f "$PLUGINS/libSwiftUIMacros.dylib" ]]; then
  swift build -c release --disable-sandbox
  BIN="$(swift build -c release --disable-sandbox --show-bin-path)/iServer"
else
  CLT_BUILD_DIR="$ROOT/.build/clt-release"
  BIN="$CLT_BUILD_DIR/iServer"
  if [[ ! -x "$BIN" ]] || [[ -n "$(find "$ROOT/Sources/iServer" -name '*.swift' -newer "$BIN" -print -quit)" ]]; then
    CLT_SRC="$CLT_BUILD_DIR/src"
    rm -rf "$CLT_BUILD_DIR"
    mkdir -p "$CLT_BUILD_DIR"
    python3 - "$ROOT/Sources/iServer" "$CLT_SRC" << 'PYEOF'
import os, re, shutil, sys
src_root, dst_root = sys.argv[1], sys.argv[2]
shutil.copytree(src_root, dst_root)
with open(os.path.join(dst_root, "_CLTStateShim.swift"), "w", encoding="utf-8") as f:
    f.write("import SwiftUI\ntypealias _NativeState<Value> = SwiftUI.State<Value>\n")
pat = re.compile(r"@State\b(?!Object)")
for dirpath, _, filenames in os.walk(dst_root):
    for fn in filenames:
        if not fn.endswith(".swift") or fn == "_CLTStateShim.swift":
            continue
        p = os.path.join(dirpath, fn)
        with open(p, "r", encoding="utf-8") as f:
            txt = f.read()
        updated = pat.sub("@_NativeState", txt)
        if updated != txt:
            with open(p, "w", encoding="utf-8") as f:
                f.write(updated)
PYEOF
    CLT_ARGS=(-O -swift-version 6 -sdk "$SDKROOT" -target arm64-apple-macosx26.0 -parse-as-library \
      -Xlinker -platform_version -Xlinker macos -Xlinker 26.0 -Xlinker 27.0)
    if [[ -n "$PLUGINS" && -d "$PLUGINS" ]]; then
      CLT_ARGS+=(-plugin-path "$PLUGINS")
    fi
    CLT_FILES=()
    while IFS= read -r file; do CLT_FILES+=("$file"); done < <(
      find "$CLT_SRC" -name '*.swift' | sort
    )
    echo "Compiling iServer (Release, ~25s)..."
    "$SWIFTC" "${CLT_ARGS[@]}" "${CLT_FILES[@]}" -o "$BIN"
    rm -rf "$CLT_SRC"
  else
    echo "Reusing up-to-date Release binary: $BIN"
  fi
fi

rm -rf "$PACKAGING_DIR"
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
