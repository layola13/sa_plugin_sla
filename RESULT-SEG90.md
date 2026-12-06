# RESULT-SEG90.md — (cxiii) DEF-GSA-PARSE104-INVALID-FREE and (cxv) DEF-GSA-PARSE138-INVALID-FREE

**Branch:** `cb-90-parse104-138` (base `518f7b18`). One fix commit + one regression corpus test + this report. No push, no merge.
**Verdict:** Both cases are the **same defect**, and the fault layer is **(b) the SLA compiler in this repo** — specifically SA-text codegen's move bookkeeping for a stack-home aggregate source of a slot assignment. Fixed locally; fail-before / pass-after proven.

---

## Step 1 — Build and reproduction record

### Environment

| Item | Value |
|---|---|
| Tree | `/media/vdb/cb-seg90-work`, HEAD `518f7b18` at entry |
| host `sa` | `/media/vdb/sa_all/sci/zig-out/bin/sa` (host sci/sa outside this repo) |
| zig | `0.17.1` at `/home/ctyun/.local/bin/zig` |
| inputs | `minim_parse104_single.gsa` 56,005 lines, sha256 `e68266f7ae77cb45d0af9e47025513d7e48a81532aadd448cec17a3b02141dde`; `minim_parse138_single.gsa` 59,196 lines, sha256 `57d6300b67063459b5e866978745178bcf80923a874f8ce6c2674dee8db3bde9` (both verified on delivery) |
| pattern / flags | parse_104: `ab|cd`, `lit_63`, flags `204` (`0xcc`); parse_138: `(?:x|(?:xa))`, `lit_97`, flags `204` |

### Cold build / install / cache discipline

- `rm -rf .zig-cache zig-out` then `env -u SA_PLUGIN_DEV zig build`: rc=0; product `zig-out/lib/libsla.so` 128,054,093 B, sha256 `24991ea…a2ac2e`.
- `HOME=/tmp/seg90-plhome SA_PLUGIN_DEV=1 sa plugin install --dev .`: rc=0; installed `…/installed/sla/current/libsla.so` 128,054,093 B, mtime `2026-12-06 17:49:18 +0800`.
- Double confirm: `cmp` against the same-round build product identical, sizes and sha256 identical (previous installed artifact was 127,837,965 B — the plugin demonstrably changed).
- Cleared before verification: tree `.sla-cache`, tree `.sa_cache`/`tests/.sa_cache`, all `demos/**/.sa_cache`, `~/.cache/sa/frontend` in both the isolated and normal HOME, `.zig-cache`/`zig-out` (after install), `SLA_NO_FRESHNESS_CACHE=1` on every compile/test invocation.

### Reproduction (fresh plugin, `518f7b18` source)

| Case | `sa sla check` | `sa sla build` | `sa sla build-exe` | run |
|---|---|---|---|---|
| parse_104 | rc=0 | rc=0 | rc=0 | **rc=134**, stdout `RUN parse_104`, stderr `free(): invalid pointer` |
| parse_138 | rc=0 | — | rc=0 | **rc=134**, stdout `RUN parse_138`, stderr `free(): invalid pointer` |

Both cases reproduce. The delivery's other flavour — parse_104 **rc=139 SIGSEGV** with plugin `cfe9c87a` — is the same site with a different allocator abort flavour; it was also observed here when an `LD_PRELOAD` allocation interposer changed heap layout (rc=139, no stderr, identical backtrace frames). Recorded flavours: 134 `free(): invalid pointer` (native, both cases) and 139 SIGSEGV (interposed / older plugin, parse_104).

---

## Step 2 — Characterisation

### Evidence trail (concrete)

1. **Which free is bad.** `gdb` on `parse104`: abort in `__libc_free(mem=0x25e949b)`; frame #1 is the `@sa_mem_free` wrapper at `0x15a161b`, frame #2 `0x208bf3d`. Disassembly of `0x208bf30` shows exactly two frees: `mov (%rdi),%rdi; call free` then `call free` on the original pointer — i.e. `@sa_vec_free` (`sa_std/alloc/vec.sa:1428`: `inner_ptr = take vec+Vec_ptr; free(inner_ptr); free(vec)`). `0x25e949b` is not a malloc base: an `LD_PRELOAD` malloc/free interposer logged `BADFREE ptr=0x2479ad7e` (layout-shifted) with no matching allocation.
2. **It is a double free of a Vec header.** A hardware watchpoint on the freed header (`*(unsigned long*)0x25eb200`) fired at `_int_free → tcache_put(chunk=0x25eb1f0)` from the destructor call at `0x11eb4c6`: the first free zeroed the chunk and wrote a tcache pointer into its first word. The later destructor at `0x11eb5ca` re-reads that word as the Vec's `Vec_ptr` and frees it → `free(): invalid pointer`.
3. **Why there are two drops.** Instrumented the emitted `.sa` with a print before each `EXPAND VEC_FREE` (2,458 markers). Last marker before the abort: `V541968`, i.e. `parse104.sa:541968`, in the tail cleanup of `__go_regexp_syntax_factor_round2` (`!has_first / !i / !p / EXPAND VEC_FREE sub / return out`). The same instrumentation on parse138 gives `V542007` (`parse138.sa:542007`) in the same function. Both abort inside the identical `first`/`ifirst` transfer sequence:

   `parse104.sa:547066-547100` (parse138: `541912-541926`, byte-identical shape):

   ```
   tmp_168946 = load p+0 as ptr
   ...
   !tmp_168945
   tmp_168946 = load p+0 as ptr          # parser pointer, used by p.stack = truncate(...)
   tmp_168948 = load tmp_168947+8 as ptr
   EXPAND VEC_CLONE tmp_168949, tmp_168948, 8
   tmp_168957 = call @sla____go_regexp_syntax_truncate_regexp(^tmp_168949, tmp_168956)
   tmp_168958 = load tmp_168946+8 as ptr
   EXPAND VEC_FREE tmp_168958
   store tmp_168946+8, tmp_168957 as ptr
   !tmp_168946
   ```

   and, in `factor_round2` (the actual drop site), `parse104.sa:547066` / `parse138.sa:541912`:

   ```
   tmp_167188 = load ifirst+0 as ptr      # heap record read out of ifirst's stack home
   tmp_167189 = load first+0 as ptr
   !tmp_167189                            # drop OLD first (correct)
   store first+0, tmp_167188 as ptr       # transfer ifirst into first
   ^tmp_167188                            # forget only the loaded TEMP
   ...
   !has_ifirst
   tmp_167192 = load ifirst+0 as ptr      # SAME pointer
   tmp_167193 = load tmp_167192+24 as ptr # sub Vec
   ... deep-drop elements ...
   EXPAND VEC_FREE tmp_167208             # frees sub header again  <-- bad free
   tmp_167219 = load tmp_167207+32 as ptr
   EXPAND VEC_FREE tmp_167219
   tmp_167220 = load tmp_167207+64 as ptr
   EXPAND VEC_FREE tmp_167220
   tmp_167221 = add tmp_167207, 0
   call @sa_mem_free(^tmp_167221)         # frees the record box again
   ```

   The source SLA is `minim_parse104_single.gsa:15979-16027` (`factor_round2`), where `ifirst = f` (from a tuple destructure inside `if i < len(sub)`) makes `ifirst` a stack-home binding, and `first = ifirst` is the move. The inner `continue` forces a loop-backedge cleanup, which is emitted on the merge path after the transfer.

4. **ASAN/valgrind:** valgrind is not installed in this image; the host `sa build-exe -g` path fails with an unrelated `InvalidOperand` for these generated `.sa` files, so no symbolised ASAN build was possible. The interposer + gdb watchpoint above provide the equivalent allocation-provenance evidence.

### Minimal repro at the responsible layer

`/tmp/seg90-run/minim_move_drop2.sla` (no gosla, no regexp, no sa_std regexp): a 3-field struct with two `Vec`s, a `let (f, ok) = mkpair(i)` tuple destructure that makes `ifirst` a stack home, an inner `continue`, and `first = ifirst`. Emitted SA on base contains the exact `store first+0, tmp_49 / ^tmp_49 / … / tmp_55 = load ifirst+0 / EXPAND VEC_FREE … / @sa_mem_free` double drop; with the fix the second drop is absent. `sa sla test … --test-backend sa` on base: `terminated by signal 11`; with the fix: `ok. 1 passed`.

### Layer verdicts

| Case | Pattern/flags | Minimal trigger sequence | Layer |
|---|---|---|---|
| (cxiii) parse_104 | `ab|cd`, 204 | `parser_swap_vertical_bar` true → `p.stack = truncate_regexp(p.stack, len-1)` → `parser_alternate` → `parser_collapse` → `parser_factor` → `factor_round2` loop with `first = ifirst` and an inner `continue` | **(b) SLA compiler (SA-text codegen, this repo)** |
| (cxv) parse_138 | `(?:x|(?:xa))`, 204 | same alternation path; identical `factor_round2` emission | **(b) same defect** |

Neither (a) nor (c): the generated source obeys the ownership contract (`first = ifirst` is a move of a non-Copy owned value), and no `sa_std` regexp routine is at fault — the alias-free, single-owner value is freed twice solely because codegen forgot the source binding. The alternation surface is incidental: `parser_factor` returns immediately when `len(sub) < 2` (`minim_parse104_single.gsa:15911`), so a non-alternation pattern never executes the offending loop body.

### Family relation to (c) / seg-80 / seg-81

**Different mechanism.** seg-80 was a *missing deep free* (drop plan classified `Vec<heap-boxed scalar struct>` as `.buffer`; element boxes leaked, 2,584 KB RSS). seg-81 was a *shallow clone* (`VEC_CLONE` copied 8-byte box pointers without materialising full records). Here the Vec element deep-drop machinery and the clone machinery both run correctly — the failure is *ownership bookkeeping at a move*: the source stack-home binding is not marked consumed when its value is loaded and stored into another slot, so a later cleanup frees the same record and its Vec fields a second time. The alternation shapes `a|b` and nested `(?:x|(?:xa))` are a common *surface* only because both reach `factor_round2`; the failure signature (invalid pointer / SIGSEGV rather than leak or wrong values) and the faulting code are distinct.

---

## Step 3 — Fix and regression proof

### Fix (localised, 15 lines, `src/codegen.zig`)

- `src/codegen.zig:17030-17041`: new `retireMovedHomeSource` helper — when `storedValueMovesIdentifier` identifies the moved source and it is a `stack_alloc_bindings` / `assigned_value_slots` binding, mark that binding consumed in addition to forgetting the loaded temp.
- `src/codegen.zig:17045` and `:17068`: call it in the two `emitForgetMovedValue(value_reg)` branches of `finishStoredValueAfterSlotStore`.

Effect: `first = ifirst` now retires `ifirst` itself; the loop-backedge `emitRelease(ifirst)` becomes a no-op, so the transferred record is released exactly once by `first`.

### Regression

`tests/test_unit_def_stackhome_move_drop.sla` — test name `seg90 stack-home move into slot is not double dropped`; 3-field struct with two Vecs, stack-home source, inner `continue`, final field assertions. It crashes on base and passes with the fix.

| Plugin | emitted SA at the transfer | `sa sla test … --no-cache` |
|---|---|---|
| pristine `518f7b18` | `store first+0, tmp / ^tmp / … / second deep-drop present` | `FAILED. 0 passed; 1 failed; 0 skipped`, `terminated by signal 11` |
| fixed tree | `store first+0, tmp / ^tmp / … / no second deep-drop` | `ok. 1 passed; 0 failed; 0 skipped` |

Full minim cases with the fixed plugin: `parse104-fixed` rc=0 (`RUN parse_104` / `DONE parse_104`), `parse138-fixed` rc=0 (`RUN parse_138` / `DONE parse_138`).

### Failure-name-set comparisons

- **Targeted move/drop/assign/cleanup scope, 25 files** (`/tmp/seg90-run/scope-{base,fixed}.txt`): base has three non-passing files — the new regression (`FAIL`), `test_unit_def_rosetta32_vec_literal_move` (`ERROR`, rc=134), `test_unit_tsconfig_buffer_cleanup` (5 named FAILs); fixed has the latter two unchanged and the new regression `PASS`. Sorted **failure name sets outside the intended change are identical** (the 5 `tsconfig` names plus the rosetta32 file). All other 22 files pass in both.
- **Canary `env -u SA_PLUGIN_DEV zig build test`**: both trees `424 pass, 2 fail (426 total)`; identical failure name sets: `plugin_tests.test.sla sab backend lowers typed vec index directly` and `lowering_rules.test.shared result generic inner types`.
- No test run exceeded 10 minutes (25-file scope per tree completed within the 600 s cap; canary per tree likewise). No full-suite daytime sweep.

### Build/install verification for the fixed tree

- Cold `rm -rf .zig-cache zig-out`, `env -u SA_PLUGIN_DEV zig build`: rc=0; product 128,063,842 B, sha256 `1cc1e8f9a690965387ad4a2c88fb76e22afc6174a3903914c946fe4c0968686f`.
- `HOME=/tmp/seg90-fix-home SA_PLUGIN_DEV=1 sa plugin install --dev .`: rc=0; installed `.so` 128,063,842 B, mtime `2026-12-06 19:01:07 +0800`; `cmp` identical and sha256 identical to the build product.
- Base A/B worktree: `/tmp/seg90-base` at `518f7b18` (with `/tmp/sci → /media/vdb/sci` symlink so the dev-install rebuild resolves the host sci sources), installed to `/tmp/seg90-base-home`; its `.so` also `cmp`-verified against its build product.
- All six cache surfaces cleared before every A/B run; `SLA_NO_FRESHNESS_CACHE=1` and `--no-cache` throughout.

### Files changed

- `src/codegen.zig` — fix.
- `tests/test_unit_def_stackhome_move_drop.sla` — regression corpus.
- `RESULT-SEG90.md` — this report.

Note: `zig fmt --check src/codegen.zig` is not clean on the base tree either (pre-existing whole-file formatting drift); running `zig fmt` would rewrite ~130 unrelated lines, so only the focused 15-line change was kept.
