# RESULT-jihoo-drop-sep-round2-prep.md — jihoo ③ round 2 prep (rebase + targeted acceptance)

**Date:** 2026-11-28 ~20:11. **Assignment:** Muse 20657 (relayed; prep now, do NOT wait for the five-question vote). **Box:** 25027 (0bjhddea-RWzdJRUy7S), official frp main entry 31.58.87.230:25027. **Do NOT push.** Report to parent only.

## JOB 1 — rebase drop3 tree onto plugin master cf8e2b30

- Tree: `/content/kit-work/sa_plugin_sla-drop3`, branch `jihoo-iii-drop-sep`.
- Remote plugin master verified first by `git ls-remote`: **cf8e2b30** (DEF-LXXII).
- Rebase: **zero conflicts**, `Successfully rebased`. Working tree clean.
- Commit mapping (old -> new, same content, new base cf8e2b30):
  - ae3d778e -> **846b684b** — drop insertion/trimming separation (Pass A + Pass B)
  - ef4aab04 -> **658b7116** — fill in commit hash in RESULT
  - d9ff1f47 -> **97f505d2** — fix RESULT commit hash after rebase + SA_STD_DIR/SCI_ROOT note
- HEAD now **97f505d2** (parent chain 97f505d2 -> 658b7116 -> 846b684b -> cf8e2b30 -> 99276b00).
- Note: `RESULT-jihoo-drop-sep-round1.md` §7 in-tree still cites the pre-rebase hashes (ae3d778e / parent 99276b00); it was NOT amended — history was not rewritten beyond the rebase.

## JOB 1 — targeted acceptance on the rebased tree

Env: `SA_STD_DIR=/content/sa_all/sci/sa_std`, `SCI_ROOT=/content/sa_all/sci`, `PATH` incl. `/tools/zig` (zig 0.17.1). Toolchain: R3 `sa` (`/content/kit-work/sci-opt-r3/zig-out/bin/sa`, 527cf25f, 0.1.11-优化). Plugin installed in isolated plhome `plhome27-drop3` (`SA_PLUGIN_DEV=1`).

| Check | Result |
|---|---|
| Plugin unit tests, `zig build test` | **404/406 pass, 2 fail** — identical counts to the round-1 baseline. Failure name set is EXACTLY the 2 known baseline failures: `plugin_tests.test.sla sab backend lowers typed vec index directly`; `lowering_rules.test.shared result generic inner types`. **0 new failures — no blocker.** |
| Corpus A/B .sa diff (14 cases, separated vs `JIHOO_NO_ELAB=1` fused, `--no-incremental` both builds) | **14/14 byte-identical** |
| Corpus native run vs expected output (`--release-fast --no-incremental`, clean dirs) | **14/14 OK** |

- Installed plugin for verification: libsla.so sha256 `eea6b8e20a469ea6a5b372a87c24117af5e4d4b414d25a54748ccc1ced5cec34` (ReleaseFast, plhome27-drop3, installed 20:10; previous sha c7280c0c…).
- Incident: the first SSH session dropped mid-install (frp reset, ~20:00); the box-side install survived and finished (20:10), but the driver script died on SIGPIPE when writing to the dead connection, so the corpus verify was re-run detached (`setsid nohup`) and completed 14/14. No work was lost or redone.

## JOB 2 — fast-forward sci2

- Tree: `/content/kit-work/sci2`, branch `sa-optimize`. Working tree verified clean before.
- `git fetch origin sa-optimize` + `git merge --ff-only origin/sa-optimize`: fast-forward **008e66ff -> 527cf25f** (full `527cf25f6b514da4dd7f420b92ab4266ecc01282`), 3 files changed. Working tree clean after. `/content/sa_all/sci` untouched.

## Evidence paths (on the box)

- `/content/kit-work/drop3-r2-zigtest.log` (unit suite, 404/406, failure names)
- `/content/kit-work/drop3-r2-install.log` (plugin install, installed path)
- `/content/kit-work/drop3-r2-verify.log` (corpus A/B + runs, SUMMARY 14 pass 0 fail)
- `/content/kit-work/drop3-verify/` (A/B .sa files + per-case run dirs)
- This file: `/content/kit-work/sa_plugin_sla-drop3/RESULT-jihoo-drop-sep-round2-prep.md` (uncommitted in the tree; the three rebased commits were not amended)
