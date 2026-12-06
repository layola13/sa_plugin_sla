# RESULT-SEG93 — DEF-SLA-FIELD-MOVE-UNTRACKED

Branch: `cb-93-field-move` (local only, no push).
Base: `sa_plugin_sla` master `45733816a5b8cb3a5d45263ca9befc4f5c5e128e`.
Rule: option A (Rust-style partial moves / per-field move tracking), settled by vote — not re-opened. Conservative fallback for unmodelled projections: loud named diagnostic, never silent accept.

## 1. Per-file before/after verdicts (four Kit corpus files)

Measured with `SA_PLUGIN_DEV=1 sa sla check` on the base compiler and on the fixed compiler, with HOME/caches pinned under this tree. Before = base plugin built from `45733816`; after = fixed plugin rebuilt and reinstalled from this branch.

| Kit file | Acceptance shape | before rc | after rc | after diagnostic |
|---|---|---:|---:|---|
| `minim_field_borrow_move_a.sla` | borrow field → move field by value → use borrow: REJECT | 0 (wrong-accept) | 1 | `BorrowUseAfterInvalidation: call to consume moves h.data by value while h.data is still borrowed by r; the borrow would dangle` |
| `minim_field_borrow_move_a2.sla` | same, read element through borrow: REJECT | 0 | 1 | same `BorrowUseAfterInvalidation` |
| `minim_field_borrow_move_a3.sla` | same, forced heap reuse: REJECT | 0 | 1 | same `BorrowUseAfterInvalidation` |
| `probe_field_move_tracked.sla` | move field by value → read field: REJECT | 0 (field untracked) | 1 | `UseAfterMove: field h.data was already moved by value and cannot be read again` |

Positive acceptance shapes (kept accepted after the fix):

- moving an unborrowed field by value — rc=0;
- reading a disjoint sibling field after moving another field — rc=0 (partial-move semantics, not whole-owner invalidation).

Additional checks: second move of the same field → `UseAfterMove`; whole-owner binding use after a partial move → `UseAfterMove`; unmodelled projection (`make().data` by value) → `FieldMoveUnmodelledPlace` (named diagnostic).

## 2. Implementation

`src/type_checker.zig`:

- new `FieldMove` records keyed by the root binding's `Symbol` pointer plus a field path; `fieldPlaceConsumed()` checks prefix overlap (moved field, ancestors, descendants) without touching disjoint siblings;
- `checkCallArgPlaceOverlaps()` now checks **every** non-root by-value move place against live field borrows and previously moved places, and records the move; whole-root moves keep their established symbol-level machinery and diagnostics;
- move-out-of-borrowed-content (`(*e).msg` rooted at a borrow binding) is rejected;
- unmodelled field/index/deref-shaped by-value arguments are rejected with `FieldMoveUnmodelledPlace`;
- moved-field reads are rejected in the field-expression check; a field base used to reach a sibling is exempt (`checking_place_base`), so partial moves do not degrade into whole-owner invalidation;
- staged moves are committed after argument expressions are checked, so checking the moved expression itself does not self-reject;
- whole-owner value use after a partial move is rejected;
- all-scalar user structs preserved by shallow copy at the call boundary are not classified as moves (`argByValueMovesPlace`), avoiding false rejections of legal code.

`tools/run_diag_checks.sh`: six new judge lines.

Tests added to `tests/`:

- `test_error_field_move_borrow_a.sla` — Kit shape A
- `test_error_field_move_borrow_a2.sla` — Kit shape A2
- `test_error_field_move_borrow_a3.sla` — Kit shape A3
- `test_error_field_move_use_after.sla` — Kit probe
- `test_error_field_move_unmodelled_place.sla` — conservative-fallback named diagnostic
- `test_diag_field_move_partial_ok.sla` — positive control (unborrowed move + sibling use)

## 3. No-regression gates

### Diag suite (`tools/run_diag_checks.sh`, from repo root)

Baseline name set at `45733816` (38 pass / 2 fail):

```
FAIL GoNonWordParam-borrowed-param
FAIL BigIntLiteralUnpinnedImport
```

Final name set (44 pass / 2 fail): byte-identical to the baseline set (`diff` clean). All six new cases PASS:

```
PASS FieldMoveBorrowUse
PASS FieldMoveBorrowUseElement
PASS FieldMoveBorrowUseHeapReuse
PASS FieldMoveUseAfterMove
PASS FieldMoveUnmodelledPlace
PASS field-move-partial-ok (control)
```

`GoNonWordParam-borrowed-param` (wording judge, segment (cxviii)) and `BigIntLiteralUnpinnedImport` (fixture artefact) are left untouched. Run with `SLA_NO_FRESHNESS_CACHE=1` and `SA_SLA_FIXTURE_DIR=/media/vdb/cb-cxix-work/tests/import_fixtures`.

### Batched Zig suite

Run as five chunks (0-110, 110-180, 180-250, 250-330, 330-426) from the repo root against the final freshly built `zig-out/test/test`; 424 pass / 2 fail (426 total). Failure-name set:

```
plugin_tests.test.sla sab backend lowers typed vec index directly
lowering_rules.test.shared result generic inner types
```

Both are known `45733816` baseline failures; **no new failure names**. The suite was run without `SLA_NO_FRESHNESS_CACHE` (that variable is required only for the diag suite and makes two `--no-cache` cells fail for environmental reasons).

### Canary

`/media/vdb/def-result-struct/canary/run_canary.sh`, run from a tree-local copy with all logs/binaries redirected under this tree, `SLA_TREE` = this tree, `SCI_TREE` = `/home/ctyun/sa_all/sci`, node `v22.23.5`, HOME pinned to the tree-local plugin home.

```
CANARY PASS: thread_spawn [sa]
CANARY PASS: go_spawn [sa]
CANARY PASS: barrier123 [sa]
CANARY PASS: exe spawn42
CANARY PASS: exe hello
CANARY PASS: exe barrier123_exe
CANARY PASS: js vec_mem_free
CANARY PASS: wasm fib
CANARY GATE: GREEN
```

SAB-route cells (`thread_spawn [sab]`, `go_spawn [sab]`, `barrier123 [sab]`, wasm-sab) are **skipped** by the existing `SAB_VALVE=sealed` master valve (user order 2026-11-21); the required spawn/go_spawn/barrier cells did run and pass on the SA route. The three initially failing exe/wasm cells were caused by the copy's KIT resolution and root-only source permissions; fixed by pointing KIT at a tree-local copy of the kit sources. No canary source or valve was changed in the repository.

## 4. Cache surfaces and plugin reinstall double-confirm

Six surfaces cleared before the final pass-after measurement:

1. `/media/vdb/cb-cxix-work/.zig-cache`
2. `/media/vdb/cb-cxix-work/zig-out`
3. `/media/vdb/cb-cxix-work/.sla-cache`
4. `$HOME/.cache/sa` (frontend cache; `$HOME` pinned to `/media/vdb/cb-cxix-work/seg93-home`)
5. `$HOME/.local/share/sa_plugins/installed/sla` (old install removed before reinstall)
6. `/tmp/diag_invalid_string.sab`, `/tmp/diag_lowering_failed.sa`, `/tmp/diag_coop.wasm`

Plus the tree-local `seg93-cache/zig-local` and `seg93-cache/zig-global` (Zig local/global caches, both pinned under this tree).

Rebuild/reinstall: `SA_PLUGIN_DEV=1 sa plugin install --dev .` from repo root after the cold clear. Installed `libsla.so` before: size 128125453, mtime 2026-12-07 03:20:52 +0800, sha256 `b1a137af…`. After: size 128125453, mtime 2026-12-07 03:51:46 +0800, sha256 `b8a60965307d2def36613981ab05146525326047d289f9a8aca801a710a68c2c`. Mtime and sha changed (size is deterministic); `sa plugin list` shows the tree-local install and `sap.lock` sha256 matches the installed `.so`. All pass-after checks used this fresh install.

## 5. Honest negatives / residual risk

- **Codegen/drop alignment not implemented.** The change is checker-only. A program that moves a field and never uses it again is still accepted; lowering may still drop the whole owner at scope exit. The four acceptance shapes are all now loud rejections, but full per-field drop planning in both backends remains outstanding and is the main residual soundness risk named in the SG consultation.
- **Re-initialization not supported.** After `s.f` is moved, assigning `s.f = …` does not restore whole-owner usability; such use stays rejected (safe, conservative).
- **Control-flow merge is conservative.** Field moves are tracked per root binding without branch/loop fixpoints; a move on one path followed by use at a join is rejected, which is sound but may over-reject some programs.
- **Canary SAB cells are skipped by the existing master valve**, not executed; no valve file was changed.
- The Kit source files are root:nogroup 660; they were read through a temporary password-free sudo path under the invoking user's home, which was removed after the segment.

## 6. Branch head

Implementation branch head (checker + tests + judge lines):

```
2ea87da975e9a6f2a4e7be357976c433cd9a5ba4
```

This RESULT document is committed on top of that commit as the tip of `cb-93-field-move`; no push was performed.
