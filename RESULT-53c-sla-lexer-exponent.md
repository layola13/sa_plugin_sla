# RESULT-53c-sla-lexer-exponent.md — SLA lexer: accept scientific notation

**Date:** 2026-12-05. **Assignment:** 53c-sla-lexer-exponent (CB queue, after
53b-retry, before 55-json; dispatched by main session 2026-12-04 ~23:1x).
**Branch:** `fix-lexer-exponent`. **Do NOT push to GitHub** — commit stays on
the branch; landing is the main session's job.

## 0. Scope and root cause

Fixed only the lexer layer. `src/lexer.zig` number scanning (old lines 381-425)
stopped at the first non-digit / `.` / `_`; `e`/`E` was never considered. So
`1.0e10` was emitted as `float_literal("1.0")` + `identifier("e10")` (parser:
`found 'e10'`), while `1e5` went through the int path and the trailing-alphanumeric
sweep folded `e5` into an `int_literal`, which the parser rejected as
`InvalidCharacter`. `parser.zig:3323` already uses `std.fmt.parseFloat(f64, clean)`,
which accepts exponents natively — **parser untouched**.

Change: in the decimal-number loop, on `e`/`E`, look ahead for `[+-]?` followed
by at least one digit; if present, consume the whole exponent and set `is_float`
(true for integer mantissas too). If no exponent digit follows, do **not** consume
the marker — the mantissa plus `e`/`E` stay separate tokens and the parser still
rejects loudly (no silent swallow).

Fix confirmed against verifier evidence:
`/home/ctyun/psa-uo-work/repro/sci_notation_minim.result`,
7442 bytes, sha256 `bb6bbb204b5abb140cb8dc6fad334d47694492e4ba0638d218cad96af3659283`.

## 1. Files changed

- `src/lexer.zig` — exponent folding in the number scanner; two new Zig unit
  tests: `scientific notation lexes as a single float literal`,
  `malformed exponents are not swallowed`.
- `tests/lexer_exponent/` — 5 positive and 4 negative `.sla` regression
  fixtures plus `run_exponent_regression.sh` (the targeted gate).

## 2. Verification protocol

All commands run with cwd = repo root (`/home/ctyun/sa_plugin_sla-53c`).
Host sa: `/home/ctyun/sci-739d936/zig-out/bin/sa` (same binary as the minim).
zig: `/tools/zig/zig` 0.17.1 (the `zig build` driver is extremely slow cold on
this box; warm cache used for rebuilds).

```
export SA_PLUGIN_DEV=1
export SLA_NO_FRESHNESS_CACHE=1
export SA_SLA_FIXTURE_DIR=<repo>/tests/import_fixtures/
export SA_STD_DIR=/home/ctyun/sci-739d936/sa_std
export SCI_ROOT=/home/ctyun/sci-739d936
HOME/SA_PLUGINS_HOME = /home/ctyun/sa-plugin-53c-home (isolated; shared install untouched)
```

Before each rebuild: `rm -rf .sla-cache` and
`$HOME/.cache/sa/std-flatten/v1/verdicts` (verdict cache is the seventh face).

Plugin rebuild + reinstall + md5:
- baseline installed `libsla.so` md5 `152d2266ac56ca0a887401aaca50ddbd`
- fixed installed `libsla.so` md5 `46cd966ec8a1009ab9e72de391e7c54e`
  (built `zig-out/lib/libsla.so` md5 matches; both `current` and `0.1.8`
  installed copies carry the same hash)

## 3. Before / after — failure name-set comparison (not just counts)

**Before fix** (baseline plugin, `/tmp/sla53c-prefix-regression.log`):
- positive failure set = `pos_1e10, pos_1e5, pos_1e_neg3, pos_1E10, pos_3e38`
  (all 5 fail at `check`; `1.0e10` → `found 'e10', expected semicolon`;
  `1e5` → `error.InvalidCharacter`).
- negative failure set = `{}`; 4/4 malformed exponents rejected loudly.
- unit test `scientific notation lexes as a single float literal` **failed**:
  expected `1.0e10`, got `1.0` (`/tmp/sla53c-zigtest-prefix.log`).

**After fix** (`/tmp/sla53c-postfix-regression2.log`):
- positive failure set = `{}`; all 5 pass `check` + `build-exe` + run with
  numerically correct values: `10000000000.0`, `100000.0`, `0.0015`,
  `10000000000.0`, `350000000000000000000000000000000000000.0`.
  (Debug-built plugin prints f64 with 10 decimals; the gate compares with
  `math.isclose(rel_tol=1e-12)`, not exact strings.)
- negative failure set = `{}`; all 4 still rejected with a `Syntax Error`
  diagnostic: `1.0e` (found `e`), `1e+` (InvalidCharacter on `;`),
  `1.0e+ x` (found `e`), `1e-` (InvalidCharacter on `;`).
- new Zig unit tests 2/2 pass; pre-existing lexer tests
  `numeric separators lex as single literal` 3/3 and `basic lexing` 2/2 pass.

Only the targeted gate and the directly related lexer unit tests were run —
no full suite.

## 4. Out of scope — registered only, not fixed

A syntax error inside an `@import`ed file is still wrapped as a file-less,
line-less `Import Error: failed to expand @import SLA sources: error.SyntaxError`
at build-exe time (check of the root file returns 0). Print sites:
`plugin_commands.zig:586`, `plugin_compile.zig:111,724` only print the error
enum. This segment does not touch it.

## 5. Evidence — git log and file listing

The fix commit (branch `fix-lexer-exponent`, clone `/home/ctyun/sa_plugin_sla-53c`)
is `fd96abb8` — real, queryable with `git log`:

```
$ git log --oneline -3
fd96abb8 fix(lexer): fold scientific-notation exponents into number tokens
22a288d3 sla_std: add bytes module (S6)
10c12584 fix: restore loop-end drop-taint snapshot for replaced statements

$ git show --stat --oneline HEAD
fd96abb8 fix(lexer): fold scientific-notation exponents into number tokens
 .gitignore                                      |   2 +
 RESULT-53c-sla-lexer-exponent.md                | 104 ++++++++++++++++++++++++
 src/lexer.zig                                   |  57 +++++++++++++
 tests/lexer_exponent/neg_1dote.sla              |   9 ++
 tests/lexer_exponent/neg_1dote_plus_space.sla   |  10 ++
 tests/lexer_exponent/neg_1eminus.sla            |   9 ++
 tests/lexer_exponent/neg_1eplus.sla             |   9 ++
 tests/lexer_exponent/pos_1E10.sla               |   9 ++
 tests/lexer_exponent/pos_1e10.sla               |   9 ++
 tests/lexer_exponent/pos_1e5.sla                |  10 ++
 tests/lexer_exponent/pos_1e_neg3.sla            |   9 ++
 tests/lexer_exponent/pos_3e38.sla               |   9 ++
 tests/lexer_exponent/run_exponent_regression.sh |  87 ++++++++++++++++++++
 13 files changed, 333 insertions(+)
```

```
$ ls -l src/lexer.zig tests/lexer_exponent/ RESULT-53c-sla-lexer-exponent.md
-rw-r--r-- 1 ctyun ctyun  4870 12月  5 03:08 RESULT-53c-sla-lexer-exponent.md
-rw-r--r-- 1 ctyun ctyun 27834 12月  5 03:04 src/lexer.zig

tests/lexer_exponent/:
总计 40
-rw-r--r-- 1 ctyun ctyun  268 12月  5 01:53 neg_1dote_plus_space.sla
-rw-r--r-- 1 ctyun ctyun  207 12月  5 01:53 neg_1dote.sla
-rw-r--r-- 1 ctyun ctyun  193 12月  5 01:53 neg_1eminus.sla
-rw-r--r-- 1 ctyun ctyun  193 12月  5 01:53 neg_1eplus.sla
-rw-r--r-- 1 ctyun ctyun  214 12月  5 01:52 pos_1e10.sla
-rw-r--r-- 1 ctyun ctyun  202 12月  5 01:52 pos_1E10.sla
-rw-r--r-- 1 ctyun ctyun  267 12月  5 01:52 pos_1e5.sla
-rw-r--r-- 1 ctyun ctyun  208 12月  5 01:52 pos_1e_neg3.sla
-rw-r--r-- 1 ctyun ctyun  205 12月  5 01:52 pos_3e38.sla
-rw-r--r-- 1 ctyun ctyun 2942 12月  5 03:07 run_exponent_regression.sh
```

`RESULT` update commit is added on top of `fd96abb8`; this document records the
fix commit above, which is the one the main session needs to land.
