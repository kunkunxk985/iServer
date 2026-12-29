# shellcheck shell=bash
# Shared macOS toolchain setup for iServer scripts.
# Prefer an existing DEVELOPER_DIR, then `xcode-select -p`, then default Xcode.app.
xcode_env() {
  local developer platform plugins
  if [[ -z "${DEVELOPER_DIR:-}" ]]; then
    if developer="$(xcode-select -p 2>/dev/null)"; then
      DEVELOPER_DIR="$developer"
    elif [[ -d /Applications/Xcode.app/Contents/Developer ]]; then
      DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    else
      printf 'Set DEVELOPER_DIR or install Xcode (a macOS SDK is required)\n' >&2
      return 1
    fi
  fi
  export DEVELOPER_DIR
  export PATH="$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/bin:$PATH"
  if ! SDKROOT="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null)"; then
    printf 'macOS SDK missing (DEVELOPER_DIR=%s)\n' "$DEVELOPER_DIR" >&2
    return 1
  fi
  export SDKROOT
  [[ -d "$SDKROOT" ]] || {
    printf 'macOS SDK path invalid: %s\n' "$SDKROOT" >&2
    return 1
  }

  # Observation usually lives in the toolchain, SwiftUI in the macOS platform.
  # A Command Line Tools installation need not have a platform directory.
  SWIFTC="$(xcrun --find swiftc)"
  SWIFT_FLAGS=(-swift-version 6 -sdk "$SDKROOT" -target arm64-apple-macosx26.0 -j 6)
  HAS_SWIFTUI_MACROS=0
  platform="$(xcrun --sdk macosx --show-sdk-platform-path 2>/dev/null || true)"
  for plugins in "$(dirname "$SWIFTC")/../lib/swift/host/plugins" \
                 "$platform/Developer/usr/lib/swift/host/plugins"; do
    [[ -d "$plugins" ]] || continue
    SWIFT_FLAGS+=(-plugin-path "$plugins")
    if [[ -f "$plugins/libSwiftUIMacros.dylib" ]]; then
      HAS_SWIFTUI_MACROS=1
    fi
  done
}

# Collect sources without splitting paths on spaces. Only CLT needs a private
# copy where the State wrapper is spelled without the missing SwiftUI macro.
swiftui_sources() {
  local root="Sources/iServer" file
  if [[ "$HAS_SWIFTUI_MACROS" == 0 ]]; then
    echo "Using Command Line Tools compatibility shim (SwiftUI macro unavailable)"
    python3 - "$root" "$1" <<'PY'
from pathlib import Path
import re, shutil, sys

root = Path(sys.argv[2])
shutil.copytree(sys.argv[1], root)
for path in root.rglob("*.swift"):
    text = path.read_text(encoding="utf-8")
    updated = re.sub(r"@State\b", "@_NativeState", text)
    if updated != text:
        path.write_text(updated, encoding="utf-8")
(root / "_CLTStateShim.swift").write_text(
    "import SwiftUI\ntypealias _NativeState<Value> = SwiftUI.State<Value>\n", encoding="utf-8")
PY
    root="$1"
  fi
  SWIFTUI_SOURCES=()
  while IFS= read -r file; do SWIFTUI_SOURCES+=("$file"); done < <(
    find "$root" -name '*.swift' | sort
  )
}
