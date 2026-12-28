#!/usr/bin/env bash
# Linux pre-push check for iServer.
#
# Run the Foundation-only tests and validate Package.swift with Swift 6.2+.
# AppKit, SwiftUI and Security checks run on macOS using scripts/test.sh.
# Override SWIFT and SWIFTC to point to a local toolchain.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"
SWIFTC="${SWIFTC:-$ROOT_DIR/../swift/usr/bin/swiftc}"
SWIFT="${SWIFT:-$ROOT_DIR/../swift/usr/bin/swift}"
if [[ ! -x "$SWIFTC" ]]; then
  echo "test-linux.sh: no Swift toolchain at $SWIFTC" >&2
  echo "Install it first (see ~/workspace/swift, Swift 6.2 for Ubuntu 24.04)," >&2
  echo "or set SWIFTC to a swiftc binary." >&2
  exit 2
fi
echo "Using swiftc: $SWIFTC"
"$SWIFTC" --version | head -1

# Manifest check: evaluate Package.swift the way `swift build` does.
# CI never reads the manifest (test.sh compiles files directly), so a
# tools-version/platform mismatch only surfaced in the release workflow.
echo "--- manifest"
if "$SWIFT" package dump-package > /dev/null; then
  echo "PASS manifest"
else
  echo "FAIL manifest"
  exit 1
fi
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
ARGS=(-swift-version 6 -parse-as-library)

# The VM shell runs with umask 0007, so a fresh checkout lands scripts at
# 0770/0660 instead of 0755/0644. ExecBitRegression reads on-disk modes and
# requires exactly 0755, so restore the modes git records before running.
# This changes no tracked content: git only stores the exec bit, and
# `git status` stays clean.
git ls-files -s scripts/ | while read -r mode _ _ path; do
  case "$mode" in
    100755) chmod 755 "$path" || true ;;
    100644) chmod 644 "$path" || true ;;
  esac
done

declare -a PASSED=()
declare -a FAILED=()

# run_test <name> <swift files...>: compile, run, record PASS/FAIL.
# The compile and the run are both guarded by `if` so a failure records
# instead of aborting the script under `set -e`.
run_test() {
  local name="$1"; shift
  echo "--- $name"
  if "$SWIFTC" "${ARGS[@]}" "$@" -o "$OUT/$name" && "$OUT/$name"; then
    echo "PASS $name"
    PASSED+=("$name")
  else
    echo "FAIL $name"
    FAILED+=("$name")
  fi
}

run_test usage-policy \
  Sources/iServer/Models/APIModels.swift \
  Tests/UsagePolicyRegression.swift

run_test forecast \
  Sources/iServer/Models/APIModels.swift \
  Sources/iServer/Models/TrafficChartData.swift \
  Sources/iServer/Models/TrafficForecast.swift \
  Tests/ForecastRegression.swift

run_test ui-composition \
  Tests/UICompositionRegression.swift

run_test client-column \
  Sources/iServer/Models/APIModels.swift \
  Sources/iServer/Views/DesignSystem/DashboardLayout.swift \
  Sources/iServer/Views/Pages/ClientList.swift \
  Sources/iServer/Views/Pages/ClientColumnShare.swift \
  Tests/ClientColumnRegression.swift

run_test contrast \
  Tests/ContrastRegression.swift

run_test exec-bit \
  Tests/ExecBitRegression.swift

run_test build-config \
  Tests/BuildConfigRegression.swift

run_test onboarding \
  Tests/OnboardingRegression.swift

run_test interaction \
  Sources/iServer/Views/Pages/ClientColumnShare.swift \
  Tests/InteractionRegression.swift

run_test settings-persistence \
  Tests/SettingsPersistenceRegression.swift

echo
echo "Linux suite: ${#PASSED[@]} passed, ${#FAILED[@]} failed (of 10)"
if [[ ${#FAILED[@]} -gt 0 ]]; then
  printf 'FAILED: %s\n' "${FAILED[@]}"
  exit 1
fi
echo "All 10 Linux-feasible regression tests passed."
