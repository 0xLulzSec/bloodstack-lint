#!/usr/bin/env bash
# release-gate.sh — fail-closed release gate for bloodstack-lint.
#
# Every step must pass; a missing tool, file, or pin is a failure,
# never a skip:
#   1. CI pin check: every GitHub Action pinned to a 40-char commit
#      SHA, the Blood tarball pinned by sha256, no pipe-to-shell.
#   2. ANTI_PATTERNS.sh (ERR-20261231-001/002/003 mechanical guards).
#   3. SHA256SUMS verifies against the working tree.
#   4. blood check . + blood check examples + blood test .
#
# Overrides: BLOOD=/path/to/blood, ANTI_PATTERNS=/path/to/ANTI_PATTERNS.sh
set -euo pipefail

cd "$(dirname "$0")/.."

fail() { echo "release-gate: FAIL: $*" >&2; exit 1; }

BLOOD="${BLOOD:-blood}"
command -v "$BLOOD" >/dev/null 2>&1 || fail "blood toolchain not found (set BLOOD=)"
command -v sha256sum >/dev/null 2>&1 || fail "sha256sum not found"

# 1. CI pins.
ci=.github/workflows/ci.yml
[ -f "$ci" ] || fail "$ci missing"
uses_lines=$(grep -E '^[[:space:]]*-?[[:space:]]*uses:' "$ci" || true)
[ -n "$uses_lines" ] || fail "no actions found in $ci"
while IFS= read -r line; do
    echo "$line" | grep -Eq '@[0-9a-f]{40}([[:space:]]|#|$)' \
        || fail "unpinned action in $ci: $line"
done <<EOF
$uses_lines
EOF
grep -Eq '"[0-9a-f]{64}[[:space:]]' "$ci" \
    || fail "Blood tarball sha256 pin missing in $ci"
if grep -Eq 'curl[^|]*[|][[:space:]]*(sh|bash)' "$ci"; then
    fail "pipe-to-shell install in $ci"
fi
echo "release-gate: CI pins ok"

# 2. Anti-patterns guard (fail closed when unavailable).
ANTI_PATTERNS="${ANTI_PATTERNS:-$HOME/memory/ANTI_PATTERNS.sh}"
[ -f "$ANTI_PATTERNS" ] || fail "ANTI_PATTERNS.sh not found at $ANTI_PATTERNS (set ANTI_PATTERNS=)"
bash "$ANTI_PATTERNS" .
echo "release-gate: ANTI_PATTERNS ok"

# 3. Checksums.
[ -f SHA256SUMS ] || fail "SHA256SUMS missing"
sha256sum -c SHA256SUMS
echo "release-gate: SHA256SUMS ok"

# 4. Typecheck + tests (from inside the clone, ERR-20261231-004).
"$BLOOD" check .
"$BLOOD" check examples
"$BLOOD" test .
echo "release-gate: blood check + test ok"
echo "release-gate: PASS"
