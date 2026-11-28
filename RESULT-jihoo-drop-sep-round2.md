# RESULT-jihoo-drop-sep-round2.md — jihoo ③ drop separation, round 2

**Date:** 2026-11-28 ~22:05. **Assignment:** Muse 20831 (five-question
ballot) + 20857 (formal round-2 dispatch) + 20942 (re-run ruling for the
three steps blocked by the execution-risk check in the first round-2
attempt). **Box:** 25027 (0bjhddea-RWzdJRUy7S). **Do NOT push.**
Rebase to plugin master 65355931 happens before the landing push, not
in this round. Report to parent only.

## 0. What round 2 did

Ballot (Muse 20831, all applied as ruled):

| Q | Ruling | Implementation |
|---|---|---|
| Q1 kill-switch name (R1567, 9/10) | `feature_named_switch` → rename to `JIHOO_DROP_SEP` | `src/drop_sep.zig` `kill_switch_env_name` + comments; `src/codegen.zig` two comments. Semantics unchanged (set value disables separation). |
| Q2 flag-guarded drop (R1564, 5/7) | `defer_until_q5` — do NOT implement yet | `flag_guarded` still never produced; `needs_flag` stays a marker only. |
| Q3 checker proof (R1563, 9/9) | `checker_proof_only` | Husk delete only on `consumed_bindings` (checker move tracking); field delete only on the per-node snapshot covering its key (`dropTaintCoversAt` at the exit node). Whole-program union NEVER justifies a delete; `current_drop_node == null` records `taint_covered=false`. `DropEvidence.union_taint` renamed `snapshot_taint`. |
| Q5 contamination scope (R1565, 7/7) | `per_field` | `dropSepFilterCleanups` builds, per deep_struct/tuple local, one husk record (key == local) plus one record per owned field (key `"local.field"` / `"local.index"`). Field list and skip rule mirror `emitStructFieldDropsText` / `emitTupleElementDropsText` verbatim. Field delete rule: per-node snapshot covers the field key AND the owner release is skippable. Clone coverage alone never deletes (design I3). |
| Q6 landing gate (R1566, 5/8) | `equivalence_trio` — gate tests ONLY the equivalence trio | No bench / memory harness built. Trio = (a) unit-suite failure name-set ⊆ baseline, (b) A/B `.sa` byte-identical, (c) corpus runs OK. |

Diff (uncommitted at the time of this writing, HEAD 97f505d2):
`DESIGN-DECISIONS-PENDING.md` +41, `src/codegen.zig` +87,
`src/drop_sep.zig` +232 — 3 files changed, **+325/−35** in total
(code files +288/−31). 5 new per-field IR unit tests
(delete `p.a` / keep `p.b` shape; owner-not-skippable keeps; clone
alone never deletes; husk+field delete together; `is_field`/key
decomposition). `DESIGN-DECISIONS-PENDING.md` records all five
rulings plus the cache caveat under the new switch name.

Case 15 arrived (Muse 17539) and was added verbatim in round 2 as
`drop-corpus/15_xlix_repro.sla` (2709 B, sha256 `48221a36…`,
verified byte-identical against the relay text before adding). It is
a `@test` file: the corpus verifier runs it with `sa sla test`
instead of the native build+run step. `drop3-verify.sh` was updated
(new switch name, 15 cases, case 15 via `sla test`).

## 1. Verification — plugin unit suite

Env: `SA_STD_DIR=/content/sa_all/sci/sa_std`,
`SCI_ROOT=/content/sa_all/sci`, `PATH` incl. `/tools/zig`
(zig 0.17.1). Log: `/content/kit-work/drop3-r2b-zigtest.log`.

| Run | Result |
|---|---|
| Baseline (prep round, 97f505d2, no round-2 code) | 404/406 pass, 2 fail |
| After round 2, `zig build test` | **409/411 pass, 2 fail** — the same 2 known baseline failures, **0 new failures**; the 5 new per-field `drop_sep` tests all pass (inside the 409) |

Failure name set (exact, unchanged):
`plugin_tests.test.sla sab backend lowers typed vec index directly`;
`lowering_rules.test.shared result generic inner types`.

## 2. Verification — plugin install (re-run step, Muse 20942)

- Built inside the drop3 tree (`sa plugin install --dev .`,
  isolated `HOME=/content/kit-work/plhome27-drop3`, `env -u
  SA_PLUGIN_DEV` per the ReleaseFast recipe). Host `sa` for the
  install driver: `/content/sa_all/sci/zig-out/bin/sa`
  (0.1.11-优化, sci main 500477e5 — rebuilt by a separate line
  after Muse's 21:24 cache clear deleted `zig-out`; see §5).
  Log: `/content/kit-work/drop3-r2b-install.log`, `INSTALL_RC=0`.
- Installed libsla.so sha256
  `b2e0c20cc27ab1087bf6d9846c521e2bb6c32a3acc33073b600c9ae2476015d1`
  (38,229,208 bytes, 2026-11-28 22:02, ReleaseFast; previous
  eea6b8e2… from the prep round, 20:10). Both the `current` and
  the `0.1.8` copies carry the new hash; `sap.lock` `^sha256=`
  synced to the same hash.
- Double-confirmation (ruling 20942): (1) `.so` timestamp fresh
  (22:02, new size, new hash); (2) symbol grep on the built `.so`:
  `JIHOO_DROP_SEP` (2 hits, incl. `JIHOO_DROP_SEP_DEBUG`),
  `drop_sep` (44 hits).

## 3. Verification — corpus 15/15 (re-run step)

Script: `/content/kit-work/drop3-verify-r2b.sh` (the round-2
`drop3-verify.sh` with only the `SA` path changed — the R3
`sa` at `sci-opt-r3/zig-out/bin/sa` was deleted by the 21:24
cache clear, see §5; host is now the `sa_all` `sa` above).
`--no-incremental` on both A/B builds (cache does not key on
`JIHOO_DROP_SEP`). Log: `/content/kit-work/drop3-r2b-verify.log`,
`VERIFY_RC=0`.

| Check | Result |
|---|---|
| A/B `.sa` diff (15 cases, separated vs `JIHOO_DROP_SEP=1` fused) | **15/15 byte-identical** |
| Native run vs stated expected output (14 cases, `--release-fast --no-incremental`, clean dirs) | **14/14 OK** |
| Case 15 `sa sla test` | **OK** — 6 passed, 0 failed, 0 skipped |

Zero `FAIL` / `DIFFER` / `MISMATCH` lines in the log.

## 4. Verification — case 14 DEBUG audit (re-run step)

Full debug audit log: `/content/kit-work/drop3-r2b-debug.log`
(all 15 cases rc=0, 56 `[drop-sep]` records, 9 `status=deleted`).
Case-14-only log: `/content/kit-work/drop3-r2b-debug14.log`.

Case 14 (`14_partial_move.sla`: `Pair { a: Vec<u64>, b: Vec<u64> }`,
`consume(p.a)` by value, `p.b` kept to scope end):

```
[drop-sep] return-path d1 v key=v     site=A2 kind=shallow        status=kept evidence=none
[drop-sep] return-path d1 p key=p     site=A2 kind=container_only status=kept evidence=none
[drop-sep] return-path d2 p key=p.a   site=A2 kind=container_only status=kept evidence=none
[drop-sep] return-path d3 p key=p.b   site=A2 kind=shallow        status=kept evidence=none
[drop-sep] return-path d4 r key=r     site=A2 kind=shallow        status=kept evidence=none
```

Per-field records ARE created (new in round 2; round 1 had only the
`p` husk record). **Divergence from the pre-ruling expected outcome: `p.a`
is `kept`, not `deleted`.** `p.b` is `kept` as expected.

Why `p.a` is kept — evidence chain (all first-hand, this round):

1. The call does NOT move `p.a` out: the emitted `.sa`
   (`drop3-verify/ab/14_partial_move.sep.sa`) shows
   `VEC_CLONE tmp_28, tmp_27` for the argument — the by-value
   call clones `p.a` at the boundary (A8: boundary copy, callee
   releases, caller forgets the temp). The caller retains
   ownership of `p.a`.
2. The checker's per-node snapshot at the return node therefore
   contains no `"p.a"` taint entry — the place-taint pass only
   records consuming read-outs, and a clone is not one. It DOES
   contain `"clone:p.a"` (the `p.a` record's
   `kind=container_only` proves `dropCloneCoversAt` is true).
3. Pass B's field-delete rule (Q3/Q5 as ruled) requires the
   snapshot to cover the field key — it does not, so the record
   is kept. This MIRRORS the emission exactly: `emitRelease`'s
   own per-field gate uses the same `dropTaintCoversAt` query,
   and the `.sa` frees `p.a`'s buffer exactly once at scope end
   (`VEC_FREE tmp_40`, `p+0`) and the clone once inside
   `consume` (`VEC_FREE v`), in BOTH arms (sep and fused
   identical). Native run passes with the stated output.
4. The case comment's premise ("`p.a`'s drop is DELETED (moved
   out on all paths, I1)") and the round-1 DESIGN doc's
   parenthetical ("corpus 14: `p.a` deleted, `p.b` kept") assume
   the call moves `p.a` out. The actual codegen clones it. The
   implementation follows the Q3/Q5 rulings as written; the
   divergence is between the expectation and the call semantics,
   not between Pass B and the emission (the Q6 mirror invariant
   holds: Pass B and `emitRelease` agree on every field).

**Ruled by Muse 21022 (option A — Jev A 1.0/conf 1.0, hydrogen A 0.97/conf 0.97):** the expectation is corrected to "kept (cloned, caller still owns)"; the checker is NOT changed. Tainting `p.a` on a by-value field call would mark it consumed and could suppress the scope-exit drop (leak) or misreport use-after-move — contrary to clone semantics. KEPT is correct. No new unsoundness either way: sep/fused `.sa` are
byte-identical, so round 2 changed nothing for case 14's
emission; the record status affects only the audit trail here,
because `p` survives in the cleanup list via its kept husk
record and `emitRelease`'s own gates decide the emission.

## 5. Toolchain note (migration + cache clear)

- `/content/kit-work` is now a symlink to `/media/vdb/kit-work`
  (root-disk migration; root `/dev/vda2` 48%, 60G free;
  `/media/vdb` 422G free). All paths in this file resolve
  through the symlink.
- `sci-opt-r3/zig-out/bin/sa` (the round-1/prep test toolchain)
  was deleted by Muse's 21:24 user-ordered full cache clear
  (Muse 20937: the delete set included `zig-out`). The
  `sa_all/sci` standard `sa` was rebuilt by a separate line and
  was already in place when this re-run started
  (`0.1.11-优化`). The plugin was built inside the drop3 tree
  and does not depend on the `sa_all` copy (Muse 20942); the
  `sa_all` binary was used only as the `sa` host driver for the
  install and the corpus builds. The corpus A/B comparison is
  self-consistent (same host both arms), and the unit suite does
  not use `sa` at all.
- `plhome27-drop3` was intact (the prep-round install
  eea6b8e2… was still present and was replaced by this re-run's
  install).

## 6. Q6 equivalence trio — status

| Leg | Result |
|---|---|
| (a) Unit-suite failure name-set ⊆ baseline | **PASS** — 409/411, same 2 known failures, 0 new |
| (b) A/B `.sa` byte-identical | **PASS** — 15/15 |
| (c) Corpus runs OK | **PASS** — 14/14 native + case-15 `sla test` 6/6 |

Case-14 audit divergence (§4) is resolved by Muse 21022 (option A): expectation corrected to kept, checker unchanged; it does not break any trio leg (the trio measures equivalence, and sep/fused agree everywhere).

## 7. Evidence paths (on the box, 25027)

- `/content/kit-work/drop3-r2b-zigtest.log` — unit suite,
  409/411, failure names
- `/content/kit-work/drop3-r2b-install.log` — plugin install,
  `INSTALL_RC=0`
- `/content/kit-work/drop3-r2b-verify.log` — corpus A/B + runs,
  `SUMMARY: 15 pass, 0 fail`, `VERIFY_RC=0`
- `/content/kit-work/drop3-verify/` — A/B `.sa` files + per-case
  run dirs (rebuilt by the r2b verify run)
- `/content/kit-work/drop3-r2b-debug.log` — full DEBUG audit,
  56 records, 9 deleted
- `/content/kit-work/drop3-r2b-debug14.log` — case-14 DEBUG audit
- `/content/kit-work/drop3-verify-r2b.sh` — verify script used
  (SA path adapted to the rebuilt host `sa`)
- This file: `/content/kit-work/sa_plugin_sla-drop3/RESULT-jihoo-drop-sep-round2.md`
