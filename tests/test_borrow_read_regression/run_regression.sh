#!/usr/bin/env bash
# SEC-BORROW (cxxxix) regression: a naked Vec element borrow `&v[0]` must
# not carry an owning release obligation. On the buggy plugin the emitted
# SA retires the borrowed String result with `EXPAND STRING_BUF_FREE r`
# at scope exit while the L_DD deep-release loop still frees the element
# buffer -> double-free (m97), or a block-tail free followed by a
# block-external UAF read (m118).
#
# This harness asserts the FIXED behaviour and therefore FAILS on the
# base plugin and PASSES once SEC-BORROW lands:
#   - check/build succeed for both fixtures;
#   - the emitted .sa has no `EXPAND STRING_BUF_FREE` on the borrow result;
#   - the produced binary runs 10x with rc=0 and exact expected output.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FIX="$REPO_ROOT/tests/test_borrow_read_regression"
OUT="${SEC_BORROW_OUT:-${TMPDIR:-/tmp}/sec-borrow-regression.$$}"
LOG="${SEC_BORROW_LOG:-$OUT/run.log}"
if [ -f /content/tools/env.sh ]; then . /content/tools/env.sh; fi
export HOME="${OWN_HOME:-$HOME}"
export SLA_NO_FRESHNESS_CACHE=1
# Dev-mode install is the only supported mode on this host; the Zig build
# itself is done with `env -u SA_PLUGIN_DEV`, only `sa` calls need dev mode.
export SA_PLUGIN_DEV=1
SA="${SA:-sa}"
if [ -z "${SA_SLA_FIXTURE_DIR:-}" ]; then
  export SA_SLA_FIXTURE_DIR="$REPO_ROOT/tests/import_fixtures"
fi

mkdir -p "$OUT"
fail=0
for name in m97-element-borrow m118-block-borrow; do
  case "$name" in
    m97-element-borrow) expected='seed' ;;
    m118-block-borrow)  expected='seed
seed' ;;
  esac
  name_failed=0
  cp "$FIX/$name.sla" "$OUT/$name.sla" || { echo "FAIL: cannot copy $name fixture"; fail=1; continue; }
  (cd "$OUT" && "$SA" check "$name.sla" > "$OUT/$name.check.log" 2>&1)
  rc=$?
  if [ "$rc" -ne 0 ]; then echo "FAIL: $name check rc=$rc"; head -10 "$OUT/$name.check.log"; name_failed=1; fail=1; continue; fi
  (cd "$OUT" && "$SA" build-exe "$name.sla" > "$OUT/$name.build.log" 2>&1)
  rc=$?
  if [ "$rc" -ne 0 ]; then echo "FAIL: $name build rc=$rc"; head -10 "$OUT/$name.build.log"; name_failed=1; fail=1; continue; fi
  if grep -q 'EXPAND STRING_BUF_FREE r' "$OUT/$name.sa"; then
    echo "FAIL: $name emitted SA still frees the borrowed result r"
    grep -n 'EXPAND STRING_BUF_FREE r' "$OUT/$name.sa"
    name_failed=1; fail=1
    continue
  fi
  BIN=$(find "$OUT" -maxdepth 1 -type f -executable -name "$name*" ! -name '*.sla' ! -name '*.log' ! -name '*.sa' 2>/dev/null | head -1)
  if [ -z "$BIN" ]; then echo "FAIL: $name produced no binary"; name_failed=1; fail=1; continue; fi
  for i in $(seq 1 10); do
    "$BIN" > "$OUT/$name.run.$i.log" 2>&1
    rc=$?
    actual="$(cat "$OUT/$name.run.$i.log")"
    if [ "$rc" -ne 0 ] || [ "$actual" != "$expected" ]; then
      echo "FAIL: $name run#$i rc=$rc out=[$actual] expected=[$expected]"
      name_failed=1; fail=1
      break
    fi
  done
  if [ "$name_failed" -eq 0 ]; then echo "PASS: $name (10/10 rc=0, exact output, no STRING_BUF_FREE r)"; fi
done
rm -rf "$OUT"
if [ "$fail" -eq 0 ]; then
  echo "SEC-BORROW regression: PASS"
  exit 0
fi
echo "SEC-BORROW regression: FAIL"
exit 1
