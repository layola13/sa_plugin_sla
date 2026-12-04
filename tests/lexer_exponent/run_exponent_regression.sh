#!/bin/bash
# 53c targeted gate for scientific-notation exponents in the SLA lexer.
# Run from the repository root (this script cd's there itself).
set -u
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$REPO" || exit 1
SCI_ROOT="${SCI_ROOT:-/home/ctyun/sci-739d936}"
SA="${SA:-$SCI_ROOT/zig-out/bin/sa}"
export PATH="/home/ctyun/.local/bin:$PATH"
export SA_PLUGIN_DEV=1
export SLA_NO_FRESHNESS_CACHE=1
export SA_SLA_FIXTURE_DIR="$REPO/tests/import_fixtures/"
export SA_STD_DIR="${SA_STD_DIR:-$SCI_ROOT/sa_std}"
WORK="$REPO/tests/lexer_exponent/.work"
mkdir -p "$WORK"
fail=0

run_pos() {
    name="$1"
    expected="$2"
    src="tests/lexer_exponent/${name}.sla"
    "$SA" check "$src" > "$WORK/${name}.check.out" 2> "$WORK/${name}.check.err"
    rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "FAIL $name: check rc=$rc"
        sed -n '1,5p' "$WORK/${name}.check.err"
        fail=1
        return
    fi
    "$SA" build-exe "$src" -o "$WORK/${name}_bin" > "$WORK/${name}.build.out" 2> "$WORK/${name}.build.err"
    rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "FAIL $name: build-exe rc=$rc"
        sed -n '1,5p' "$WORK/${name}.build.err"
        fail=1
        return
    fi
    "$WORK/${name}_bin" > "$WORK/${name}.run.out" 2> "$WORK/${name}.run.err"
    rc=$?
    actual="$(cat "$WORK/${name}.run.out")"
    # Compare numerically: a debug-built plugin prints f64 with 10 decimals
    # (`10000000000.0000000000`) while a ReleaseFast one prints `10000000000.0`.
    if [ "$rc" -ne 0 ] || ! python3 -c "import math,sys; sys.exit(0 if math.isclose(float('$actual'), float('$expected'), rel_tol=1e-12, abs_tol=0.0) else 1)"; then
        echo "FAIL $name: run rc=$rc got=[$actual] want=[$expected]"
        fail=1
        return
    fi
    echo "PASS $name: check ok, build-exe ok, run=[$actual] == [$expected]"
}

run_neg() {
    name="$1"
    src="tests/lexer_exponent/${name}.sla"
    "$SA" check "$src" > "$WORK/${name}.check.out" 2> "$WORK/${name}.check.err"
    rc=$?
    if [ "$rc" -eq 0 ]; then
        echo "FAIL $name: malformed exponent was ACCEPTED (silent swallow)"
        fail=1
        return
    fi
    if [ ! -s "$WORK/${name}.check.err" ]; then
        echo "FAIL $name: rejected but no diagnostic emitted"
        fail=1
        return
    fi
    echo "PASS $name: rejected rc=$rc, diagnostic=$(sed -n '1p' "$WORK/${name}.check.err")"
}

echo "=== positives: must check + build-exe + run with correct value ==="
run_pos pos_1e10     "10000000000.0"
run_pos pos_1e5      "100000.0"
run_pos pos_1e_neg3  "0.0015"
run_pos pos_1E10     "10000000000.0"
run_pos pos_3e38     "350000000000000000000000000000000000000.0"

echo "=== negatives: malformed exponents must be loudly rejected ==="
run_neg neg_1dote
run_neg neg_1eplus
run_neg neg_1dote_plus_space
run_neg neg_1eminus

if [ "$fail" -ne 0 ]; then
    echo "EXPONENT REGRESSION: FAIL"
    exit 1
fi
echo "EXPONENT REGRESSION: PASS (5 positives, 4 negatives)"
exit 0
