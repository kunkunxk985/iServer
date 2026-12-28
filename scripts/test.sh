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
SWIFTC="$(xcrun --find swiftc)"
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
ARGS=(-swift-version 6 -sdk "$SDKROOT" -target arm64-apple-macosx26.0)
# @Observable is an external macro. SwiftPM injects the plugin path itself, but a
# bare swiftc invocation does not, and fails with "ObservationMacros ... malformed
# response" on every file that uses it. Point at the toolchain's plugin directory.
PLUGINS="$(cd "$(dirname "$SWIFTC")/../lib/swift/host/plugins" 2>/dev/null && pwd || true)"
if [[ -n "$PLUGINS" && -d "$PLUGINS" ]]; then
  ARGS+=(-plugin-path "$PLUGINS")
fi
COMMON=(Sources/iServer/Services/*.swift Sources/iServer/Models/*.swift)
"$SWIFTC" "${ARGS[@]}" "${COMMON[@]}" Tests/HTTPRegression.swift -o "$OUT/http"
python3 Tests/http_fixture.py "$OUT/http"
"$SWIFTC" "${ARGS[@]}" "${COMMON[@]}" Tests/StateRegression.swift -o "$OUT/state"
"$OUT/state"

"$SWIFTC" "${ARGS[@]}" -parse-as-library \
  Sources/iServer/Models/APIModels.swift \
  Tests/UsagePolicyRegression.swift -o "$OUT/usage-policy-regression"
"$OUT/usage-policy-regression"

"$SWIFTC" "${ARGS[@]}" -parse-as-library \
  Sources/iServer/Views/Components/RomanCredentialField.swift \
  Tests/InputPolicyRegression.swift -o "$OUT/input-policy-regression"
"$OUT/input-policy-regression"

"$SWIFTC" "${ARGS[@]}" -parse-as-library \
  Sources/iServer/Services/*.swift \
  Sources/iServer/Models/*.swift \
  Tests/TrafficChartRegression.swift -o "$OUT/traffic-chart-regression"
"$OUT/traffic-chart-regression"

"$SWIFTC" "${ARGS[@]}" -parse-as-library \
  Sources/iServer/Models/APIModels.swift \
  Sources/iServer/Models/TrafficChartData.swift \
  Sources/iServer/Models/TrafficForecast.swift \
  Tests/ForecastRegression.swift -o "$OUT/forecast-regression"
"$OUT/forecast-regression"

"$SWIFTC" "${ARGS[@]}" -parse-as-library \
  Sources/iServer/Services/ProxyDiagnosis.swift \
  Sources/iServer/Services/BWHClient.swift \
  Sources/iServer/Services/JSONValue.swift \
  Sources/iServer/Services/SecureURLPolicy.swift \
  Sources/iServer/Services/SettingsStore.swift \
  Sources/iServer/Services/KeychainCredentialStore.swift \
  Sources/iServer/Services/CredentialBridgeClient.swift \
  Sources/iServer/Models/*.swift \
  Tests/ProxyDiagnosisRegression.swift -o "$OUT/proxy-diagnosis-regression"
"$OUT/proxy-diagnosis-regression"

"$SWIFTC" "${ARGS[@]}" -parse-as-library \
  Tests/SecurityRegression.swift -o "$OUT/security-regression"
"$OUT/security-regression"

"$SWIFTC" "${ARGS[@]}" -parse-as-library \
  Tests/UICompositionRegression.swift -o "$OUT/ui-composition-regression"
"$OUT/ui-composition-regression"

"$SWIFTC" "${ARGS[@]}" -parse-as-library \
  Sources/iServer/Models/APIModels.swift \
  Sources/iServer/Views/DesignSystem/DashboardLayout.swift \
  Sources/iServer/Views/Pages/ClientList.swift \
  Sources/iServer/Views/Pages/ClientColumnShare.swift \
  Tests/ClientColumnRegression.swift -o "$OUT/client-column-regression"
"$OUT/client-column-regression"

# Rules that used to live as prose in Docs/ (contrast baseline, script exec
# bits, build-config pins, onboarding guards, keyboard/tap targets). Each
# test reads the code it locks, so the Docs no longer have to restate it.
"$SWIFTC" "${ARGS[@]}" -parse-as-library \
  Tests/ContrastRegression.swift -o "$OUT/contrast-regression"
"$OUT/contrast-regression"

"$SWIFTC" "${ARGS[@]}" -parse-as-library \
  Tests/ExecBitRegression.swift -o "$OUT/exec-bit-regression"
"$OUT/exec-bit-regression"

"$SWIFTC" "${ARGS[@]}" -parse-as-library \
  Tests/BuildConfigRegression.swift -o "$OUT/build-config-regression"
"$OUT/build-config-regression"

"$SWIFTC" "${ARGS[@]}" -parse-as-library \
  Tests/OnboardingRegression.swift -o "$OUT/onboarding-regression"
"$OUT/onboarding-regression"

"$SWIFTC" "${ARGS[@]}" -parse-as-library \
  Sources/iServer/Views/Pages/ClientColumnShare.swift \
  Tests/InteractionRegression.swift -o "$OUT/interaction-regression"
"$OUT/interaction-regression"

"$SWIFTC" "${ARGS[@]}" -parse-as-library \
  Sources/iServer/Services/ReleaseUpdateClient.swift \
  Sources/iServer/Services/AppUpdateInstaller.swift \
  Tests/ReleaseUpdateRegression.swift -o "$OUT/release-update-regression"
"$OUT/release-update-regression"

"$SWIFTC" "${ARGS[@]}" -parse-as-library \
  Tests/SettingsPersistenceRegression.swift -o "$OUT/settings-persistence-regression"
"$OUT/settings-persistence-regression"

"$SWIFTC" "${ARGS[@]}" -parse-as-library \
  "${COMMON[@]}" \
  Sources/iServer/Views/Pages/Settings/BandwagonLoginPage.swift \
  Sources/iServer/Views/Pages/Settings/BandwagonWebAuthCoordinator.swift \
  Tests/BandwagonAuthRegression.swift -o "$OUT/bwh-auth-regression"
python3 Tests/bwh_auth_fixture.py "$OUT/bwh-auth-regression"

# Full typecheck of every app source. The regression binaries above only cover
# slices, so a SwiftUI edit no test touches would otherwise fail only on the
# user's Mac. Typecheck only: no binary, no run.
# CommandLineTools ships SwiftUI.State<Value> as both a propertyWrapper and an
# external macro without libSwiftUIMacros.dylib; alias SwiftUI.State directly
# when libSwiftUIMacros.dylib is absent so CommandLineTools-only Macs still run
# the full 100% Swift 6 typecheck.
if [[ -n "$PLUGINS" && -f "$PLUGINS/libSwiftUIMacros.dylib" ]]; then
  # shellcheck disable=SC2207
  ALL_SOURCES=($(find Sources/iServer -name '*.swift' | sort))
  "$SWIFTC" "${ARGS[@]}" -parse-as-library -typecheck "${ALL_SOURCES[@]}"
else
  TYPECHECK_DIR="$OUT/AppTypecheck"
  python3 - "$TYPECHECK_DIR" << 'PYEOF'
import os, re, shutil, sys
dst_root = sys.argv[1]
shutil.copytree("Sources/iServer", dst_root)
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
  # shellcheck disable=SC2207
  ALL_SOURCES=($(find "$TYPECHECK_DIR" -name '*.swift' | sort))
  "$SWIFTC" "${ARGS[@]}" -parse-as-library -typecheck "${ALL_SOURCES[@]}"
fi

# Credential bridge: wire format, digest pinning, ACL partitions, and the deployed
# helper's refusal of unsigned callers. This is the chain that keeps stored
# credentials readable across app re-signing, so it belongs in the default suite.
bash "$(dirname "$0")/test-credential-bridge.sh"
