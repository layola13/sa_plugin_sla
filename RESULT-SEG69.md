# RESULT-SEG69.md — DEF-SLA-DEREF-STRUCT-ASSIGN-GARBAGE (CLAIMS lxxxvii)

**Date:** 2026-12-05. **Branch:** `cb-69-deref-assign` (base `5223f959`).
**Verdict:** defect is in the **plugin**, not in sci. Fixed in the plugin; no
sci / other-tree source was modified. No benches or full test suites run.

## 1. Root cause

`src/codegen.zig`, `genStmt` → `.assign_stmt` → `.deref_expr` arm (the SA-text
backend used by `sla build-exe`) emitted a single primitive store for every
pointee type:

```
store p+0, v as ptr      (pointee type Pair; abiTypeString = "ptr")
```

A whole-struct / whole-array value is held **by address** (`v` is the source
aggregate's home pointer), and `abiTypeSize` is 8 for every aggregate. The
store therefore wrote the source **pointer** into the target: `slot.a` read
back the address low word, `slot.b` stayed 0, rc=0.

The SAB-direct backend (`src/sab_codegen.zig`, `genAssign`) had the same hole
for struct pointees: `storagePrimType` maps a struct to `.ptr`, so its plain
`emitStore` also wrote the record pointer. That backend already had a
byte-copy arm for **array** pointees (`storeArrayValueIntoStructField`), which
is why x2 passed on SAB while x1/x3 failed.

Reference: Rust `sla` commit `084709d` fixed the same defect in
`crates/sla-codegen-text/src/stmt.rs` by routing whole-aggregate deref
assignment through `@sa_mem_copy` with the real layout size, while scalars,
String/Vec handles and enums keep the store (their handle word *is* the value).

Generated SA for `x1`, before → after (same probe, this branch's binaries):

```
 BEFORE                                  AFTER
 11:@sla__set(&p: ptr, ^v: ptr) -> i32:   12:@sla__set(&p: ptr, ^v: ptr) -> i32:
 12-L_ENTRY:                             13-L_ENTRY:
 13-    v__agg_home = stack_alloc 8       14-    v__agg_home = stack_alloc 8
 14-    store v__agg_home+0, v as ptr     15-    store v__agg_home+0, v as ptr
 15-    store p+0, v as ptr               16-    call @sa_mem_copy(&p, &v, 8)
```

## 2. Change

- `src/codegen.zig` (SA-text deref-assign arm): compute the real layout size —
  `structSize(decl)` via `structDeclForType` for struct pointees,
  `lowering_rules.inlineArraySize(arr)` for array pointees — and emit
  `call @sa_mem_copy(&target, &value, size)`. All other pointee types keep the
  original `store ... as <abi type>`; the existing overwritten-place drop,
  target lifecycle releases and `finishStoredValueAfterSlotStore` are unchanged.
- `src/sab_codegen.zig` (`genAssign` deref arm): added the struct twin of the
  existing array copy arm — `@sa_mem_copy(&target, &value, structSize(decl))`
  with the copied-source release semantics — so SAB-direct compiles the same
  source correctly. Scalar/String/Vec/enum stores are untouched.
- `tests/test_unit_def_deref_assign_aggregate.sla`: new regression corpus in
  the established `@test` + `panic(code)` style: 8-byte struct, 12-byte struct
  (guards copy size), whole `[i32; 3]` array, plus a scalar control that pins
  the unchanged handle-store path.

## 3. Reproduce → fix → same minim set passing

The corpus script's `ZIGSLA` points at a *different* tree
(`/home/ctyun/sa_all/sa_plugin_sla`, HEAD `22a288d3`). To judge **this** branch,
I built its `zig-out/bin/sla` and ran a `/tmp` copy of `run-minim.sh` with only
`ZIGSLA`, `PV`, `LOG` and `LAYERING` redirected to writable `/tmp` copies of
the corpus (the corpus dirs are root-owned; `build-exe` writes a sibling `.sa`,
which was denied there). Corpus source files and all other trees were not
touched. The "before" binary was built from pristine `HEAD` source in
`/tmp/seg69-basetree`; the "after" binary is this branch's build.

**Before (pristine HEAD binary)** — `/tmp/seg69-minim/MINIM-before.log`:

```
zig x1_nbr_struct rc=0 out=[a=474030800 b=0|] want=[a=1 b=2|]
zig x1_nbr_struct VERDICT: MISMATCH
zig x2_arr_deref rc=0 out=[a=741270192 b=0 c=0|] want=[a=1 b=2 c=3|]
zig x2_arr_deref VERDICT: MISMATCH
zig x3_triple rc=0 out=[a=489935568 b=0 c=0|] want=[a=1 b=2 c=3|]
zig x3_triple VERDICT: MISMATCH
```

(addresses vary per run; rc=0 in all three — the reported garbage-with-rc=0
signature). Rust-chain verdicts all PASS in the same run; `s09-minim fail=0`
because the script counts Rust-chain failures only.

**After (fixed binary)** — `/tmp/seg69-minim/MINIM-after-final.log`:

```
zig x1_nbr_struct rc=0 out=[a=1 b=2|] want=[a=1 b=2|]
zig x1_nbr_struct VERDICT: PASS
zig x2_arr_deref rc=0 out=[a=1 b=2 c=3|] want=[a=1 b=2 c=3|]
zig x2_arr_deref VERDICT: PASS
zig x3_triple rc=0 out=[a=1 b=2 c=3|] want=[a=1 b=2 c=3|]
zig x3_triple VERDICT: PASS
...
s09-minim fail=0
```

All Part A samples and the Rust-chain Part B verdicts remain PASS; `zig
l1_s09_minim` remains PASS. The minim set was run with the final binary (after
both the text and SAB edits).

## 4. Regression test: fails before, passes after

```
# pristine HEAD binary
$ sla test tests/test_unit_def_deref_assign_aggregate.sla --no-cache
[FAIL] lxxxvii 12-byte struct deref assign copies all fields
[FAIL] lxxxvii whole-array deref assign copies every element
[FAIL] lxxxvii struct deref assign copies both fields
[PASS] lxxxvii scalar deref assign still stores the value
test result: FAILED. 1 passed; 3 failed  (panic 36701/36703/36706)

# fixed binary — SA text backend
test result: ok. 4 passed; 0 failed; 0 skipped

# fixed binary — SAB backend (--test-backend sab)
# pristine: 2 passed; 2 failed (struct cases only; array already passed)
test result: ok. 4 passed; 0 failed; 0 skipped
```

`tests/test_unit_def_deref_borrow_write.sla` (existing corpus) was also run as
a spot check: it has the same **pre-existing** `e1 deref as rvalue copy read`
double-free failure (signal 6) before and after this change (18 passed / 1
failed both times). No new failure.

## 5. f1 / f2 — separate defect, not fixed here

The brief grouped f1/f2 with x1/x2/x3, but the evidence shows f1/f2 are a
different defect: DEF-SLA-FORMAT-RAW-PTR (CLAIMS lxxxix, Rust `sla` commit
`730a87e`, "print/format raw_ptr string bindings by content"), in format-argument
lowering — not dereference assignment. They print identical garbage on the
Zig chain **before and after** this fix:

```
before: zig f1_format_raw_ident rc=0 out=[a1 2b |a1 2b 20 77 6f 72 6c 64 |] want=[hi|hi world|]
after:  zig f1_format_raw_ident rc=0 out=[a1 2b |a1 2b 20 77 6f 72 6c 64 |] want=[hi|hi world|]
before: zig f2_format_raw_mixed rc=0 out=[hi a1 2b , n=3!|] want=[hi hi, n=3!|]
after:  zig f2_format_raw_mixed rc=0 out=[hi a1 2b , n=3!|] want=[hi hi, n=3!|]
```

(`a1 2b` = raw output bytes `0xa1 0x2b`, from `xxd` of the log lines.) The Rust
chain passes both in the same runs. Fixing them needs an unrelated change in
the format/raw-ptr arg path; no workaround was added for them under this
defect. They remain registered separately for CB.
