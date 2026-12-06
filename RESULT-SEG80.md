# RESULT-SEG80.md — DEF-DEMO-PARSE-ACCUM (CLAIMS (c)), compiler side: Vec of boxed scalar structs

- Branch: `cb-80-dropplan-vec-struct` (from `4626e9be`, the seg-73 merge). Code + one corpus regression test + this report. No push, no merge, no landing.
- Evidence read first: `RESULT-SEG6-DROPPOINT-170.md` (sha256 `625b10e7…`) and `RESULT-SEG6-INSIDE-170.md` in `/media/vdb/xiaohuoche-work/task170/wave2/seg6-reverify/seg6-oom-170/seg6-inside/`. They pin the leak to the compiler's drop plan: `computeDropPlan` classifies `Vec<GosUnicodeFoldPair>` / `Vec<GosUnicodeCaseRange>` as `.buffer`, while the ABI heap-boxes every non-inline-POD struct element (`alloc 16` / `alloc 40`); `VEC_FREE` frees only buffer + header.
- Layer: SLA plugin text backend. Source-level semantics untouched; unicode tables not hoisted/shared; `src/sab_codegen.zig` not edited.

## 1. Fix

`src/type_checker.zig` — `computeDropPlan`'s `Vec<T>` branch: when the element's source-level plan is `.none` but the element type is a struct the ABI heap-boxes, synthesize a non-`.none` element plan (`.deep_struct` with one synthetic field) so the Vec plans `.deep_vec` and the existing `L_DD_HEAD` element walker runs. The predicate excludes primitives, inline-POD structs (`structDeclIsInlinePod`, exactly one 8-byte slot), opaque/union types and drop-excluded types. Follows the DEF-BOXDROP (ii) field-level precedent in the same function.

`src/lowering_rules.zig` — `FieldDropPlan.own_box: bool = false`, default false. Only the synthetic element field sets it; its plan is `.none`, so SAB's `emitStructFieldDrops` skips it and SAB keeps its inline representation.

`src/codegen.zig` — `emitStructFieldDropsText` frees the struct value's heap box via a throwaway-copy `@sa_mem_free` when `own_box` is set (same free pattern as `emitAggregateCellFree`). This is the text-only half of the fix; no SAB source changes.

Emitted `.sa` for the regression test now contains (was bare `EXPAND VEC_FREE v` before):

```
L_DD_BODY_24:
    tmp_81 = load tmp_80+0 as ptr
    tmp_82 = add tmp_81, 0
    call @sa_mem_free(^tmp_82)
    ...
L_DD_DONE_25:
    EXPAND VEC_FREE v
```

## 2. Regression test

- File: `tests/test_unit_def_dropplan_vec_scalar_struct.sla`
- Test name: `seg80 dropplan frees boxed vec scalar struct elements`
- Shape: `Seg80FoldPair { lo: i64, hi: i64 }` (FoldPair shape, 16 B, non-inline-POD); repeated rounds build and drop a 512-element `Vec<Seg80FoldPair>`. RSS is read from `/proc/self/statm` (field 2, via the generated fs wrapper), measured after one warmup round and after 128 build/drop rounds; the test fails when growth exceeds 1024 KB. A leak in element boxes is therefore pinned mechanically, not by a shape-only assertion.

### Fail-before / pass-after (A/B, same test file)

| Plugin | `sa sla test` result | RSS growth |
|---|---|---|
| baseline, rebuilt from unmodified `4626e9be` source | `FAILED. 0 passed; 1 failed; 0 skipped`, panic `8811` | **2,584 KB** |
| fixed tree | `ok. 1 passed; 0 failed; 0 skipped` | **520 KB** |

The growth values were measured with a temporary variant of the same test that panics with the growth value; the committed test uses the 1024 KB bound (>2x margin over the leaked case, comfortably above allocator noise). The fixed test passed three consecutive `--no-cache` runs.

### Compiler-change verification discipline

- Cleared before each build/run: `.sla-cache`, `tests/.sa_cache`, `~/.cache/sa/frontend`, `.zig-cache`, `zig-out`; every run used `SLA_NO_FRESHNESS_CACHE=1` and `--no-cache`.
- Reinstalled the dev plugin after each build with `SA_PLUGIN_DEV=1 sa plugin install --dev .` and verified the installed artifact actually changed. Final A/B installed `~/.local/share/sa_plugins/installed/sla/current/libsla.so`:
  - baseline: sha256 `05ceccd180bf54a8dd3df9c7b5d534d2a944ebf361cb838c97abfde6429a9247`, 127,830,029 B
  - fixed: sha256 `411cf5aa6f72e5ffb9f3faa6edeffe87983485eedf579f89e4cb51897c5010f0`, 127,837,965 B (mtime 2026-12-06 08:35:55 +0800)

## 3. No-behaviour-change checks

- `tests/test_unit_def_xcvii_struct_return_field_move.sla` (seg-73 regression, name `def xcvii field move into return struct does not double free`): `1 passed; 0 failed; 0 skipped` with the fixed plugin.
- Targeted drop/move/return corpus (`tests/*drop*.sla tests/*move*.sla tests/*return*.sla`, 86 files including the new regression):

| Plugin | Result |
|---|---|
| baseline | 84 pass / 2 fail |
| fixed | 85 pass / 1 fail |

  Comparing **name sets**, not just counts: the only changed file is `tests/test_unit_def_dropplan_vec_scalar_struct.sla` (FAILED → ok). The sole pre-existing failure, `tests/test_unit_def_rosetta32_vec_literal_move.sla`, is unchanged; all other 84 files keep their result.

- `zig build test`: **423 pass / 2 fail (425 total)** with the fixed plugin — unchanged from the baseline/seg-73 result. Failure **name set** is exactly the two pre-existing SAB-surface names:
  - `plugin_tests.test.sla sab backend lowers typed vec index directly`
  - `lowering_rules.test.shared result generic inner types`

No full `.sla` suite run; only the targeted sets above. Verification and landing remain the main session's job.
