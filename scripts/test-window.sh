#!/usr/bin/env bash
# Run locally in a logged-in macOS session. A temporary app opens one real window.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/xcode-env.sh
xcode_env
work="$(mktemp -d "${TMPDIR:-/tmp}/iserver-window.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/home"
app="$work/WindowCheck.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
iconutil -c icns packaging/icon.iconset -o "$app/Resources/AppIcon.icns"
cat >"$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>WindowCheck</string>
<key>CFBundleIdentifier</key><string>local.iserver.WindowCheck</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST

# Substitute only the startup/data-loading view. Use the actual App, commands,
# navigation, toolbar, pages and sheets. The fixture never restores credentials.
swiftui_sources "$work/src"
sources=()
for file in "${SWIFTUI_SOURCES[@]}"; do
    if [[ "$file" != */AppRootView.swift ]]; then sources+=("$file"); fi
done
"$SWIFTC" "${SWIFT_FLAGS[@]}" -parse-as-library \
    "${sources[@]}" Tests/NativeWindowRegression.swift \
    -o "$app/MacOS/WindowCheck"
unset ISERVER_SNAPSHOT_DIR ISERVER_SNAPSHOT_APPEARANCE
HOME="$work/home" CFFIXED_USER_HOME="$work/home" \
    python3 Tests/bwh_auth_fixture.py "$app/MacOS/WindowCheck" -showMenuBarExtra NO -IServerWindowTest YES
