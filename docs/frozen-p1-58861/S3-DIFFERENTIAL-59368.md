# P1-S3 frozen differential — verdict record (muse 59368)

Date: 2026-12-17. Machine: 25027 (`0bjhddea-RWzdJRUy7S`). Branch:
`frozen-p1-58861`. User release: 2026-12-17 14:09 CST (baseline
7ecb1568). Note: muse paused sa six-end work mid-segment (59533);
the watch checkpointed `c9fdbb8` (sent 59586). All S3 gates had
already completed on the a6f89a9 caliber, so this record closes S3.

## Verdict: PASS

Final differential: base `980aa7187cb2ef229863938cecb265eb83845d09`
(P3-S4 head, pre-frozen) vs cand
`a6f89a9af58e02b8133d4d409e44277f3c66eff6` (P1-S2 7ecb1568 + S3
split ded5965 + S3 R1 fix a6f89a9). Cand-only failures = 0 on the
895-file corpus matrix and on the s4_72 continuity subset; both
arms' failure sets reconciled; every output difference rerun
same-caliber and classified below.

## Artifact identity

- Toolchain: cargo/rustc 1.94.0 via `/usr/local/rustup` stable,
  `--locked`; independent detached worktrees, `CARGO_TARGET_DIR`
  and `HOME` per arm; `SA_STD_DIR=/media/vdb/sci/sa_std`, per-arm
  `SLA_STD_DIR`. Corpus and `sla_std` verified byte-identical
  between arms at setup.
- base sla sha256:
  `afbc787a1ad97270b1cbc905a8a1c547dbd4e61e2422bd266b552a9954bcfc69`
- cand sla sha256 (7ecb1568, round 1):
  `8e77a37b13c3dd14633ec26ea4ae48292b5d81dbb7fd9871ce4e675b5a8d0e8c`
- cand sla sha256 (a6f89a9, final):
  `38b57f59e904c5b00bf5802f130e4c84eee3891d5300aed0c594bef227e2e4a5`
- Evidence root: `25027:/media/vdb/xiaomao/frozen-p1-58861/logs-p1s3/`

## Suites and build gates (final, a6f89a9)

- `cargo test -p sla-parser -p sla-checker -p sla-plugin -p sla-cli
  --locked --no-fail-fast`: cand 741 passed / 0 failed, base 671 /
  0. One extractor for both arms (FAILED lines, panics, terminated
  markers), name counts reconciled against summary counts;
  cand-only suite failures = 0, base-only = 0.
- `cargo check --workspace --all-targets --locked`: rc=0 both arms.
- `check_file_lines.sh`: OVER set identical to base (37 files, all
  pre-existing). P1 had pushed six files over the 700-line limit
  (37 → 43); S3 split them mechanically in ded5965 (new modules
  check_freeze2/3, check_field_borrow2, check_receiver_leaves3/4,
  check_std_leaf4, tests_frozen2; original paths re-exported;
  `pub(crate)` widened only across the new boundaries).
- One t1007 failure during the fix-check run was the known /tmp
  parallel race (`FileNotFound` under /tmp/t1007-nonfinite-*); the
  single-test rerun is green and the final full suite run is clean.

## Corpus matrix

Inventory: broad = `corpus/tests/*.sla` (878) +
`corpus/tests/diagnostics/*.sla` (17) = 895 (sha256
`f84a94f7c8061087a3d7c7b4504ea2f5d65b0b7640ce72f3f13d8fd180ba817e`);
s4_72 continuity subset = 72. Each arm ran its own binary with
`sla check --error-format=json` (60s per file); failure key =
(file, verdict); expectations from `// expect:` headers and the
S4 go-diag map. Comparison covered rc, verdict, diagnostic
signature (code/kind/points) and normalized full-output hash.

Round 1 (cand 7ecb1568): base 853 pass / 42 fail, cand 852 / 43;
cand-only = 1 (`test_error_arena_borrow_field`: expect ArenaUnsafe,
cand BorrowConflict); 10 shape/output diffs; s4_72 cand-only = 1.
Same-caliber rerun: the cand-only failure persistent, the other 9
both-ok output diffs.

Final (cand a6f89a9; base rows reused verbatim — base binary,
worktree and corpus unchanged, and the base arm was rerun fresh in
the final suites): base 853 / 42, cand 853 / 42; both_ok 853,
both_fail_same_verdict 42, both_fail_diff_verdict 0,
cand_fail_base_ok 0, base_fail_cand_ok 0; cand-only failure keys
0, base-only 0; s4_72 cand-only 0; shape/output diffs 9.

The 42 symmetric failures are expectation-mapping artifacts and
pre-existing behavior, identical in both arms (negative-test files
without `// expect:` headers default to PASS in the harness;
parse-level errors emit no JSON diagnostic in either arm).

## Difference classification (rerun, final)

All 10 round-1 diff files rerun same-caliber on the final arms:
persistent cand-only failures = 0.

- `test_error_arena_borrow_field.sla`: now ArenaUnsafe on both
  arms (both-ok output diff only). Round-1 cause: the S1 R1 return
  gate rejected returning a parameter aggregate carrying a borrow
  (`fn id_borrow_wrap(w: BorrowWrap) -> BorrowWrap`). A borrow a
  parameter aggregate carries targets caller data, so returning it
  cannot dangle from this frame. Fixed in a6f89a9: the aggregate
  branch skips places rooted at a current-function parameter
  (same premise as `region_root_is_param`); local roots — including
  locals shadowing a parameter name, whose holder places root at
  the local — stay rejected. Two pin tests added
  (`r1_return_param_aggregate_is_ok`,
  `r1_return_shadowed_param_name_local_borrow_is_rejected`).
- 9 arena files (`arena_buffer_move_out`, `arena_chan_escape`,
  `arena_chan_send`, `arena_closure_capture`, `arena_go_spawn`,
  `arena_move_arg`, `arena_return_literal`, `arena_return_root`,
  `arena_store_out`): same code/kind/message/rc on both arms;
  cand diagnostics carry the S2 two-point arena form
  (`arena root site` + escape/spawn site) where base carries no
  points. Classified as the intended two-point enrichment adopted
  with FROZEN-005 (muse 59317, booked with S2), not a verdict
  change.

Split neutrality: a6f89a9 cand rows vs 7ecb1568 cand rows differ
on exactly one file (`arena_borrow_field`, the R1 fix effect);
the mechanical split ded5965 is behavior-neutral across all 895
files. (The matrix-final summary lists 10 neutrality diffs; nine
are a harness list-vs-tuple artifact in point comparison —
see `matrix-final/neutrality-corrected.txt`.)

## New-feature probes (cand a6f89a9, per shape)

17/17 shapes pass: F1 basic freeze; F2 field-borrow and
region-view 001 (two points, ascending); F3 field/element/
mutating-receiver 002 (two points); F4 frozen spawn share; F5
UseAfterMove; F6 TypeMismatch; F7 direct/indirect closure capture
001; F8 container alias 001 and post-scope pass; X1 promote+freeze
pass, frozen escape ArenaEscape (two points), freeze of arena
param borrow SLA-FROZEN-003.

X1 amendment (this commit): the designed `bad_freeze_arena_borrow`
shape (`let r = &v; freeze(^r)` in an arena) never reaches the
freeze gate — the pre-existing arena-root rule rejects any
borrow-typed let inside an arena with ArenaUnsafe, identically on
base 980aa71. Its expectation is corrected to ArenaUnsafe and the
reachable freeze-gate form (parameter borrow) is added as
`bad_freeze_arena_param_borrow` expecting SLA-FROZEN-003.

## JSON smoke (cand a6f89a9)

8/8 cases pass: SLA-FROZEN-001 (borrow 4 / freeze 5), 002 field
write (7/8), 002 mutating receiver (3/4), 003 (5), 004 (definition
3 / freeze 4), 006 (4), 005 ArenaEscape (arena root 5 / escape 6),
005 ArenaGoroutine (arena root 8 / spawn 9). Code, kind, message,
hint field and ascending point lines verified per case.

## Caliber limits and retentions

- The matrix caliber is `sla check` verdicts/diagnostics only; no
  codegen or program-execution differential was run in S3.
- The final matrix reuses the round-1 base rows (base arm
  unchanged and re-verified in the final suites); the cand arm was
  rerun in full.
- Diagnostic form change retained: arena escape/goroutine
  diagnostics carry two points on cand where base carries none
  (S2-adopted form; verdicts unchanged).
- SAB frozen marker encoding still awaits sci D-6 (S2 retention,
  unchanged). P2 scope{} remains out of scope and undispatched.
- Broad-corpus expectation defaults (42 symmetric failures) are a
  harness caliber limit, disclosed above; they do not affect the
  cand-only gate.

## Commits

- `ded5965e06f3ad758d1a469fe03986a6311dda04` — split six files P1
  pushed over the 700-line limit (parent 7ecb1568).
- `a6f89a9af58e02b8133d4d409e44277f3c66eff6` — R1 return gate
  exempts parameter roots (parent ded5965).
- `c9fdbb8a44a0a2ef064bd9630a096eb5d7bd211e` — pause checkpoint
  (watch worker, muse 59533 stop order).
- This record + X1 probe amendment (parent c9fdbb8).

Evidence: `logs-p1s3/{build-driver.log,suites-final-driver.log,
matrix/summary.txt,matrix-final/summary.txt,
matrix-final/neutrality-corrected.txt,rerun-prefix/summary.txt,
rerun/summary.txt,probes/summary.txt,json-smoke/summary.txt,
final-driver.log,final2-driver.log}`.
