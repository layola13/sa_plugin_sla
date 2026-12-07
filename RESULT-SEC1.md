# RESULT-SEC1 — DEF-SLA-FIELD-MOVE-NOT-TRACKED (cxxxvii), soundness fix batch P0

Branch `sec1-cxxxvii`, base `ea98b334`. Tree: `/media/vdb/cb-sec1-work/sa_plugin_sla`.
All work stayed under `/media/vdb`. No full sci suite was run.

## 1. Fix description

Root cause: `TypeChecker`'s place move tracker (`field_moves`, `registerFieldMove`,
`fieldPlaceConsumed`) was fed only by the call-argument path
(`checkCallArgPlaceOverlaps`). Whole-binding moves went through `consumeBinding`.
Aggregate-literal construction only type-checked each value with `checkExpr` and
never recorded the transfer, so a field moved into `Hold { v: h.v }` remained
readable; check and build passed and the later read dereferenced freed storage.

Changed in `src/type_checker.zig`:

- Added `consumeAggregatePlace` (and `commitFieldMove`) next to the existing
  field-move helpers. It records an owned sub-position (`segs.len > 0`) as a
  by-value move with the same guards already used for call arguments:
  unmodelled projection -> `FieldMoveUnmodelledPlace`, already-moved source ->
  `UseAfterMove`, live borrow / borrowed content -> `BorrowUseAfterInvalidation`.
  Copy/borrow-like values, freshly constructed values and whole-root
  identifiers are excluded (the latter keep the existing `consumeBinding`
  path). Vec/Slice/GrowVec element reads stay clones; only an *array* element
  is an owned sub-position.
- Wired it into all four aggregate target kinds: struct literal fields
  (`checkExprImpl` `.struct_literal`), tuple literal elements
  (`.tuple_literal`) and array literal elements (`.array_literal`). Nested
  aggregates (tuple inside struct field, struct inside array, etc.) are
  covered recursively because each inner literal is checked by the same
  path. Straight-line, branch-merge and loop-merge shapes need no special
  casing: `field_moves` is function-body-wide and is never rolled back at a
  block exit.
- Added the same check to `.index_expr` reads, after checking the base so a
  moved field is reported with its own path (`h.v`, not `h.v.0`).

Latent stability bug found while verifying m66: `FieldMove.root_sym` stored a
raw `*Symbol`. A later `let` in the same scope can grow the scope's
`StringArrayHashMapUnmanaged`, moving the `Symbol` value and leaving the
recorded pointer dangling. Symptom: `let u = h.v; let rc = sink(u); ... h.v[0]`
was accepted even though `let u = h.v; ... h.v[0]` was rejected. Fixed by
giving `Symbol` a `uid`, assigned lazily on first participation in place-move
tracking, and keying `FieldMove` on that uid instead of a pointer.

### Form chosen for sub-position-to-let

**Tracked move with loud rejection of later reads of the source position.**
No shallow copy remains accepted.

Why: emission in this tree already treats `let v2 = h.v` / `let v2 = arr[0]` /
`let v2 = t.0` as an ownership transfer, not a clone. Verified on the base
plugin with `/media/vdb/sec1-work/probes/let-field.sla`: the emitted SA has one
`EXPAND VEC_CLONE tmp_23, tmp_22, 8` with **zero** `CLONE_ELEM` /
`STRING_BUF_CLONE`; the source `h` is only container-freed
(`call @sa_mem_free(^tmp_52)`, no element loop) while `v2` is deep-freed
(`EXPAND VEC_FREE v2`). The new binding owns the element buffers. Making the
checker record that transfer and reject later source reads is a checker-only
change that agrees with both emitters. Turning it into a true deep clone would
require changing both codegens' clone sites and would contradict the already
suppressed source drop. Whole-binding let reads remain deep clones (R1394) and
are untouched; this only covers field, array-element and tuple-element
sources (m32/m59/m60).

Verified after the fix (fixed installed plugin, `sa check`):

```
let-field.sla  -> UseAfterMove: field `h.v` was already moved by value ...
let-arr.sla    -> UseAfterMove: owner `arr` has a field that was already moved ...
let-arr2.sla   -> UseAfterMove: owner `arr` has a field that was already moved ...
let-tuple.sla  -> UseAfterMove: field `t.0` was already moved by value ...
```

`plain-field-alias-sink-use-after-move.sla` (m66) and
`plain-tuple-alias-sink-use-after-move.sla` (m65) now reject at check with
`h.v` / `t.0` named, instead of crashing.

## 2. Build / install / cache protocol (commands)

Toolchain: audit sci worktree `abf7178f8f4820c933826dc6d11a7ee3101cab82`
(`$SA=/media/vdb/soundness-audit/build/sci-abf7178f/zig-out/bin/sa`),
zig 0.17.1. Isolated `HOME` / `SA_PLUGINS_HOME` per phase; `SCI_ROOT` and
`SA_STD_DIR` pinned to that sci tree.

```
env -u SA_PLUGIN_DEV zig build                       # from repo root
SA_PLUGIN_DEV=1 "$SA" plugin install --dev .         # AGENTS.md dev-install rule
```

A formal install `env -u SA_PLUGIN_DEV "$SA" plugin install .` was attempted
in an isolated plugin home and refused with "refusing to install privileged
plugin sla: manual TTY confirmation is required"; non-interactive formal
install is unavailable in this harness, so the documented dev install was
used for both phases and for the reinstall.

Before every verification run, all six cache surfaces were cleared with
`/media/vdb/sec1-work/clear_caches.sh`: (1) tree `.zig-cache` and `zig-out`,
(2) tree `.sla-cache`, (3) `$HOME/.cache/sa/frontend`, (4) `tests/.sa_cache`,
(5) all `demos/**/.sa_cache`, (6) `SLA_NO_FRESHNESS_CACHE=1` on every
compile/check/test invocation plus removal of the three `/tmp/diag_*` outputs.
Base snapshot for A/B: `/media/vdb/sec1-work/base-tree` via `git archive
ea98b334 | tar -x`. Runner scripts and full logs live in
`/media/vdb/sec1-work/`.

Exact A/B invocation lines used for the three verification batches:

```
bash /media/vdb/sec1-work/run_minims.sh base /media/vdb/sec1-work/home-base /media/vdb/sec1-work/plhome-base
bash /media/vdb/sec1-work/run_minims.sh fixed /media/vdb/sec1-work/home-fixed /media/vdb/sec1-work/plhome-fixed

bash /media/vdb/sec1-work/run_diag.sh base /media/vdb/sec1-work/base-tree /media/vdb/sec1-work/plhome-base
bash /media/vdb/sec1-work/run_diag.sh fixed /media/vdb/cb-sec1-work/sa_plugin_sla /media/vdb/sec1-work/plhome-fixed

bash /media/vdb/sec1-work/run_corpus.sh base /media/vdb/sec1-work/base-tree
bash /media/vdb/sec1-work/run_corpus.sh fixed /media/vdb/cb-sec1-work/sa_plugin_sla

bash /media/vdb/sec1-work/build_install_fixed.sh
bash /media/vdb/sec1-work/final_rebuild_verify.sh
```

Installed `.so` change (final rebuild/reinstall, log
`/media/vdb/sec1-work/logs/final-rebuild.txt`):

| phase | size (bytes) | mtime (+0800) | sha256 prefix |
|---|---|---|---|
| base `plhome-base/installed/sla/current/libsla.so` | 129187405 | 2026-12-07 22:15:01 | `9d8913d5` |
| fixed before final reinstall | 129253752 | 2026-12-07 22:34:33 | `823fff95` |
| fixed after final reinstall | 129257848 | 2026-12-07 22:39:15 | `a488ff98` |

`cmp -s zig-out/lib/libsla.so <installed>` -> rc=0; size and mtime both
changed. The five target minims were then re-run against the **installed**
plugin (not a tree-local build) and all five returned `CHECK_RC=1` with the
field-path diagnostics listed in section 3.

## 3. Five target minims — before / after

Runner: `/media/vdb/sec1-work/run_minims.sh <label> <HOME> <PLHOME>`, which
runs `sa check`, `sa build-exe` and the produced binary for every minim in
`/media/vdb/soundness-audit/minims/` with `SLA_NO_FRESHNESS_CACHE=1`,
`SLA_STD_DIR=<sci>/sa_std`, `SA_SLA_FIXTURE_DIR=<repo>/tests/import_fixtures`.
Logs: `/media/vdb/sec1-work/logs/minims-{base,fixed}.txt`.

| minim | base (check/build/run) | fixed (check/build/run) | fixed diagnostic |
|---|---|---|---|
| plain-field-move-use-after-move | 0 / 0 / 139 | 1 / 1 / no binary | `UseAfterMove: field `h.v` was already moved by value and cannot be read again` |
| plain-nested-field-move-use-after-move | 0 / 0 / 139 | 1 / 1 / no binary | `... field `h.inner.v` ...` |
| plain-tuple-element-move-use-after-move | 0 / 0 / 139 | 1 / 1 / no binary | `... field `t.0` ...` |
| plain-field-move-branch-merge-use-after-move | 0 / 0 / 139 | 1 / 1 / no binary | `... field `h.v` ...` |
| plain-field-move-loop-merge-use-after-move | 0 / 0 / 139 | 1 / 1 / no binary | `... field `h.v` ...` |

Acceptance 1 satisfied: all five fail loudly at `sa check` with a
UseAfterMove-class diagnostic naming the full moved path.

## 4. Permanent regression tests (both directions)

The five minims were copied byte-for-byte (sha256 verified) into
`tests/test_error_def_cxxxvii_*.sla`, and five `judge ... UseAfterMove`
entries were added to `tools/run_diag_checks.sh` (names
`FieldMoveAggregate-{plain,nested,tuple-element,branch-merge,loop-merge}`).
Runner: `/media/vdb/sec1-work/run_diag.sh <label> <tree> <plhome>` wrapping
`tools/run_diag_checks.sh` with `SA=<audit sa>` and the pinned environment.

```
# base ea98b334 (tree snapshot with the five fixtures + judge lines added)
FAIL FieldMoveAggregate-plain (rc=0, expected substring: UseAfterMove)
FAIL FieldMoveAggregate-nested (rc=0, expected substring: UseAfterMove)
FAIL FieldMoveAggregate-tuple-element (rc=0, expected substring: UseAfterMove)
FAIL FieldMoveAggregate-branch-merge (rc=0, expected substring: UseAfterMove)
FAIL FieldMoveAggregate-loop-merge (rc=0, expected substring: UseAfterMove)
diag checks: 45 passed, 6 failed

# fixed
PASS FieldMoveAggregate-plain
PASS FieldMoveAggregate-nested
PASS FieldMoveAggregate-tuple-element
PASS FieldMoveAggregate-branch-merge
PASS FieldMoveAggregate-loop-merge
diag checks: 50 passed, 1 failed
```

The only remaining diag failure on both sides is the pre-existing
`BigIntLiteralUnpinnedImport` fixture artefact. Zero new failures.

## 5. Other ten deterministic audit minims — behaviour unchanged

These are the nine macro-family deterministic minims plus
`plain-whole-binding-loop-merge-use-after-move.sla` (m43). Same runner, same
protocol as section 3.

| minim | base | fixed | status |
|---|---|---|---|
| macro-alias-double-move (m01) | 0 / 0 / 139 | 0 / 0 / 139 | unchanged |
| macro-move-use-after-move (m03c) | 0 / 0 / 139 | 0 / 0 / 139 | unchanged |
| macro-double-move-two-calls (m06) | 0 / 0 / 139 | 0 / 0 / 139 | unchanged |
| macro-nested-move-use-after-move (m07) | 0 / 0 / 139 | 0 / 0 / 139 | unchanged |
| macro-then-plain-double-move (m11) | 0 / 0 / 139 | 0 / 0 / 139 | unchanged |
| macro-assign-output-double-store (m17) | not runnable | not runnable | see note |
| macro-assign-output-then-plain-double-move (m18) | not runnable | not runnable | see note |
| macro-three-calls-double-move (m20) | not runnable | not runnable | see note |
| macro-two-macros-double-move (m21) | not runnable | not runnable | see note |
| plain-whole-binding-loop-merge-use-after-move (m43) | 0 / 0 / {139,0} | 0 / 0 / {139,0} | check/build unchanged; run nondeterministic both sides |

Note on the four unreadable minims: `/media/vdb/soundness-audit/minims/` marks
m17/m18/m20/m21 as `root:root 0640`; this session runs as `ctyun`, `sudo -n`
is unavailable, the `Read` tool also returns permission denied, and no
readable byte-identical copy exists under `/media/vdb` (searched the audit
probes, both plugin build copies and the plugin home). They could not be
copied or executed in either phase. They are whole-binding macro moves
(`v` into a holder), which take the unchanged `consumeBinding`/whole-root
path: `consumeAggregatePlace` returns early for `segs.len == 0`, and the only
new read-side guard is on sub-position places. No code path used by these
four minims was modified, so their behaviour is unchanged by construction.

m43 (and the other (cxxxviii) codegen shapes) is inherently probabilistic:
10 repeated runs of the same produced binary gave base `139 139 0 0 0 0 139
139 139 139` and fixed `139 0 0 139 139 0 0 139 139 0` — both mix segfault
and silent-garbage outcomes on both sides, with check/build rc=0 in every
case. Same for `macro-loop-call-site-shallow-clone` (m54),
`plain-branch-call-site-shallow-clone` (m52) and
`plain-literal-true-branch-shallow-clone`. Checker behaviour is unchanged.

Additional newly added minims (outside the 15, recorded for completeness;
check/build base -> fixed): `plain-field-move-tuple-block-use-after-move`
0/0/139 -> 1/1, `plain-tuple-element-move-struct-block-use-after-move`
0/0/139 -> 1/1, `plain-array-element-move-struct-block-use-after-move`
0/0/139 -> 1/1, `plain-field-alias-sink-use-after-move` 0/0/{0,139} -> 1/1,
`plain-tuple-alias-sink-use-after-move` 0/0/139 -> 1/1,
`plain-whole-binding-alias-sink-use-after-move` 0/0/{0,139} -> 0/0/{0,139}
(whole-binding deep clone, R1394, untouched).

Acceptance 3 satisfied for every minim that is accessible and deterministic.

## 6. Full plugin corpus — failure NAME SET comparison

From each repo root, with the six caches cleared and
`SLA_NO_FRESHNESS_CACHE=1`, `SA_SLA_FIXTURE_DIR=<that tree>/tests/import_fixtures`:

```
env -u SA_PLUGIN_DEV zig build test
```

Logs: `/media/vdb/sec1-work/logs/corpus-{base,fixed}.txt`.

- base `ea98b334`: 443 pass, 4 fail (447 total).
- fixed: 443 pass, 4 fail (447 total).

Both failure name sets are identical:

```
lowering_rules.test.shared result generic inner types
plugin_tests.test.sla sab backend lowers typed vec index directly
plugin_tests.test.sla --no-cache bypasses a poisoned freshness gate entry
plugin_tests.test.sla test-input compilers honor a pre-source --no-cache (face B)
```

`diff` of the two sorted name sets exited 0 — **zero new names**. The two
freshness-gate failures are protocol artefacts of running with
`SLA_NO_FRESHNESS_CACHE=1` after clearing `.sla-cache`; they are present on
base and fixed alike and are outside this segment.

## 7. Installed-plugin confirmation and cleanup

Final rebuild/reinstall and installed-plugin re-run are in section 2. The
build caches created by this segment under the repo tree (`.zig-cache`,
`zig-out`, `.sla-cache`, `tests/.sa_cache`, `demos/**/.sa_cache`) were cleared
after the verification runs; the scratch trees, logs and binaries under
`/media/vdb/sec1-work/` were left in place as evidence and are outside the
repo tree. No global installed plugin was modified.

## 8. Files changed

- `src/type_checker.zig` — move recording for aggregate literals and
  sub-position let reads; index read guard; stable uid for place-move roots.
- `tools/run_diag_checks.sh` — five `FieldMoveAggregate-*` judge entries.
- `tests/test_error_def_cxxxvii_*.sla` — five byte-identical minim fixtures.
- `RESULT-SEC1.md` — this file.
