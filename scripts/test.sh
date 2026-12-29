#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"
# shellcheck source=xcode-env.sh
source "$ROOT_DIR/scripts/xcode-env.sh"
xcode_env
# Hardcoded colours outside Theme.swift: the token system is the only source
# of literal colours. Runs first so a violation fails fast; invoked through
# bash on purpose, so it does not depend on the script's own exec bit.
bash scripts/lint-no-hardcoded-colors.sh
# Check scopes before compiling the regression binaries.
python3 scripts/check-swift-redeclarations.py
python3 Tests/BuildScriptsRegression.py
OUT="$(mktemp -d)"
auth_pid=""
cleanup() {
  # The WebKit fixture also supervises a child app and has its own timeout.
  if [[ -n "$auth_pid" ]]; then
    wait "$auth_pid" || cat "$OUT/webkit.log" >&2
  fi
  rm -rf "$OUT"
}
trap cleanup EXIT

# Compile the shared code once. Keep independent executables so tests that
# change process state (including AppKit activation) do not affect each other.
"$SWIFTC" "${SWIFT_FLAGS[@]}" -parse-as-library -enable-testing \
  -emit-library -static -emit-module -module-name IServerRegressionCore \
  -emit-module-path "$OUT/IServerRegressionCore.swiftmodule" \
  Sources/iServer/{Services,Models}/*.swift \
  Sources/iServer/Views/Components/RomanCredentialField.swift \
  Sources/iServer/Views/DesignSystem/DashboardLayout.swift \
  Sources/iServer/Views/Pages/{ClientList,ClientColumnShare}.swift \
  Sources/iServer/Views/Pages/Settings/{BandwagonLoginPage,BandwagonWebAuthCoordinator}.swift \
  -o "$OUT/libIServerRegressionCore.a"

compile_test() {
  "$SWIFTC" "${SWIFT_FLAGS[@]}" -parse-as-library -I "$OUT" -L "$OUT" \
    -lIServerRegressionCore -module-name "$1Regression" "Tests/$1Regression.swift" -o "$OUT/$1"
}

# WebKit spends most of its time waiting on asynchronous page transitions.
# Let it run while the other fixtures and the app typecheck use the compiler.
compile_test BandwagonAuth
python3 Tests/bwh_auth_fixture.py "$OUT/BandwagonAuth" >"$OUT/webkit.log" 2>&1 &
auth_pid=$!
compile_test HTTP
python3 Tests/http_fixture.py "$OUT/HTTP"
compile_test State
mkdir -p "$OUT/state-home"
HOME="$OUT/state-home" CFFIXED_USER_HOME="$OUT/state-home" ISERVER_TEST_HOME="$OUT/state-home" "$OUT/State"

for name in UsagePolicy InputPolicy TrafficChart Forecast ProxyDiagnosis Security \
            UIComposition ClientColumn Contrast ExecBit BuildConfig Onboarding \
            Interaction ReleaseUpdate SettingsPersistence; do
  compile_test "$name"
  "$OUT/$name"
done

# Also typecheck all application views that no individual test imports.
swiftui_sources "$OUT/AppTypecheck"
"$SWIFTC" "${SWIFT_FLAGS[@]}" -parse-as-library -typecheck "${SWIFTUI_SOURCES[@]}"

auth_result=0
wait "$auth_pid" || auth_result=$?
auth_pid=""
cat "$OUT/webkit.log"
if [[ "$auth_result" != 0 ]]; then exit "$auth_result"; fi

# Credential bridge: wire format, digest pinning, ACL partitions, and the deployed
# helper's refusal of unsigned callers. This is the chain that keeps stored
# credentials readable across app re-signing, so it belongs in the default suite.
bash "$(dirname "$0")/test-credential-bridge.sh"
