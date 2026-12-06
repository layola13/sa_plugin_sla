# RESULT-SEG76.md — DEF-ZIG-STR-TRIO

Branch: `cb-76-str-trio` (HEAD was `5223f959`; local commit only, no merge, no push).
Backend: SA text only (`--test-backend sa` / default `build-exe`). SAB paths were
not touched. All verification used Zig 0.17.1 (`/tools/zig/zig`), host
`sa` = `/content/sa_all/sci/zig-out/bin/sa`, `SCI_ROOT=/content/sa_all/sci`.

## Item (a) — parser: Str struct literal at head positions

**Layer fixed:** `src/parser.zig` — `isDirectKnownTypeName` /
`isKnownTypeName` and `mergeKnownTypeSurface`.

Head-position `Name { ... }` (if/while conditions, for endpoints, switch
scrutinees) is disambiguated by the known-type registry, because a following
`{` is otherwise a block. A locally declared `Button` is registered by
`parseProgram`, but an imported `Str` can be present only in the shared
import-type scan surface (module-table body materialization sets
`prescan_sla_import_types = false`). `isKnownTypeName` now consults that
surface as a fallback; `mergeKnownTypeSurface` uses the new local-only
`isDirectKnownTypeName` so this fallback does not suppress materializing
names into a parser's own `known_types`.

**Fail-before evidence** (unit test added to `src/parser.zig`, run with
`zig build test -Dtest-filter='DEF-ZIG-STR-TRIO'`):

```
error: 'parser.test.DEF-ZIG-STR-TRIO (a): imported Str is a struct literal at head positions' failed:
    return ParserError.SyntaxError;     // at the '{' of `if Str { ptr: 1, len: 2 }.len > 0 ...`
1 pass, 1 fail (2 total)
```

The same test with only `Button` (a local struct) parsed fine before the fix —
the inconsistency described in the defect.

**Pass-after evidence:** same command → `RC=0`; `zig build test
-Dtest-filter='module table'` → `RC=0` (the cache fallback did not regress
module-table surface sharing).

**Corpus regression:** `tests/test_unit_def_zig_str_trio_parser.sla`

```
[PASS] str trio a: Str head literals match Button shape
test result: ok. 1 passed; 0 failed; 0 skipped
```

Command: `./zig-out/bin/sla test tests/test_unit_def_zig_str_trio_parser.sla
--test-backend sa --no-cache` (with `SLA_STD_DIR=<tree>/sla_std`). The CLI
fixture itself passes on both chains of the fix; the fail-before is locked by
the parser unit test above, which drives the exact module-table parser
configuration that provoked `found '{', expected ';'`.

## Item (b) — codegen: printing a built Str raised CodegenError

**Layer fixed:** `src/codegen.zig` — new `strStructLocalName` helper used by
`isStrStructType`.

`isStrStructType` compared the raw user type name to `"Str"`. An imported
Str-shaped struct can arrive with a namespace-qualified name (`str__Str`,
`str::Str`, `mod.Str`); those values fell through to
`emitFormatPushValue` → `debugFormatSuffix` has no struct arm → bare
`CodegenError`. The helper now strips namespace qualifiers before the
comparison, so format/println push the Str bytes.

**Fail-before evidence** (final corpus fixture, pre-fix `src/codegen.zig`
restored from `HEAD`, rebuilt, then restored):

```
Codegen Error: failed to generate SA code: error.CodegenError
RC=1
```

An earlier minimal probe (`if Str {...}`-style local `str__Str` built directly)
showed the same bare `CodegenError`. The same shape for the plain local name
`Str` printed correctly, confirming the name-qualification inconsistency.

**Pass-after evidence:**

```
[PASS] str trio b: qualified Str from str_from_bytes formats
[PASS] str trio b: qualified Str from str_concat formats
test result: ok. 2 passed; 0 failed; 0 skipped
```

**Corpus regression:** `tests/test_unit_def_zig_str_trio_codegen.sla`
(values built with `str_from_bytes` and `str_concat`, then formatted/printed).

**End-to-end verification (compile + run + output compared, not check-only):**

```
./zig-out/bin/sla build-exe tests/test_unit_def_zig_str_trio_codegen.sla \
  -o .verify/trio_b_exe2 --no-cache          # BUILD_RC=0
.verify/trio_b_exe2 > .verify/trio_b_out2.txt # RUN_RC=0
diff -u expected.txt .verify/trio_b_out2.txt  # OUTPUT_MATCH=YES
```

Expected and actual stdout are byte-identical:

```
hey
hello world
```

## Item (c) — bundled std packaging: no str.sla in a fresh install

**Layer fixed:** `sap.json` (`assets.share` declares all 55 `sla_std/**`
files), `src/plugin_imports.zig::resolveSlaStdImportFromBase` and
`src/parser.zig::resolveSlaStdImportPath` (new
`host_paths.installedPluginSlaStdRoot` helper), and
`src/host_paths.zig` (that helper). The host installer copies declared
assets to `<plugins-home>/installed/sla/current/share/<target>`.

**Fail-before evidence** — fixture copied to a `mktemp -d` outside the tree,
`SLA_STD_DIR` unset, old plugins home (pre-fix install, no assets):

```
Import Error: failed to resolve @import modules: FileNotFound: sla_std/str.sla
RC=1
```

**Pass-after evidence — installed bundle, not just the source tree:**

```
SA_PLUGINS_HOME=<isolated-home> SA_PLUGIN_DEV=1 sa plugin install --dev .
  -> <isolated-home>/installed/sla/current
ls <isolated-home>/installed/sla/current/share/sla_std/str.sla   # present
ls <isolated-home>/installed/sla/0.1.8/share/sla_std/str.sla     # present
find <isolated-home>/installed/sla/current/share/sla_std -type f | wc -l  # 55
sha256sum sla_std/str.sla <installed>/current/share/sla_std/str.sla
  622556171653812a25cde0801e7cb16acd0f0f21c18c54f9727d018631f43c62  (both)
```

Then, from a `mktemp -d` outside the tree with `SLA_STD_DIR` unset and the
freshly installed plugin on `SA_PLUGINS_HOME`:

```
[PASS] str trio c: bundled std resolves Str surface
test result: ok. 1 passed; 0 failed; 0 skipped
```

**Corpus regression:** `tests/test_unit_def_zig_str_trio_bundle.sla`.

## Plugin corpus failure name set (unrelated shapes unchanged)

Full unit suite after all fixes (`zig build test`, 426 tests):

```
424 pass, 2 fail (426 total)
error: 'plugin_tests.test.sla sab backend lowers typed vec index directly' failed
error: 'lowering_rules.test.shared result generic inner types' failed
```

These are exactly the two pre-existing baseline failure names; 0 new failures.
The two module-table tests that briefly regressed while developing fix (a)
were restored to green by separating `isDirectKnownTypeName` from the cache
fallback. No unrelated corpus fixture was modified.

## Files changed

- `src/parser.zig` — (a) parser fix + unit regression test; (c) installed-bundle resolver root.
- `src/codegen.zig` — (b) namespace-qualified Str recognition (text backend only).
- `src/plugin_imports.zig` — (c) installed-bundle std resolver root.
- `src/host_paths.zig` — (c) `installedPluginSlaStdRoot` helper.
- `sap.json` — (c) `assets.share` entries for the 55 `sla_std/**` files.
- `tests/test_unit_def_zig_str_trio_parser.sla` — (a) corpus regression.
- `tests/test_unit_def_zig_str_trio_codegen.sla` — (b) corpus regression + main for end-to-end.
- `tests/test_unit_def_zig_str_trio_bundle.sla` — (c) corpus regression.

SAB sources (`src/sab_codegen.zig`, `src/sab_audit*`, `tools/sab_audit/**`) were
not modified. No other tree was touched; no merge and no push were performed.
