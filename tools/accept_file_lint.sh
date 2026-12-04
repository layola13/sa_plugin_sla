#!/usr/bin/env bash
# Acceptance for `sa sla lint` (51e): physical source line-count lint.
# Usage: tools/accept_file_lint.sh [path-to-sla-cli]
set -uo pipefail
cd "$(dirname "$0")/.."
SLA="${1:-./zig-out/bin/sla}"
TMP="$(mktemp -d /tmp/sla-file-lint-accept.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0
check() {
  local label="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    echo "PASS [$label] (rc=$actual)"
    pass=$((pass + 1))
  else
    echo "FAIL [$label] expected rc=$expected got rc=$actual"
    fail=$((fail + 1))
  fi
}
check_has() {
  local label="$1" needle="$2" file="$3"
  if grep -Fq -- "$needle" "$file"; then
    echo "PASS [$label] found '$needle'"
    pass=$((pass + 1))
  else
    echo "FAIL [$label] missing '$needle'"
    fail=$((fail + 1))
  fi
}

gen() {
  python3 - "$1" "$2" <<'PY'
import sys
path, n = sys.argv[1], int(sys.argv[2])
with open(path, 'w', encoding='utf-8') as f:
    for i in range(n):
        f.write(f'fn f_{i}() -> i32 {{ return 0; }};\n')
PY
}

ok9990="$TMP/ok9990.sla"
over10010="$TMP/over10010.sla"
gen "$ok9990" 9990
gen "$over10010" 10010
test "$(wc -l < "$ok9990")" -eq 9990 || { echo "fixture line count wrong"; exit 1; }
test "$(wc -l < "$over10010")" -eq 10010 || { echo "fixture line count wrong"; exit 1; }

# 1. 9990 lines: lint passes, no diagnostic at all.
"$SLA" lint "$ok9990" >"$TMP/c1.out" 2>"$TMP/c1.err"
check "9990-lines default" 0 $?
if [ -s "$TMP/c1.err" ]; then
  echo "FAIL [9990-lines default] unexpected stderr"; cat "$TMP/c1.err"; fail=$((fail + 1))
else
  echo "PASS [9990-lines default] stderr empty"; pass=$((pass + 1))
fi
check_has "9990-lines scanned" "scanned 1 file(s); 0 over-limit" "$TMP/c1.out"

# 2. 10010 lines: default mode emits a severe warning but still passes.
"$SLA" lint "$over10010" >"$TMP/c2.out" 2>"$TMP/c2.err"
check "10010-lines default warning" 0 $?
check_has "10010-lines warning text" "Severe Warning: $over10010: 10010 lines exceeds per-file limit 10000" "$TMP/c2.err"

# 3. 10010 lines: --strict rejects with file name, actual count, limit.
"$SLA" lint --strict "$over10010" >"$TMP/c3.out" 2>"$TMP/c3.err"
rc3=$?
if [ "$rc3" -ne 0 ]; then
  echo "PASS [10010-lines --strict] rejected (rc=$rc3)"; pass=$((pass + 1))
else
  echo "FAIL [10010-lines --strict] unexpectedly accepted"; fail=$((fail + 1))
fi
check_has "strict diagnostic file+count+limit" "$over10010: 10010 lines exceeds per-file limit 10000" "$TMP/c3.err"

# Threshold customization: loud error on illegal spec, trace on non-default value.
"$SLA" lint --max-lines abc "$ok9990" >"$TMP/c4.out" 2>"$TMP/c4.err"
if [ $? -ne 0 ] && grep -Fq "invalid --max-lines value 'abc'" "$TMP/c4.err"; then
  echo "PASS [illegal threshold] loud error"; pass=$((pass + 1))
else
  echo "FAIL [illegal threshold]"; cat "$TMP/c4.err"; fail=$((fail + 1))
fi
"$SLA" lint --max-lines 10001 "$over10010" >"$TMP/c5.out" 2>"$TMP/c5.err"
check "custom threshold passes" 0 $?
check_has "custom threshold trace" "custom --max-lines=10001 in effect (default 10000)" "$TMP/c5.err"

echo "=========================================="
echo "FILE-LINT ACCEPT: pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
