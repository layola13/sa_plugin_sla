# DESIGN-DECISIONS-PENDING.md — jihoo ③ drop insertion/trimming separation

Round 1 (2026-11-28, Muse 19699). The five voting questions (Q1/Q2/Q3/Q5/Q6)
go to the voting layer in parallel; this file lists every interface point
where the implementation waits on a ruling, the code location affected, and
the fallback the round-1 code uses meanwhile. Nothing here is decided by
the implementer.

Scope of round 1: `src/drop_sep.zig` (Pass A / Pass B / IR records) +
wiring at the nine scope-exit cleanup-list sites in `src/codegen.zig`,
behind the kill switch. See `RESULT-jihoo-drop-sep-round1.md`.

---

## Q1 — kill-switch name

**Question:** What is the kill-switch environment variable called?

**Interface point:** `src/drop_sep.zig`, `kill_switch_env_name`
(also `isSeparationDisabled()` / `isSeparationDisabledValue()`).

**Current fallback (provisional):** `JIHOO_NO_ELAB` — the name from the
design's model. Set to a non-empty value other than `"0"` to disable the
whole ③ separation and restore the fused elaborator (design I6); unset or
`"0"` enables the separation (default). Read once per Codegen in
`src/codegen.zig` `initWithOptions` → `drop_sep_enabled` field.
Semantics mirror the established `PROOF_ELIM=0` pattern
(sci `src/proof_elim/pass.zig`, `std.c.getenv`).

**If the ruling changes the name:** change the one const; no other code
moves (the field, the init wiring and the switch semantics stay).

---

## Q2 — flag spelling (flag-guarded drops)

**Question:** How is a flag-guarded drop represented (flag register
name, allocation, reset point)?

**Interface points:**
- `src/drop_sep.zig`, `DropStatus.flag_guarded` — exists in the
  vocabulary but is **never produced** by `trim()` this round.
- `src/drop_sep.zig`, `DropRecord.needs_flag` — set by `trim()` when a
  kept deep/Box record's key is covered by union taint; the marker a
  later round upgrades to `flag_guarded` once the flag exists.
- `src/codegen.zig`, `dropSepFilterCleanups` — returns kept names only;
  there is no flag-guarded emission path yet.

**Current fallback:** conservative keep. A union-taint-covered record
is kept (its emission still goes through `emitRelease`'s taint gates,
which shallow/skip sub-drops as today) and marked `needs_flag=true`.
No record is deleted on union evidence alone.

**What the ruling unblocks:** emitting a flag-guarded drop (flag set at
the move, consulted at the exit) for `needs_flag` records, and the
`flag_guarded` outcome in `trim()`.

---

## Q3 — snapshot ordering / all-paths proof procedure

**Question:** Which snapshot (per-node vs whole-program union) governs
which decision, and what counts as an all-paths proof for a delete?

**Interface points:**
- `src/drop_sep.zig`, `trim()` delete condition:
  `isConsumed(local) AND canSkip(local)`.
- `src/codegen.zig`, `DropSepFactsCtx.isConsumed` (reads
  `consumed_bindings` at the exit site) and `dropSepCanSkipRelease`.

**Current fallback (locked this round):** the delete proof is the
checker's own move tracking, not the union taint. `consumed_bindings`
at an exit site is an all-paths fact because branch-scoped cleanup
clones and restores the consumed state (`emitBranchScopedCleanupList`),
so consumption visible at the site is consumption on every path
reaching it. The union taint is recorded (`taint_covered`) but never
used to delete — it only over-suppresses (some-paths direction), so
using it for a delete would be unsound.

**What the ruling unblocks:** whether any union-taint-based delete is
ever sound (e.g. with an additional all-paths proof), and the snapshot
ordering for per-field records (Q5 follow-up).

---

## Q5 — may_alias / taint scope (per-field records)

**Question:** What is the scope of may_alias and of the taint facts —
whole local, per field, per element?

**Interface points:**
- `src/drop_sep.zig`, `DropRecord` — records are **per-local** this
  round (`key == local`); there is no per-field record.
- `src/codegen.zig`, `dropSepFilterCleanups` — builds one item per
  cleanup-list name, with `key = resolved name`.

**Current fallback:** the per-field / per-element sub-decisions stay
inside `emitRelease` / `emitDeepValueDropText` (corpus 14: `p.a`
deleted, `p.b` kept — decided by the existing taint gates, not by
records). The record layer only decides whole-local delete-or-keep.
Lifting the sub-decisions into per-field records (keyed `"key.field"`,
`"key.index"`, per A11) is the follow-up once Q3/Q5 fix the scope.

**What the ruling unblocks:** per-field record expansion, and the
`A11_field_move` site's record shape.

---

## Q6 — measurement / acceptance metric

**Question:** Which measurement gates the ③ landing (suite, bench,
memory probe)?

**Interface point:** `RESULT-jihoo-drop-sep-round1.md` § verification —
the round-1 evidence is:
(a) plugin unit suite name-set ⊆ baseline failures (395/397 at
603232ac, same 2 known failures);
(b) **A/B .sa diff**: each corpus case compiled with the switch on
(fused) and off (separated) — outputs must be byte-identical;
(c) corpus cases 01–14 compile and run with the stated expected
outputs.

**Current fallback:** the three checks above are the acceptance bar
for this round; no bench/memory claim is made (the separation is
behavior-preserving by construction, so the metric is equivalence,
not speed).

**What the ruling unblocks:** the landing gate for the ③ line as a
whole (e.g. whether a mandel_par / bench comparison is also required).

---

## Non-voting pending points (recorded, not decided here)

- **Case 15 ((xlix) verbatim repro):** the original text never arrived
  (`drop-corpus/15_xlix_repro.PENDING.md`); the corpus has a placeholder
  only. It is added verbatim when Muse sends it — never invented.
- **Branch-scoped site attribution (best-effort A3):** the checker does
  not stamp cleanup lists with their site, so `emitBranchScopedCleanupList`
  records every list as A3. A checker-side stamp (site on the list) is a
  follow-up interface point, not a voting question.
- **A7 panic-edge policy:** the factual part is CONFIRMED (no drops on
  panic edges today); the insert-or-not policy, if ever added, must
  re-establish I7 — recorded, not decided.
- **Per-field record expansion** and **flag-guarded emission** are the
  two follow-ups named above; they land after the Q2/Q3/Q5 rulings.

## Findings during the round (not voting questions)

- **`phi_cleanups` are out of scope for the record layer.** The
  if/match arm-merge sites (`codegen.zig` ~24741/24760/24860/24924)
  emit `!{pv}` retires for phi temporaries, not drops of owned
  locals. They are merge bookkeeping, not in the A1–A12 drop
  enumeration, so they are not wired.
- **Case 14 kind observation (Q5 follow-up):** a struct built by a
  struct literal from moved fields (`p = Pair { a: va, b: vb }`) is
  classified `container_only` (clone coverage covers the key — the
  field transfer registers as clone taint), while the emission still
  frees both fields' buffers + husk (the record kind guides only the
  trim decision, never the emission). The decision is correct (kept);
  the classification is worth revisiting when Q5 fixes the taint scope.
- **Build-cache caveat (verification note):** `sla build` reuses the
  incremental cache and the cache key does not include `JIHOO_NO_ELAB`
  (nor `JIHOO_DROP_SEP_DEBUG`). A repeat compile returns the cached
  .sa and skips codegen, which makes an A/B diff trivially identical
  and the debug report empty. Verification must pass
  `--no-incremental` to both modes (the round-1 script does).
- **Debug report:** `JIHOO_DROP_SEP_DEBUG=1` prints one line per
  record to stderr (`drop_sep.debugPrintRecords`, called from
  `dropSepFilterCleanups` after Pass B). Added because the A/B .sa
  diff alone cannot distinguish a Pass B delete from a kept record
  that `emitRelease` early-returns on.
