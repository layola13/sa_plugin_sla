# RESULT-SEG74.md — DEF-STRING-STR-CONTRACT (xcii), Zig SLA plugin side

**Branch:** `cb-74-view-coerce` (base `5223f959`), worktree
`/media/vdb/cb-seg74-work`. No merge, no push, no other tree touched.

**Verdict:** the gap is in the **plugin** — specifically the checker's
call-arg/let value-flow matching plus the SA-text codegen's arg/let
lowering. It is **not** in `sla_std` or `sci`: the `Str` struct
(`sla_std/str.sla`) and the `STR_PTR`/`STR_LEN` macros (`sci/sa_std`)
already implement the zero-copy view, and all Rust-emitted S05 `.sla`
shapes compile and run unchanged before and after this fix. No
`sla_std`/`sci` file was modified, and no minim probe was needed to
exclude them beyond the end-to-end cross-check in §2.

**Layering (settled, not re-decided):** ruling Jev `A_view_coerce` 0.97 —
call-site String→Str **zero-copy ptr+len view**; both chains apply the
same rule against the same corpus. The Rust side is S05 / commit
`cb8b72a` in `/media/vdb/sa_all/sarust`. This change is the Zig-chain
twin. Text backend only; SAB paths were not touched (sealed).

## 1. Layer changed

| File | Change |
|---|---|
| `src/type_checker.zig` | New `str_view_coerce_args` node set (390, 497, 3425); `canStringToStrView` gate (5220); record coercions in `plainCallArgMatches` (5242) and in the Str-annotated `let` check (8522); skip the false "move into callee" consumption for coerced args (5162) so the source String still drops at scope exit. |
| `src/codegen.zig` (SA-text) | `genStringToStrViewCallArg` (5911): builds `alloc 16` + `store +0/+8` from the String's slice ptr/len, move-passes the view (`^view`) and defers the source buffer's release until **after** the call (a view of a format result freed before the call prints garbage). Hooked into call-arg lowering (15423) and into let lowering (17344). |
| `tests/test_unit_str_view_coerce.sla` | New regression corpus (8 test blocks), §4. |

`src/sab_codegen.zig` and every SAB path are untouched. The checker is
shared by both backends: it now records the coercion, but only the text
codegen consumes the record. SAB stays sealed and still rejects these
new native shapes loudly (`StackEscape 1025` instead of the old
`TypeMismatch`); no previously working SAB shape changed (§5).

## 2. Before / after corpus results

Corpus source: the Rust S05 e2e shapes from commit `cb8b72a`
(`tests/e2e/s05_*.rsa`) and their generated `.sla` in
`/media/vdb/rust2asm-work/s05-view-coercion/minim/`. Two forms were run.

### 2a. Rust-emitted `.sla` (explicit `Str { ptr: STR_PTR(v), len: STR_LEN(v) }`) — already correct on Zig

These compile and run **before and after** with identical output; no
change was needed and none was made. Command form:
`SA_PLUGIN_DEV=1 sa build-exe <file>.sla -o <file>.bin` then execute
(host verb; the deprecated `sa sla build-exe` form was found to use a
different/stale plugin and was not used for scoring).

| shape | Zig before | Zig after (rc / stdout) |
|---|---|---|
| s05a_fmt_bound | PASS | 0 / `hi\|r=0\|` |
| s05b_fmt_direct | PASS | 0 / `hi\|r=0\|` |
| s05c_lit_direct | PASS | 0 / `hi\|r=0\|` |
| s05d_lit_bound | PASS | 0 / `hi\|r=0\|` |
| s05e_str_annot | PASS | 0 / `hi\|r=0\|` |
| s05g_annot_lit | PASS | 0 / `hi\|r=0\|` |
| s05h_ret_string | PASS | 0 / `hi\|r=0\|` |
| s05i_view_late_use | PASS | 0 / `aaaa…(30)\|hi\|r=0\|` |

These are the shapes that "already coerce correctly on the Zig side":
the ptr+len view was already emitted by the Rust frontend and the Zig
parser/checker/codegen accepted it. The prior S05 report's note that the
Zig parser rejected `Str { … }` no longer holds on this tree.

### 2b. Native SLA shapes (raw String → Str at the call/let site) — the remaining gap

Hand-written SLA mirroring the same shapes, with the view left to the
compiler (`greet(m)` where `m` is a String, not `greet(Str { … })`).
Scored with `sa build-exe` + execution, not check-only.

| shape | before (pristine HEAD binary) | after (this branch) |
|---|---|---|
| fmt_bound `let m = format("hi"); greet(m)` | `TypeMismatch: checkExpr failed at call greet` | 0 / `hi\|r=0\|` |
| fmt_direct `greet(format("hi"))` | same `TypeMismatch` | 0 / `hi\|r=0\|` |
| lit_direct `greet("hi")` | same `TypeMismatch` | 0 / `hi\|r=0\|` |
| lit_bound `let s = "hi"; greet(s)` | same `TypeMismatch` | 0 / `hi\|r=0\|` |
| str_annot `let s: String = format("hi"); greet(s)` | same `TypeMismatch` | 0 / `hi\|r=0\|` |
| annot_lit `let s: Str = "hi"` | `TypeMismatch in let s: declared tag=user_defined, val tag=primitive` | 0 / `hi\|r=0\|` |
| ret_string `fn make() -> String { return format("hi"); } greet(make())` | `TypeMismatch` at the call | 0 / `hi\|r=0\|` |
| view_late_use (annotated source + second `format!`) | `TypeMismatch` | 0 / `aaa…(30)\|hi\|r=0\|` |
| ref_string `greet(&m)` (&String deref shape) | loud reject (`capability argument to plain parameter`) | **unchanged loud reject** |

`&String` → Str is intentionally not coerced, matching the Rust S05
decision that it is M4-gated; it is a control, not part of the fix.

## 3. Why the gap is in the plugin

* The checker had no String→Str case: `plainCallArgMatches` only had a
  string-literal→`String` rule, and the `let` path used strict
  `valueAssignableTo`. Both produced the loud `TypeMismatch` in §2b.
* The view construction itself needs no new surface: the existing
  `genStringLikePathRegs` resolves a String handle / literal / raw_ptr
  binding to its slice record, and a 16-byte `{ptr:u64,len:u64}` record
  is exactly the callee's `Str` ABI (verified against the generated SA
  of the Rust-emitted shapes).
* Two hazards fixed while wiring it in: (i) the owned buffer behind a
  direct `format!` result must be released **after** the call, not when
  the view is built, or the callee reads a freed buffer; (ii) a coerced
  argument is not a move, so the checker must not consume the source
  binding or the SA verifier reports `MemoryLeak` at function exit.

## 4. Regression test locations

`tests/test_unit_str_view_coerce.sla` — eight `@test` blocks at lines
30, 35, 39, 43, 48, 53, 58, 62, one per coercible shape in §2b, using
`str_len`/`str_byte_at` on the Str parameter to verify the view's
content and length.

* Before (pristine HEAD binary): compile-time `Type Check Error:
  checkExpr failed at call expect_hi with 3 args (error.TypeMismatch)` —
  rc=1, no test runs.
* After (this branch): `test result: ok. 8 passed; 0 failed; 0 skipped`.
* Command: `sla test tests/test_unit_str_view_coerce.sla --no-cache`
  (with `SLA_STD_DIR`, `SA_STD_DIR`, and `sa` on `PATH`).

## 5. No behaviour change for unrelated shapes

* A 74-file String/Str/format/call-heavy corpus subset (plus the known
  pre-existing failure controls `test_unit_def_deref_borrow_write.sla`
  and `test_unit_deep_add_chain.sla`) was run with a pristine HEAD
  binary and with this branch's binary, comparing the `[FAIL]` name set
  per file: **identical** (`/tmp/seg74/sub-base-final.txt` vs
  `/tmp/seg74/sub-fixed-final.txt`).
* `zig build test`: 423 pass / 2 fail on this branch; the same 2 fail on
  pristine HEAD (`sla sab backend lowers typed vec index directly`,
  `shared result generic inner types`). Both pre-existing, unrelated.
* SAB was not part of the task: the new native shape still fails there
  (now at `StackEscape` rather than `TypeMismatch`); no SAB source was
  edited. All previously working text-backend shapes are unchanged.

## 6. Reproduction notes / environment

* S05 corpus: `/media/vdb/sa_all/sarust`, `git show cb8b72a` — 9 `.rsa`
  e2e shapes plus generated `.sla` in
  `/media/vdb/rust2asm-work/s05-view-coercion/minim/`.
* Dev plugin: `SA_PLUGIN_DEV=1 sa plugin install --dev .` from this tree;
  all `sa sla` invocations used `SA_PLUGIN_DEV=1`.
* Imports need `SLA_STD_DIR=/media/vdb/cb-seg74-work/sla_std` and
  `SA_STD_DIR=/media/vdb/sa_all/sci/sa_std`.
* Build: `zig build` with Zig 0.17.1; `sa` is
  `/media/vdb/sa_all/sci/zig-out/bin/sa`.
