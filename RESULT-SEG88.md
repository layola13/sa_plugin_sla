# RESULT-SEG88.md — DEF-SLA-STRVIEW-FORMAT-LEN (cx)

**Branch:** `cb-88-strview-format-len` (base `4ab3eda9`, master). One commit,
no merge, no push. Worktree `/media/vdb/cb-seg88-work` only.
**Layer:** the Zig SLA plugin, SA-text imported-macro lowering. No `sci` /
`sa_std` / `sla_std` file was changed; the fix is in the compiler that
consumes the `str_view_of` output, not in the emitter that produces it.

## 1. Mechanism (pinned by probes; starting evidence not re-litigated)

`sarust::lower::str_view_of` (`git show cb8b72a:rust2asm/src/lower.rs:1698`)
emits the canonical view text

```text
Str { ptr: STR_PTR({arg}) as u64, len: STR_LEN({arg}) }
```

for Str parameters, struct fields and return slots (S05/S06). A
parameterised `format!` returns an **owned buffer handle** (SA-text
`FORMAT_BEGIN 28`), not a slice. `STR_LEN` is `SLICE_GET_LEN` and
`STR_PTR` is `SLICE_GET_PTR` (`sa_std/string/string/string.sa:13,21`):
applied to a buffer handle they read the buffer record's raw slot and
capacity — 28 for `"x=42"` — instead of the data pointer and string
length 4. The view therefore carries a wrong length and prints a NUL
tail.

Evidence pack reproduction on pristine `4ab3eda9`
(`/tmp/seg88-run`, `p3-strlen.sla`):

```text
len0=28
t0=[x=42]
x=42^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@!
len1=28
t1=[y=7]
y=7^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@^@!
len2=1
```

`println("{}", t0)` is correct because the print path resolves the
buffer first (`emit_print_string_value` → `STRING_BUF_AS_STR`), which is
the same nesting the desugar batch added translator-side for `print!`.
The SLA-side view was not resolved.

Why the plugin is the right layer: the *native* String→Str coercion
already does the right thing — `genStringLikePathRegs`
(`src/codegen.zig:5933`) emits `STRING_BUF_AS_STR` for every
`isFormatStringType` operand, and `genStringToStrViewCallArg`
(`:5981`) / the let-site twin (`:17433`) use it. But an **explicit**
`Str { … }` struct literal coming from `str_view_of` bypasses the
coercion record and is lowered by the generic struct-literal path, so
the two `STR_*` macro calls go straight to `EXPAND`:

```text
tmp_50 = alloc 16
EXPAND STR_PTR tmp_51, m        <-- reads buffer record, not data
store tmp_50+0, tmp_51 as u64
EXPAND STR_LEN tmp_53, m        <-- reads capacity 28, not length 4
store tmp_50+8, tmp_53 as u64
```

The native form, by contrast, emits `EXPAND STRING_BUF_AS_STR tmp, m`
before reading `Slice_ptr` / `Slice_len`, and prints `len=4 / x=42`.

## 2. Which view helpers shared the shape

SLA-layer code paths audited:

| Path | Reads a String view by | Before | After |
|---|---|---|---|
| `genStringToStrViewCallArg` / let-site coercion (`codegen.zig:5981`, `:17433`) | `genStringLikePathRegs`, already wraps with `STRING_BUF_AS_STR` | correct | unchanged |
| `println("{}", s)` / `emit_print_string_value` | `STRING_BUF_AS_STR` | correct | unchanged |
| `String.len` field access (`codegen.zig:22648`) | `STRING_BUF_AS_STR` + `STRING_LEN` | correct | unchanged |
| `emitFormatPushStringLike` (`codegen.zig:5888`) | `STRING_BUF_AS_STR` + `FORMAT_PUSH_SLICE` | correct | unchanged |
| `.as_ptr()` / `.as_bytes()` on String (`codegen.zig:25163+`) | `STRING_BUF_AS_PTR` / `STRING_BUF_AS_BYTES` | correct | unchanged |
| **explicit `Str { ptr: STR_PTR(v), len: STR_LEN(v) }` (`str_view_of`)** | raw `EXPAND STR_PTR` / `STR_LEN` on the buffer handle | **wrong length** | fixed |
| **direct `STR_LEN(v)` / `STR_PTR(v)` on a String (`p3-strlen`)** | same raw macros | **wrong length** | fixed |

The `sa_std` aliases that expand to `SLICE_GET_PTR` / `SLICE_GET_LEN` /
`SLICE_AS_PTR_RANGE` all share the shape and are all now gated:
`STR_PTR`, `STR_LEN`, `STRING_PTR`, `STRING_LEN`, `STR_AS_PTR`,
`STR_AS_MUT_PTR`, `STRING_AS_PTR`, `STRING_AS_MUT_PTR`,
`STR_AS_PTR_RANGE`, `STR_AS_MUT_PTR_RANGE`, `STRING_AS_PTR_RANGE`,
`STRING_AS_MUT_PTR_RANGE`.
`STRING_BUF_AS_STR` itself (`VEC_AS_SLICE`) is the resolver, not a
victim. The `*_AS_STR` / `*_AS_BYTES` helpers are already buffer-aware.

All three S06 `str_view_of` slots fail before and pass after:
Str call argument, struct field, and return slot. The regression corpus
covers each plus the direct `STR_LEN` root cause.

## 3. Fix

`src/codegen.zig` (+69 lines):

- `isStringSliceViewMacro` (`:16493`) — names the 12 header-reading
  view macros.
- `isExplicitStringBufView` (`:16512`) — detects an operand already
  wrapped with `STRING_BUF_AS_STR` / `STRING_BUF_AS_MUT_STR` /
  `STRING_BUF_AS_REF_STR` / `STRING_BUF_AS_MUT_REF_STR` /
  `STRING_BUF_DEREF_STR`, so the plugin never builds a view of a view.
- `genImportedMacroCall` (`:16633`–`:16649`): before emitting the
  `EXPAND`, when the macro is one of the 12 and the last argument's
  resolved type is `String` (`isFormatStringType`), emit
  `EXPAND STRING_BUF_AS_STR <view>, <arg>` and pass `<view>` to the
  macro. The borrowed view cell is retired after the expansion
  (`:16690`); the underlying String buffer keeps its own release
  point.

**Generality and the narrow gate.** The gate is the operand's *type*
(`String`), not the `format!` call site — the same gate the native
coercion has used all along. No call site is special-cased. The gate is
deliberately narrow for a proven reason: `STRING_BUF_AS_STR` on a true
string literal over-reads its header and panics (`p3-bufasstr2.sla`,
documented in the evidence pack), so literals and slice-backed values
must keep the direct form. Buffer-backed Strings from **any** source
(parameterised `format!`, `str_concat`, a String field/parameter/
return) are resolved. A fully un-gated "wrap every `STR_PTR`/`STR_LEN`"
form was therefore rejected from code: the String-type test is the
narrowest correct form, and it is the same test the already-verified
native view path uses.

## 4. Before / after minim output

`tests/test_unit_def_sla_strview_format_len.sla` (new corpus regression,
five `@test` blocks).

Before, pristine `4ab3eda9` dev plugin (`/tmp/seg88-run/regress-base.log`):

```text
[FAIL] seg88 str_view_of at return slot reads buffer-backed String length
[FAIL] seg88 str_view_of at struct field reads buffer-backed String length
[PASS] seg88 no-param format! view stays correct
[FAIL] seg88 str_view_of at Str call arg reads buffer-backed String length
[FAIL] seg88 direct STR_LEN on a buffer-backed String reports string length
test result: FAILED. 1 passed; 4 failed; 0 skipped
```

After, fixed plugin (`/tmp/seg88-run/regress-fixed.log`):

```text
[PASS] seg88 str_view_of at return slot reads buffer-backed String length
[PASS] seg88 str_view_of at struct field reads buffer-backed String length
[PASS] seg88 no-param format! view stays correct
[PASS] seg88 str_view_of at Str call arg reads buffer-backed String length
[PASS] seg88 direct STR_LEN on a buffer-backed String reports string length
test result: ok. 5 passed; 0 failed; 0 skipped
```

Standalone minims (built with `sa build-exe … --no-incremental` and
executed):

| minim | before | after |
|---|---|---|
| `minim_explicit.sla` (Str call arg) | `len=28` / `x=42` + 24 NULs | `len=4` / `x=42` |
| `minim_field.sla` (struct field) | `len=28` / NUL tail | `len=4` / `x=42` |
| `minim_return.sla` (return slot) | `len=28` / NUL tail | `len=4` / `x=42` |
| `p3-strlen.sla` (root cause) | `len0=28`, `len1=28`, NUL tails | `len0=4`, `len1=3`, exact output |
| alias probe | `STR_LEN/STRING_LEN = 28`, record ptr | `= 4`, data ptr |

Note: `p3-bufasstr.sla` and `p3-bufasstr2.sla` do not build on this
tree's base either (bare `CodegenError`, confirmed with a pristine
`4ab3eda9` build in `/tmp/seg88-pristine`), so they are evidence for
the mechanism, not scored minims. The minim above reproduces the same
shape with current-tree syntax.

## 5. Name-set evidence (names, not counts)

All surfaces run twice with cold caches, pristine `4ab3eda9` plugin
(`/tmp/seg88-base-home`) vs fixed plugin (`/tmp/seg88-home`).

**S05/S06 verified surface** — 23 generated `.sla` corpus samples
(9 S05 + 14 S06, `/tmp/seg88-sweep`). `/tmp/seg88-run/sweep-{base,fixed}.txt`:

- 21 PASS in both; the two `BUILDFAIL` names are identical in both:
  `s06h_ext_fmt`, `s06i_ext_lit` (external-package workspace setup in
  the standalone sweep, pre-existing).
- `diff <(sort base) <(sort fixed)` empty.
- stdout byte-identical for all 21 passing samples (`cmp`), i.e. no
  output drift on verified ground.

**Plugin unit-test corpus (SLA side)** — 15 str/view/format tests
(`/tmp/seg88-run/unit-{base,fixed}.txt`): 13 PASS in both; the two
`FAIL` names are identical in both: `test_unit_def_deref_borrow_write`,
`test_unit_deep_add_chain` (pre-existing controls). Failure-name diff
empty.

**Plugin unit tests (`zig build test`)** — `/tmp/seg88-run/zigtest-{base,fixed}.log`:

```text
424 pass, 2 fail (426 total)                    [both]
error: 'plugin_tests.test.sla sab backend lowers typed vec index directly' failed:
error: 'lowering_rules.test.shared result generic inner types' failed:
```

Sorted failure-name set before == after; both failures pre-existing and
unrelated. No new failure and no masked failure.

## 6. Cache and reinstall discipline

Cleared before each build/verification: `.sla-cache`,
`~/.cache/sa/frontend`, `.zig-cache` + `zig-out`, per-test `.sa_cache`
(`tests/.sa_cache`, sweep/minim dirs, demo `.sa_cache`). Every
compile/test used `SLA_NO_FRESHNESS_CACHE=1` plus `--no-cache` / host
`--no-incremental`. Builds used `SCI_ROOT=/media/vdb/sci`; host `sa` is
`/media/vdb/sa_all/sci/zig-out/bin/sa`; imports use
`SLA_STD_DIR=<tree>/sla_std`, `SA_STD_DIR=/media/vdb/sa_all/sci/sa_std`;
all `sa sla` calls used `SA_PLUGIN_DEV=1`.

Plugin rebuilt and reinstalled before each pass-after claim. Installed
artifact double-confirmed against the build output:

- pristine: `2e18d4e491f6…` (127,976,248 B)
- fixed: `1211bfaa232e…` (128,058,189 B)
- `sha256sum zig-out/lib/libsla.so` == `sha256sum
  /tmp/seg88-home/installed/sla/current/libsla.so` (identical hash).

## 7. Branch head

Branch `cb-88-strview-format-len`, based on `4ab3eda9`. Fix commit:
`f459035bfdff992b88857891238fc1a6a3146fe0`
(`fix(strview): resolve buffer-backed String length in ptr/len view
macros (DEF-SLA-STRVIEW-FORMAT-LEN)`), containing `src/codegen.zig` and
`tests/test_unit_def_sla_strview_format_len.sla`. This report is the
tip commit on the same branch. No merge, no push; no other tree touched.
