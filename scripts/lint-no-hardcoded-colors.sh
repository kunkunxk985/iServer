#!/usr/bin/env bash
# Lint: no hardcoded colours outside the token file.
#
# Theme.swift owns all literal colours, including QR paper and badge glyphs.
# System semantic styles (primary, secondary, clear, etc.) remain available.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"
fail=0

check() { # check <label> <grep pattern...>
    local label="$1"; shift
    local hits
    hits=$(grep -rn --include='*.swift' "$@" Sources/iServer/Views/ 2>/dev/null \
        | grep -v "Views/DesignSystem/Theme.swift" || true)
    if [[ -n "$hits" ]]; then
        printf 'FAIL %s\n%s\n' "$label" "$hits"
        fail=1
    fi
}

# Color( initialisers with explicit values (none exist outside Theme.swift today).
check "hardcoded Color( initialiser in Views" -E '(^|[^[:alnum:]_])Color\('
# Hex colour literals (none exist outside Theme.swift today).
check "hardcoded hex colour in Views" -E '0x[0-9A-Fa-f]{6}'
# Catch both Color.white and inferred .white, without matching .whitespaces.
check "hardcoded white in Views" -E '\.white([^[:alnum:]_]|$)'

exit "$fail"
