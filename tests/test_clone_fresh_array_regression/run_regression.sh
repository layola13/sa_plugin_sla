#!/usr/bin/env bash
# DEF-CLONE-SHALLOW-SHARE (cxlvii) regression: a Vec/GrowVec clone must own
# a fresh element array. On the buggy plugin VEC_CLONE shares element
# storage with the original holder and the L_CLONE_ELEM loop writes each
# deep-cloned String buffer back into the shared slot; after c79f6997
# restored deep element release, the two holders double-free the same
# buffers (rc 134/139).
#
# This harness asserts the FIXED behaviour, so it FAILS on the pre-fix
# plugin and PASSES once the clone is built into a fresh container:
#   - check/build succeed for all four fixtures;
#   - each binary runs 10x with rc=0 and byte-exact expected output;
#   - 1010 must emit `seed\nseed\n` (the two element reads).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FIX="$REPO_ROOT/tests/test_clone_fresh_array_regression"
OUT="${CXLVII_OUT:-${TMPDIR:-/tmp}/cxlvii-clone-regression.$$}"
if [ -f /content/tools/env.sh ]; then . /content/tools/env.sh; fi
export HOME="${OWN_HOME:-$HOME}"
export SLA_NO_FRESHNESS_CACHE=1
export SA_PLUGIN_DEV=1
SA="${SA:-sa}"
if [ -z "${SA_SLA_FIXTURE_DIR:-}" ]; then
  export SA_SLA_FIXTURE_DIR="$REPO_ROOT/tests/import_fixtures"
fi

mkdir -p "$OUT"
fail=0
for name in \
  clone-shallow-share-field-return-fn-tail-1010 \
  clone-shallow-share-tuple-sink-branch-1015 \
  clone-shallow-share-field-sink-branch-1078 \
  clone-shallow-share-bare-borrow-fn-tail-2011; do
  case "$name" in
    *1010) expected=$'seed\nseed\n' ;;
    *1015) expected=$'ok\n' ;;
    *1078) expected=$'ok\n' ;;
    *2011) expected=$'seed\nseed\n' ;;
  esac
  name_failed=0
  cp "$FIX/$name.sla" "$OUT/$name.sla" || { echo "FAIL: cannot copy $name fixture"; fail=1; continue; }
  (cd "$OUT" && "$SA" check "$name.sla" > "$OUT/$name.check.log" 2>&1)
  rc=$?
  if [ "$rc" -ne 0 ]; then echo "FAIL: $name check rc=$rc"; head -10 "$OUT/$name.check.log"; name_failed=1; fail=1; continue; fi
  (cd "$OUT" && "$SA" build-exe "$name.sla" --no-incremental > "$OUT/$name.build.log" 2>&1)
  rc=$?
  if [ "$rc" -ne 0 ]; then echo "FAIL: $name build rc=$rc"; head -10 "$OUT/$name.build.log"; name_failed=1; fail=1; continue; fi
  BIN=$(find "$OUT" -maxdepth 1 -type f -executable -name "$name*" ! -name '*.sla' ! -name '*.log' ! -name '*.sa' 2>/dev/null | head -1)
  if [ -z "$BIN" ]; then echo "FAIL: $name produced no binary"; name_failed=1; fail=1; continue; fi
  for i in $(seq 1 10); do
    "$BIN" > "$OUT/$name.run.$i.log" 2>&1
    rc=$?
    if [ "$rc" -ne 0 ] || ! cmp -s "$OUT/$name.run.$i.log" <(printf '%s' "$expected"); then
      echo "FAIL: $name run#$i rc=$rc out=[$(cat "$OUT/$name.run.$i.log")] expected=[$expected]"
      name_failed=1; fail=1; break
    fi
  done
  if [ "$name_failed" -eq 0 ]; then echo "PASS: $name (10/10 rc=0, byte-exact output)"; fi
done
rm -rf "$OUT"
if [ "$fail" -eq 0 ]; then
  echo "cxlvii clone-fresh-array regression: PASS"
  exit 0
fi
echo "cxlvii clone-fresh-array regression: FAIL"
exit 1
