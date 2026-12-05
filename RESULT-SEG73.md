# RESULT-SEG73.md — DEF (xcvii) DEF-SLA-STRUCT-RETURN-DROP-DOUBLEFREE

**Branch:** `cb-73-drop-move` (created from `5223f959`). No merge, no push, no other tree modified.
**Layer changed:** the Zig SLA plugin text-backend drop analysis/lowering — `src/codegen.zig`. The defect is **not** in sci; no workaround was needed outside the plugin.

## 1. Root cause (first-hand minim evidence)

The checker's place-taint pass records a field move into a returned struct literal under the **source binding name** (e.g. `fold.table`). A local declared with the same name in two sibling branches is emitted under an **alias temp** (`tmp_347`), because `collectRepeatedLetBindings` / `pushBindingAlias` rename it. Every drop decision in `Codegen` queried taint with the **resolved** name (`tmp_347.table`), so the moved-field taint was invisible and the scope-exit deep drop freed `fold.table`'s Vec headers a second time after the move. A single-binding local (`lc`) was emitted under its own name, so its taint matched and it got only a shell free.

Before (generated `minim_xcvii_struct_return4.gsa.sa`, `unicode_table`, then branch):

```
tmp_353 = load tmp_347+8 as ptr
store tmp_350+16, ^tmp_353 as ptr      # fold.table moved into result
...
tmp_358 = load tmp_347+8 as ptr
tmp_359 = load tmp_358+0 as ptr
EXPAND VEC_FREE tmp_359                # deep drop of moved field
tmp_360 = load tmp_358+8 as ptr
EXPAND VEC_FREE tmp_360
```

After:

```
tmp_358 = load tmp_347+8 as ptr
!tmp_358                               # shell-only, same shape as `lc`
```

**Fix:** `src/codegen.zig` adds `dropTaintCovers` / `dropCloneCovers` wrappers that fall back to translating the resolved alias root back to its source binding name(s) (`dropCoversViaAlias`, guarded by a `.`/`[` boundary) before querying the checker. All 19 drop-query sites in `Codegen` (emission gates in `emitDeepValueDropText` / `emitStructFieldDropsText` / `emitTupleElementDropsText` / `emitSmartPointerDropText` / `emitArrayBufferDropText`, and Pass A facts in `dropSepFilterCleanups`) now use the wrappers, so emission and drop-separation stay in agreement.

## 2. Reproduction method

Minims copied verbatim from
`/media/vdb/xiaohuoche-work/task170/wave2/seg6-reverify/run/` into `/tmp/cb73-run`
(the original artifacts directory was not modified). Plugin built and installed
from this tree with `sa plugin install --dev .` into an isolated `HOME`.
Per minim: `gosla check --no-cache <file>.gsa`, then
`sa sla build-exe --no-cache <file>.gsa -o <stem>.bin`, then run the binary.
Env: `SA_PLUGIN_DEV=1`, `SLA_NO_FRESHNESS_CACHE=1`, host `sa` from
`sci-clean/zig-out/bin`, `GOSLA_SA` set as in `reverify-xcvii-minim4.sh`.

## 3. Before / after minim results

| Minim | Before (HEAD plugin, unmodified) | After (fixed plugin) |
|---|---|---|
| `minim_xcvii_struct_return.gsa` (variant 1) | rc=0, `STEP0 / STEP1 / STEP ALL DONE` | rc=0, same output |
| `minim_xcvii_struct_return2.gsa` (variant 2) | rc=0, same output | rc=0, same output |
| `minim_xcvii_struct_return3.gsa` (variant 3) | **rc=134** (`free(): invalid pointer`) | rc=0, same output |
| `minim_xcvii_struct_return4.gsa` (target) | **rc=139** (segfault) | rc=0, `STEP0 / STEP1 / STEP ALL DONE` |

The original `*.run.log` files in the corpus directory record variant 3 as
rc=139 and variant 4 as rc=134 (`free(): invalid pointer`). The two crash
modes swap between runs because the corrupted header is freed from a different
site depending on allocator state; both variants crash before the fix and
both are rc=0 after it. The target `return4` therefore satisfies the
acceptance requirement (rc=134/139 crash → rc=0 with correct output).

## 4. Multi-branch binding trigger surface

| Extra minim | Before | After |
|---|---|---|
| `minim_xcvii_noread.gsa` — two `fold` bindings, `fold.table` moved into the return literal, both `fold.found` reads replaced by `false` | rc=139 | rc=0, correct output |
| `minim_xcvii_singlebind.gsa` — field move and trailing read kept, second binding renamed to `fold2` (single `fold` binding) | rc=0 | rc=0 |

First-hand note: in this environment the no-later-read variant also crashed
before the fix (rc=139), so the later field read is not required to reproduce
the double free for this shape; the alias + field move is sufficient. Both
surface minims stay correct after the fix, and the single-binding control is
unchanged.

## 5. Regression test

`tests/test_unit_def_xcvii_struct_return_field_move.sla`
(`@test "def xcvii field move into return struct does not double free"`).

- Before fix: `1 failed; 0 passed`, `terminated by signal 11`.
- After fix: `1 passed; 0 failed; 0 skipped`.

It reproduces the exact shape: two sibling branches bind `fold`, move
`fold.table` into a returned `XcvResult` literal, then read `fold.found`; the
test reads the returned table's Vec elements at scope exit.

## 6. No-behaviour-change checks

- `zig build test`: **423 pass / 2 fail** both before and after. Failure name
  set unchanged:
  - `plugin_tests.test.sla sab backend lowers typed vec index directly`
  - `lowering_rules.test.shared result generic inner types`
- Targeted corpus sweep (`tests/*drop*.sla`, `*move*.sla`, `*return*.sla`):
  before `83 pass / 3 fail`, after `85 pass / 1 fail`. The only changed
  results are the two duplicate glob entries of the new regression test
  (`1 → 0`). The sole pre-existing failure,
  `tests/test_unit_def_rosetta32_vec_literal_move.sla`, is unchanged.

## 7. Files changed

- `src/codegen.zig` — alias-aware drop taint/clone queries (layer changed).
- `tests/test_unit_def_xcvii_struct_return_field_move.sla` — new regression test.
- `RESULT-SEG73.md` — this report.
