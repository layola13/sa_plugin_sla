# RESULT-SEG95 — DEF-SLA-GONONWORD-WORDING (segment (cxviii) retry)

Branch: `cb-95-gononword-wording` (local only, **no push**).
Base / tree at both measurements: `4ce7253be2fbc657b980785cad08783c7c152662`.
Rule: checker-only wording change. The Zig type checker's go-borrowed-parameter rejection gains the stable code name `GoNonWordParam` that the Rust checker emits. The same programs are still rejected with rc=1; only the diagnostic text gains its code-name prefix.

## 1. Build discipline (retry fix)

The first attempt (06:31–06:52) produced no commit and no RESULT because its `zig build` ran inside an agent command window and never finished there (cold-cache plugin build >8 min, log stayed empty). This retry ran **every** build/install/diag phase detached:

```
setsid nohup bash seg95-logs/run_phase.sh baseline > seg95-logs/baseline-driver.log 2>&1 < /dev/null &
setsid nohup bash seg95-logs/run_phase.sh fixed   > seg95-logs/fixed-driver.log   2>&1 < /dev/null &
```

and polled each phase log until its `PHASE=… END=` line appeared. `zig` resolves to `/home/ctyun/.local/zig-0.17.1/zig` (`/home/ctyun/.local/bin/zig` symlink), version 0.17.1. The phase script builds with `env -u SA_PLUGIN_DEV zig build` and runs `sa` with `SA_PLUGIN_DEV=1`. No phase was run in a foreground command that could time out; no phase failed or stalled past the 20-minute stop threshold.

## 2. Baseline

Measured on the unchanged tree with `seg95-logs/run_phase.sh baseline` (detached, START 07:21:32 +0800, END 07:32:45 +0800):

- `BUILD_RC=0`, `INSTALL_RC=0`, `DIAG_RC=1`.
- Built `zig-out/lib/libsla.so`: size 128121357, mtime 2026-12-07 07:31:50.666214734 +0800, sha256 `6d07215130defa619973d6d66b155f03b788513af75a8c17ebbc9bc53d49ae33`.
- Installed `libsla.so`: same size/sha (identical bytes), mtime 2026-12-07 07:31:53.956281557 +0800.
- Diag suite: **44 passed / 2 failed**. Failure name set:

```
FAIL GoNonWordParam-borrowed-param (rc=1, expected substring: GoNonWordParam)
FAIL BigIntLiteralUnpinnedImport   (rc=0, expected substring: FileNotFound)
```

`GoNonWordParam-borrowed-param` failed exactly as scoped: the program was rejected (rc=1) but the emitted text was `go: spawned function 'worker' takes a borrowed parameter, …` with no stable code name. `BigIntLiteralUnpinnedImport` is the pre-existing fixture artefact, out of scope.

Acceptance 1 satisfied: baseline failure name set == `{GoNonWordParam-borrowed-param, BigIntLiteralUnpinnedImport}`.

## 3. Implementation

Single line, `src/type_checker.zig:4822` in `checkGoExpr`, changing only the diagnostic prefix to match the `Name: message` format used by the other named diagnostics in that file:

```diff
- self.setError("go: spawned function `{s}` takes a borrowed parameter, ...", .{call.func_name});
+ self.setError("GoNonWordParam: spawned function `{s}` takes a borrowed parameter, ...", .{call.func_name});
```

No control flow, type, or return-value change; still `return TypeError.TypeMismatch`.

## 4. Fixed-phase verification

`seg95-logs/run_phase.sh fixed` (detached, START 07:33:12 +0800, END 07:34:34 +0800):

- `BUILD_RC=0`, `INSTALL_RC=0`, `DIAG_RC=1`.
- Built `libsla.so`: size 128125474, mtime 2026-12-07 07:33:39.370422242 +0800, sha256 `167143fa8d2734b03dda8c7a4a9918128f4c52f76e54c9754b24aa21b910d63f`.
- Diag suite: **45 passed / 1 failed**. Failure name set:

```
FAIL BigIntLiteralUnpinnedImport (rc=0, expected substring: FileNotFound)
```

Name-set comparison (names only, baseline vs fixed) showed exactly one removal — `GoNonWordParam-borrowed-param` — and zero additions or other removals. No name flipped in either direction besides the scoped one.

Acceptance 2 satisfied: post-fix failure name set == `{BigIntLiteralUnpinnedImport}` exactly.

Direct re-check of the case with the freshly installed plugin (`SLA_NO_FRESHNESS_CACHE=1`, `SA_PLUGIN_DEV=1`, caches pinned):

```
Type Check Error: failed to verify types: GoNonWordParam: spawned function `worker`
takes a borrowed parameter, which would dangle across the goroutine boundary;
pass an owned value or a raw pointer instead (error.TypeMismatch)
RC=1
```

Behaviour unchanged: same program, same rc=1, same TypeMismatch — only the code name added.

## 5. Plugin reinstall double confirmation

- Installed `.so` before: size 128121357, mtime 2026-12-07 07:31:53.956281557 +0800, sha256 `6d072151…`.
- Installed `.so` after: size 128125474, mtime 2026-12-07 07:33:43.149498973 +0800, sha256 `167143fa…` — **mtime and size both updated**, and the installed sha equals the freshly built sha (no stale install).
- Literal check: `strings seg95-home/.local/share/sa_plugins/installed/sla/0.1.8/libsla.so | grep -c 'GoNonWordParam: spawned function'` → **4**; sample line:

```
GoNonWordParam: spawned function `{s}` takes a borrowed parameter, which would dangle across the goroutine boundary; pass an owned value or a raw pointer instead
```

Built with `env -u SA_PLUGIN_DEV`; `sa` invoked with `SA_PLUGIN_DEV=1`. Acceptance 3 satisfied.

## 6. Canary

`~/workspace/prepush-gate/run_canary.sh` is absent on this box; the tree-local copy `seg95-logs/canary-kit/run_canary_local.sh` (identical gate logic, logs/binaries redirected under `$KIT/logs`) was used. Environment: `SLA_TREE=/media/vdb/cb-seg95-work`, `SCI_TREE=/media/vdb/sci`, `HOME=/media/vdb/cb-seg95-work/seg95-home`, `CANARY_SAB=sealed`, node `v24.20.0` (≥22), wasmtime `/content/tools/wasmtime/wasmtime`. Master valve file `SAB_VALVE=sealed` unchanged.

```
CANARY PASS: thread_spawn [sa]
CANARY SKIP: thread_spawn [sab] (SAB sealed by master valve)
CANARY PASS: go_spawn [sa]
CANARY SKIP: go_spawn [sab] (SAB sealed by master valve)
CANARY PASS: barrier123 [sa]
CANARY SKIP: barrier123 [sab] (SAB sealed by master valve)
CANARY PASS: exe spawn42
CANARY PASS: exe hello
CANARY PASS: exe barrier123_exe
CANARY PASS: js vec_mem_free
CANARY PASS: wasm fib
CANARY SKIP: mandel_sab_eq [wasm-sab] (SAB sealed by master valve)
CANARY SKIP: push_rec32 [wasm-sab] (SAB sealed by master valve)
CANARY GATE: GREEN
```

Acceptance 4 satisfied. SAB-route cells SKIP by the sealed valve; no valve was changed.

## 7. Cache surfaces

Six surfaces cleared by `seg95-logs/run_phase.sh` before the fixed verification (baseline preserves `.zig-cache` warm; fixed clears `.zig-cache` and `zig-out`):

1. `.zig-cache` and `zig-out` (fixed phase only);
2. `.sla-cache`;
3. `$HOME/.cache/sa/frontend` (via `$HOME/.cache/sa`, `$HOME` pinned to `seg95-home`);
4. per-test-dir `tests/.sa_cache`;
5. demo-dir `.sa_cache` (all under `demos`);
6. `SLA_NO_FRESHNESS_CACHE=1` for the diag run, plus the three `/tmp` diag outputs (`/tmp/diag_invalid_string.sab`, `/tmp/diag_lowering_failed.sa`, `/tmp/diag_coop.wasm`).

Zig local/global caches pinned under the tree (`.zig-cache`, `seg95-zig-global`); plugin install dir removed before each reinstall. Acceptance 5 satisfied.

## 8. Honest negatives / residual risk

- The change is wording-only in the checker. No behavior, type, or lowering change; the Rust checker's `GoNonWordParam` code name is now mirrored, nothing else.
- `BigIntLiteralUnpinnedImport` remains a pre-existing failure by design (out of scope); its rc=0 result is the fixture artefact noted in the baseline.
- SAB canary cells are skipped by the existing sealed master valve, not executed.
- The requested `~/workspace/prepush-gate/run_canary.sh` path did not exist; the prepared tree-local equivalent was used with the same gate logic and valve state.

## 9. Deliverables / branch head

Implementation: the one-line `src/type_checker.zig` change plus this RESULT document, committed on `cb-95-gononword-wording`. **No push** — the steward verifies and lands.
