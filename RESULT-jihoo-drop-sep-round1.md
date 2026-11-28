# RESULT-jihoo-drop-sep-round1.md — jihoo ③ drop insertion/trimming separation, round 1

**Date:** 2026-11-28. **Assignment:** Muse 19699 (14:12). **Tree:**
`/content/kit-work/sa_plugin_sla-drop3`, branch `jihoo-iii-drop-sep`,
HEAD 603232ac (plugin origin/master; the three 170 ② landings).
**Do NOT push.** Report to parent only.

## 0. Base discrepancy (found at start, must be stated)

The assignment says "base a new tree on 527cf25f". 527cf25f is a **sci**
commit, but the ③ drop-elaboration code lives in the **plugin**
(`sa_plugin_sla` codegen.zig) — a grep for the drop emitters in the
sci tree finds nothing. So: the new tree is a **plugin tree** based on
current plugin master (603232ac); the sci side (527cf25f, R3 scope fix)
is the **test toolchain** (`/content/kit-work/sci-opt-r3/zig-out/bin/sa`,
0.1.11-优化). No prior ③ code existed anywhere (no drop-sep branches
or commits in any plugin tree; the Muse 19278 prep was design/text only).

## 1. Net changed-file list (Muse 19287 rule)

| File | Change |
|---|---|
| `src/drop_sep.zig` | **New**, 526 lines. Drop record IR, Pass A (`buildRecords`), Pass B (`trim`), `MoveFacts` interface, `kindForPlan`, kill switch (`JIHOO_NO_ELAB`, provisional — Q1), debug report (`JIHOO_DROP_SEP_DEBUG`), 9 IR unit tests. |
| `src/codegen.zig` | **+182 / −17** (199-line diff). Import, `drop_sep_enabled` field + init wiring, `DropSepFactsCtx` adapter, `dropSepCanSkipRelease`, `dropSepFilterCleanups`, wiring at 13 scope-exit sites. |
| `DESIGN-DECISIONS-PENDING.md` | **New**, 6 interface points (Q1/Q2/Q3/Q5/Q6 + non-voting pendings). |
| `RESULT-jihoo-drop-sep-round1.md` | **New**, this file. |

Total: 2 code files changed (+1 new module), 2 docs added. No other file
touched. `sci-opt-r3`, `/content/sa_all/sci` and `lii-land` untouched.

## 2. Cross-impact statement (Muse 19287 rule)

**vs R3 (sci 527cf25f, unpushed):** none. This round touches only the
plugin; no sci file is modified, and the R3 scope fix is untouched.
The test toolchain is the R3 `sa` binary, which loads the plugin from
the isolated plhome — the R3 tree itself is never written to.

**vs the 170 ② landings (plugin 603232ac: DEF-LXVI, lxvi monomorphizer,
LXVIII HashMap keys):** none. The ③ change is additive: a new module +
a filter at cleanup-list sites that returns the list unchanged when the
kill switch is set. The suite comparison (§4) shows the same 2 baseline
failures, no new ones — the ② landings' behavior is preserved.

**vs Box drop / VEC_CLONE (f26a0d15, 3137d035):** none by construction.
Pass B's delete rule mirrors the fused emission's whole-local delete
(`emitRelease`'s consumed early-return); the per-field/per-element
sub-decisions (Box payload recursion, VEC_CLONE container-only) stay
inside `emitRelease`'s existing taint gates this round. The A/B .sa
diff (§5) proves the separated path emits byte-identical output to the
fused path.

**vs the fused elaborator:** the separated path is behavior-preserving
by construction (Pass B deletes only consumed + skippable locals, which
the fused path already no-ops on). The kill switch (`JIHOO_NO_ELAB=1`)
restores the fused path exactly (the filter returns the list unchanged).

## 3. What was built (design compliance)

- **Pass A** (`drop_sep.buildRecords`): one record per drop unit in a
  scope-exit cleanup list, unconditional, knowing nothing about moves.
  Ids 1-based per exit site. Kind from the DropPlan + clone fact
  (`kindForPlan`: clone → `container_only`; box_ptr → `box_shell`;
  deep_* → `deep`; else `shallow`).
- **Pass B** (`drop_sep.trim`): delete iff consumed on all paths to
  the exit (`consumed_bindings` at the site — an all-paths fact because
  branch-scoped cleanup restores the consumed state) AND skippable
  (no live special handle — `dropSepCanSkipRelease` checks the same
  maps `emitRelease`'s arms consult, plus the mutex-guard flush and the
  loop-body-local primitive retire). Clone coverage never deletes
  (design I3). Union taint is recorded, never used to delete; a kept
  taint-covered deep/Box record gets `needs_flag=true` (Q2/Q3/Q5
  upgrade marker). `flag_guarded` is in the vocabulary but not produced.
- **Wiring** (13 sites in `codegen.zig`, all through
  `dropSepFilterCleanups`): block-tail (A3), void epilogue (A1),
  branch-scoped list (A3, best-effort), fn-tail (A1), fn-tail-params
  (A1), stmt-exit (A3), break (A6), continue (A6), loop-body locals
  (A5), **return-path (A2)**, **post-loop (A4)**, **block-tail-value
  into/store (A3)**. The last four were found by the corpus debug
  audit (round 1 produced no records for cases 06/10/12/13/14).
  Direct `emitRelease` calls for temps/call-args are NOT scope
  exits and are untouched. `phi_cleanups` (if/match arm merges) emit
  `!pv` retires for phi temporaries, not owned-local drops — out of
  scope, documented in DESIGN-DECISIONS-PENDING.md.
- **Per-field records (A11) NOT done this round:** records are
  per-local; corpus 14's delete-`p.a`/keep-`p.b` is decided by the
  existing taint gates inside `emitRelease`. Lifting it into per-field
  records is the Q3/Q5 follow-up (see DESIGN-DECISIONS-PENDING.md).
- **Case 15 ((xlix) verbatim repro):** NOT invented; placeholder only.

## 4. Verification — plugin unit suite

| Run | Result |
|---|---|
| Baseline, 603232ac, `zig build test` | **395/397 pass, 2 fail** (fails: `plugin_tests.test.sla sab backend lowers typed vec index directly`; `lowering_rules.test.shared result generic inner types`) |
| After ③, `zig build test` | **404/406 pass, 2 fail** — the same 2 baseline failures, **0 new failures**; the 9 new `drop_sep` IR tests all pass |
| `drop_sep` IR tests only (`-Dtest-filter=drop_sep`) | **10/10 pass** — the 9 new `drop_sep` tests plus the pre-existing `plugin.test_0` the filter also picks up |

**Env note:** this tree has no `../sci` sibling directory, so `zig build test` must be run with `SA_STD_DIR=/content/sa_all/sci/sa_std` and `SCI_ROOT=/content/sa_all/sci` set explicitly; without them 15 tests fail with `@import SLA sources: error.FileNotFound` (false failures, not a regression).

## 5. Verification — corpus A/B .sa diff + runs

Plugin installed in the isolated plhome `plhome27-drop3`
(libsla.so sha256 `7fb183c66837459e9283c208069be00de48edda92da5ebe9e17c605a7ab12610`,
38,175,976 bytes, 2026-11-28 15:46; ReleaseFast). Test toolchain is the
R3 `sa` (sci-opt-r3, 527cf25f, 0.1.11-优化). `SA_PLUGIN_DEV=1` is
required at run time for `sa` to load a dev-installed plugin.

| Check | Result |
|---|---|
| A/B .sa diff (14 cases, separated vs `JIHOO_NO_ELAB=1` fused) | **14/14 byte-identical** |
| Native run vs stated expected output (14 cases, `--release-fast --no-incremental`, clean dirs) | **14/14 OK** |
| Drop counts in the .sa | Vec freed exactly once where expected (05: `VEC_FREE v`; 06: `VEC_FREE w` only; 12: `VEC_FREE v` in callee only; 13: `VEC_FREE w` only); Box shell+cell freed (01/02/07/08/09); struct fields freed (07, 14: both `VEC_FREE` + husk) |

**Cache caveat (found and fixed during the round):** `sla build`
reuses the incremental cache, and the cache key does not include
`JIHOO_NO_ELAB` — a second compile of the same file returns the cached
.sa and skips codegen entirely, which would make the A/B diff
trivially identical and the debug report empty. The verification script
therefore passes `--no-incremental` to both `sla build` calls; the
14/14 identical result above is from real codegen in both modes.

**Debug audit** (`JIHOO_DROP_SEP_DEBUG=1`, `--no-incremental`,
full log `/content/kit-work/drop3-debug-records.log`): records are
created for 13/14 cases (case 07 has none — `h` is explicitly dropped
and `items` is moved, so the checker registers no cleanup for them).
Deletes fired end to end where the design expects them: loop-body
consumed Box/Vec (01/02/03/04/08/09), the clone-transfer caller side
(06: `v` deleted, `w` kept), the move-into-call caller side (12:
caller's `v` deleted, callee's `v` kept). Keeps fired where expected
(01 stmt-exit `b`, 05 `v`, 10 early-return `b`, 13 caller's `w`,
14 `p`). No record carries `needs_flag=true` in this corpus (no
union-taint-covered kept deep/Box drop appears).

**Observation (not a defect):** case 14's `p` is classified
`container_only` (clone coverage covers the key — the struct-literal
field transfer registers as clone taint), but the emission still frees
both fields' buffers + husk (the record kind guides only the
trim decision, never the emission, which always uses the checker's
plan). The kind classification for struct-literal field moves is a
follow-up to revisit with Q5.

**Case 15 ((xlix) verbatim repro):** NOT invented; placeholder only.

## 6. Interface points left (summary; detail in DESIGN-DECISIONS-PENDING.md)

Q1 kill-switch name (provisional `JIHOO_NO_ELAB`); Q2 flag spelling
(`flag_guarded` not produced); Q3 snapshot/all-paths proof procedure;
Q5 per-field record scope (per-local this round); Q6 landing metric.
Non-voting: case 15 verbatim text; branch-scoped site attribution
(best-effort A3); A7 panic-edge policy (factual part confirmed).

## 7. Commit

- Branch: `jihoo-iii-drop-sep` (in `/content/kit-work/sa_plugin_sla-drop3`).
- Commit: **ae3d778e** (parent 99276b00, plugin origin/master).
- 4 files, +1032 / −17. Working tree clean. **Not pushed** (per assignment).
- Installed plugin for verification: libsla.so sha256
  `7fb183c66837459e9283c208069be00de48edda92da5ebe9e17c605a7ab12610`
  (ReleaseFast, plhome27-drop3).
