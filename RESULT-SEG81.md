# RESULT-SEG81.md — DEF-SLA-VEC-CLONE-ELEMSIZE (CLAIMS xcviii)

**Branch:** `cb-81-vec-clone-elemsize`, base `257b49b6` (master). One commit, no merge, no push.
**Layer:** the Zig SLA plugin, both text and SAB emitters. No `sci`/`sa_std` file was changed.

## 1. Mechanism (pinned with a minim before fixing)

The original `(xcvii)` minim defines `struct R16 { lo: i64, hi: i64, stride: i64 }`
— a **24-byte** record (the name is historical). The defect is independent of
`(xcvii)` and is a silent wrong answer, not a reject.

**Which clone paths compute elem_size, from what type information:**

| Path | elem_size source |
|---|---|
| SA-text `genVecCloneValue` / `genGrowVecCloneValue` | `self.vecElementSlotSize(elem_ty)` → `src/codegen.zig:14196`, `:14205` |
| SAB `genVecCloneValue` / `genGrowVecCloneValue` | `lowering_rules.vecElementSlotSize(elem_ty)` → `src/sab_codegen.zig:8294`, `:8308` |
| Shared rule | `src/lowering_rules.zig:4938` `vecElementSlotSize`: compact scalars use their ABI width, everything else `@max(abiTypeSize(ty), 8)` |
| ABI size | `src/lowering_rules.zig:3980` `abiTypeSize`: `.user_defined` → **8** (a record pointer) |
| Inline-POD test | `src/lowering_rules.zig:5666` `structDeclIsInlinePod`: only a struct whose record image is exactly 8 bytes is stored inline |

So a 4-, 16-, 24- or 40-byte struct element is **heap-boxed**: its Vec slot holds
only an 8-byte record pointer and the buffer stride is 8. `VEC_CLONE`
(`VEC_AS_SLICE` + `VEC_FROM_SLICE` + `@sa_vec_extend_from_slice`) copies
`len * 8` bytes: the pointers, not the records. That is the "one-third"
symptom for the 3-word `R16` — only one of the three words per element is
copied. Cloning is shallow: both vectors alias the same element records.

**Where the wrong constant stops being harmless:** the follow-up element loop
`genVecCloneValueDeep` (`src/codegen.zig:14637`, SAB `src/sab_codegen.zig:8642`)
is gated by `deepCloneNeeded` (`src/codegen.zig:14238`, `:14219` pre-fix).
That predicate returns true only when a type's fields own heap handles
(String/Vec/Box/array/...). A scalar-only struct returns false, so the loop
never runs and the 8-byte pointer copy is the whole clone.

**Root cause (one sentence):** `deepCloneNeeded` conflates "owns handles" with
"needs a full value copy" — a heap-boxed scalar struct owns no handles yet its
8-byte slot is only a pointer to a full-size record, so VEC_CLONE's slot-stride
memcpy leaves the clone aliasing the source.

Generated SA, fail-before (`tests/test_unit_def_vec_clone_scalar_struct.sla`,
first clone, pristine `257b49b6` plugin):

```
    EXPAND VEC_CLONE tmp_23, v4, 8
    c4 = tmp_23
    ...                         # no element copy loop
```

Pass-after, same source:

```
    EXPAND VEC_CLONE tmp_23, v4, 8
    tmp_24 = call @sa_vec_len(&tmp_23)
    tmp_25 = load tmp_23+Vec_ptr as ptr
    ...
L_CLONE_ELEM_BODY_8:
    tmp_29 = mul tmp_27, 8
    tmp_31 = load tmp_30+0 as ptr
    tmp_32 = alloc 4                  # fresh full-size record
    tmp_33 = load tmp_31+0 as u32
    store tmp_32+0, tmp_33 as u32
    store tmp_30+0, ^tmp_32 as ptr    # clone's slot points at its own record
```

## 2. Minim: fail-before / pass-after

`/tmp/seg81-run/minim_clone_alias.sla` clones a `Vec<R16>` with two elements,
writes `c[0].lo = 999`, then prints both vectors. R4 (4 B), R16 (16 B), R24
(24 B) and tuple-element variants were also built; all fields of all elements
print correctly before the fix, so the defect only appears on mutation.

| Plugin | stdout |
|---|---|
| pristine `257b49b6` | `v0=999 c0=999` / `v1=20000 c1=20000` (source mutated — aliasing) |
| fixed | `v0=10240 c0=999` / `v1=20000 c1=20000` (independent records) |

Both backends showed the alias before (`sa build-exe` and
`sa sla build-exe --test-backend sab`) and are independent after.

## 3. Fix

Add a clone-specific predicate in both emitters:
`vecCloneElementNeedsFullCopy` (`src/codegen.zig:14224`, `src/sab_codegen.zig:8336`).
It is `deepCloneNeeded(ty) || (ty is a non-opaque/non-union, non-inline-POD,
shallow-copyable user struct)`. `genVecCloneValueDeep` and
`genGrowVecCloneValueDeep` call it at the gate (`src/codegen.zig:14639`,
`:14654`; `src/sab_codegen.zig:8644`, `:8653`). When true, the existing
`genReplaceBufferElementsWithClones` loop materializes a fresh record of the
struct's real ABI size and stores its pointer in the clone's slot, using
`genShallowCopyCallArgValue` / its SAB mirror.

The VEC_CLONE **elem_size itself stays the slot size (8 for boxed structs)**:
increasing it would desynchronize push/index/runtime strides and over-read the
source buffer. "Full element" is therefore delivered by the record-copy loop,
not by lying about the slot width. Behaviour is unchanged for 8-byte elements
(primitives, inline-POD structs, word handles) — the predicate is false and no
loop is emitted. Opaque/union/non-copyable structs are excluded; map key/value
clone paths still use `deepCloneNeeded` unchanged.

## 4. Regression (fail-before / pass-after)

`tests/test_unit_def_vec_clone_scalar_struct.sla` — one `@test`, 4/16/24-byte
struct elements, all fields checked before and after mutating the clone.

| Plugin | `sa sla test ... --no-cache` |
|---|---|
| pristine `257b49b6` | `[FAIL]`, `FAILED. 0 passed; 1 failed; 0 skipped`, panic `8103` |
| fixed | `[PASS] seg81 vec clone copies full element records for scalar structs`, `ok. 1 passed; 0 failed; 0 skipped` |

## 5. Unchanged related results

Baseline and fixed plugin, same test set, identical result lines
(`/tmp/seg81-run/sweep-{base,fixed}.txt`):

- `test_unit_def_xcvii_struct_return_field_move.sla` (seg-73): 1 pass / 0 fail.
- clone-related: `deep_copy_clone_surfaces` 3/0, `deep_copy_clone_struct` 2/0,
  `ownership_transfer_clone` 8/0, `recursive_struct_clone` 1/0,
  `lxxiii_clone_ptr_cycle` 1/0, `a1_structlit_vec_reuse` 1/0,
  `a1_ifcond_vec_reuse` 1/0, `def5_borrow_extract_clone` 3/0 — all unchanged.
- seg-80 drop regression (`test_unit_def_dropplan_vec_scalar_struct.sla`):
  the test lives on `merge-seg80`, not on this master base. Built that tree
  pristine and with **only the SEG-81 patch applied**: before `ok. 1 passed`,
  after `ok. 1 passed` (seg-73 companion also 1 pass / 0 fail in both).

## 6. `zig build test` — failure name sets

`env -u SA_PLUGIN_DEV zig build test`, pristine worktree vs fixed tree:

```
423 pass, 2 fail (425 total)   [both]
error: 'plugin_tests.test.sla sab backend lowers typed vec index directly' failed
error: 'lowering_rules.test.shared result generic inner types' failed
```

`sorted name set before == sorted name set after` (`diff` empty). Compared by
name, not count; no new failure and no failure was masked.

## 7. Discipline / environment

- Cold caches: `.sla-cache` / `.sa_cache` removed in each test cwd;
  `SLA_NO_FRESHNESS_CACHE=1` on every compile/test invocation.
- Build: `env -u SA_PLUGIN_DEV zig build`; dev plugin installed with
  `SA_PLUGIN_DEV=1 sa plugin install --dev .` into isolated HOMEs
  (`/tmp/seg81-home`, `/tmp/seg81-base-home`, `/tmp/seg81-seg80-{base,fixed}-home`).
- Installed `.so` changed before measuring: main
  `127916578 B @ 09:32:16` → `127926050 B @ 09:56:04`; pristine baseline
  `127920674 B @ 10:00:43`; seg-80 fixed `127942178 B @ 10:10:06`.
- Only targeted tests were run; no full-suite daytime sweep.
- `sci` source for out-of-tree builds: `SCI_ROOT=/media/vdb/sci`; host `sa` at
  `/media/vdb/sa_all/sci/zig-out/bin/sa`.

## 8. Files changed

- `src/codegen.zig` — clone-specific full-copy gate (SA-text path).
- `src/sab_codegen.zig` — same gate (SAB path).
- `tests/test_unit_def_vec_clone_scalar_struct.sla` — new regression corpus.
- `RESULT-SEG81.md` — this report.
