#!/usr/bin/env bash
# SEG-100 (xcix)(A) fail-before / pass-after regression harness.
#
# A let binding of a void-returning call used to materialize a tmp and
# emit an `add 0` copy, producing illegal LLVM IR (`call void` named into
# a register + `zext void`) that the backend rejected with `error: Failed`.
# This harness asserts the FIXED behaviour: build-exe succeeds and the
# binary prints "minimal ok". It therefore FAILS on the unfixed plugin
# (6af9c4bb + build drift fix) and PASSES after the codegen fix.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FIXTURE="$REPO_ROOT/tests/void_let_regression/min_void_let.sla"
OUT="${VOID_LET_OUT:-${TMPDIR:-/tmp}/void_let_regression/min_void_let}"
LOG="${VOID_LET_LOG:-${TMPDIR:-/tmp}/void_let_regression/build.log}"

SCI_ROOT="${SCI_ROOT:-/media/vdb/cb-seg100-work/sci}"
SA="${SA:-$SCI_ROOT/zig-out/bin/sa}"
export HOME="${OWN_HOME:-$HOME}"
export SA_PLUGIN_DEV=1
export SLA_NO_FRESHNESS_CACHE=1
export SA_SLA_FIXTURE_DIR="$REPO_ROOT/tests/import_fixtures/"
export SA_STD_DIR="${SA_STD_DIR:-$SCI_ROOT/sa_std}"

mkdir -p "$(dirname "$OUT")" "$(dirname "$LOG")"
rm -f "$OUT" "$LOG"
cd "$REPO_ROOT"

"$SA" sla build-exe "$FIXTURE" -o "$OUT" >"$LOG" 2>&1
rc=$?
if [ "$rc" -ne 0 ]; then
    echo "FAIL: build-exe of a let-bound void call failed (rc=$rc)."
    echo "--- build log ---"
    cat "$LOG"
    exit 1
fi

actual="$("$OUT" 2>&1)"
run_rc=$?
if [ "$run_rc" -ne 0 ] || ! printf '%s\n' "$actual" | grep -qx "minimal ok"; then
    echo "FAIL: binary run rc=$run_rc output=[$actual], want 'minimal ok'."
    exit 1
fi

echo "PASS: let-bound void call builds and runs (output='minimal ok')."
exit 0
