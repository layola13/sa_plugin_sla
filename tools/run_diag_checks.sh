#!/usr/bin/env bash
# Judge negative diagnostic carriers in test form.
#
# Why this script exists: `sa sla test <file>` silently skips any file
# without an @test block, so negative carriers (tests/test_error_*.sla)
# pass vacuously under the test runner and their diagnostics are never
# judged by any suite path (the DIAG-LEAK family). Diagnostics are
# therefore judged here, each by the frontend that actually produces it:
#   - checker diagnostics        -> `sla check`
#   - SAB string-escape decoding -> `sla sab build`
#   - text lowering              -> `sla build`
#   - cooperative wasm lowering  -> `sla build-wasm`
#   - workspace resolution       -> `sla check` with cwd in the fixture
# A case passes only when the command exits non-zero AND its output
# contains the expected diagnostic text. A legal control file must be
# accepted (exit 0) by the check frontend.
#
# Usage (from anywhere; the script cd's to the repo root):
#   tools/run_diag_checks.sh
# Environment follows the suite conventions (SA_STD_DIR,
# SA_SLA_FIXTURE_DIR, SLA_NO_FRESHNESS_CACHE=1, cleared caches).
set -uo pipefail
cd "$(dirname "$0")/.."

SA="${SA:-sa}"
pass=0
fail=0

judge() { # name expected-substring command...
    local name="$1" expect="$2"
    shift 2
    local out rc
    out="$("$@" 2>&1)"
    rc=$?
    if [ "$rc" -ne 0 ] && [[ "$out" == *"$expect"* ]]; then
        echo "PASS $name"
        pass=$((pass + 1))
    else
        echo "FAIL $name (rc=$rc, expected substring: $expect)"
        echo "$out" | head -5
        fail=$((fail + 1))
    fi
}

judge_ws() { # name expected-substring fixture-dir command...
    local name="$1" expect="$2" dir="$3"
    shift 3
    local out rc
    out="$(cd "$dir" && "$@" 2>&1)"
    rc=$?
    if [ "$rc" -ne 0 ] && [[ "$out" == *"$expect"* ]]; then
        echo "PASS $name"
        pass=$((pass + 1))
    else
        echo "FAIL $name (rc=$rc, expected substring: $expect)"
        echo "$out" | head -5
        fail=$((fail + 1))
    fi
}

judge_ok() { # name command...  (positive control: must exit 0)
    local name="$1"
    shift
    local out rc
    out="$("$@" 2>&1)"
    rc=$?
    if [ "$rc" -eq 0 ]; then
        echo "PASS $name (control)"
        pass=$((pass + 1))
    else
        echo "FAIL $name (control, rc=$rc)"
        echo "$out" | head -5
        fail=$((fail + 1))
    fi
}

# DIAG-LEAK family: produced by `sla check`, previously judged by no
# suite path. (Also asserted in-process in src/plugin_tests.zig J-1.)
judge MacroParamUnused-unused-param "MacroParamUnused" \
    "$SA" sla check tests/test_error_check_hook_unused_param.sla
judge MacroParamUnused-shadowed-param "MacroParamUnused" \
    "$SA" sla check tests/test_error_check_hook_shadowed_param.sla
judge ShaderDimensionMismatch "ShaderDimensionMismatch" \
    "$SA" sla check tests/test_error_shader_dimension.sla
judge ShaderDuplicateName "ShaderDuplicateName" \
    "$SA" sla check tests/test_error_shader_duplicate.sla
judge ShaderStageViolation "ShaderStageViolation" \
    "$SA" sla check tests/test_error_shader_stage_violation.sla

# D0 spawn/go borrow-boundary diagnostics (muse 36479; locked by
# rust2asm D0 probes, verdicts measured with `sla check`).
judge BorrowEscape-spawn-borrow-arg "closure borrows" \
    "$SA" sla check tests/test_error_dseg_d0_c_d_spawn_borrow_arg.sla
judge BorrowEscape-spawn-borrow-capture "closure captures borrowed value" \
    "$SA" sla check tests/test_error_dseg_d0_c_e_spawn_borrow_capture.sla
judge BorrowEscape-spawn-closure-write "closure writes" \
    "$SA" sla check tests/test_error_dseg_d0_c_f_spawn_closure_write.sla
judge GoNonWordParam-borrowed-param "GoNonWordParam" \
    "$SA" sla check tests/test_error_dseg_d0_c_g_go_borrowed_param.sla
judge BorrowEscape-spawn-closure-release "closure releases borrowed value" \
    "$SA" sla check tests/test_error_dseg_d0_c_h_spawn_closure_release.sla

# MonomorphizeError surfaces under its prose label "Monomorphization
# Error"; the concrete set member rides along in the same message.
judge MonomorphizeError "Monomorphization Error" \
    "$SA" sla check tests/test_error_overload_generic_mix.sla

# Codegen/lowering-stage diagnostics: `sla check` never reaches the
# stage that raises these, so each is judged by its producing frontend.
judge InvalidStringLiteral "InvalidStringLiteral" \
    "$SA" sla sab build tests/test_error_diag_invalid_string_literal.sla \
    --out /tmp/diag_invalid_string.sab
judge LoweringFailed "LoweringFailed" \
    "$SA" sla build tests/test_error_diag_lowering_failed.sla \
    --out /tmp/diag_lowering_failed.sa
judge CoopUnsupported "CoopUnsupported" \
    "$SA" sla build-wasm tests/test_error_diag_coop_unsupported.sla \
    --out /tmp/diag_coop.wasm

# Workspace-resolution diagnostics: judged by `sla check` run with cwd
# inside each fixture under tests/diag_workspace/.
judge_ws UnknownPackage "unknown workspace package" \
    tests/diag_workspace/unknown_package "$SA" sla check -p nosuch
judge_ws MissingDefaultMember "MissingDefaultMember" \
    tests/diag_workspace/missing_default_member "$SA" sla check
judge_ws InvalidFormat "InvalidFormat" \
    tests/diag_workspace/invalid_format "$SA" sla check
judge_ws DuplicateEntry "DuplicateEntry" \
    tests/diag_workspace/duplicate_entry "$SA" sla check
judge_ws InvalidPath "invalid path" \
    tests/diag_workspace/invalid_path "$SA" sla check

# DEF-LVI (lvi): fn-value call arms must accept borrow arguments
# (borrow-vs-borrow, mirroring the named path); plain value arguments
# to a borrow-parameter fn value must stay TypeMismatch.
judge FnValueBorrowPlainArg "TypeMismatch" \
    "$SA" sla check tests/test_error_def_lvi_fn_value_plain_arg.sla
judge_ok lvi-fn-value-borrow-shapes "$SA" sla check tests/test_diag_def_lvi_fn_value_borrow_ok.sla

# DEF-VECNEW: an unannotated Vec concretizes its element type on first
# push (i64 for bare integer literals); passing it where Vec<u8> is
# expected must fail loudly with TypeMismatch, while the annotated
# form and the empty-Vec form stay clean.
judge VecNewMixedWidth "TypeMismatch" \
    "$SA" sla check tests/test_error_def_vecnew_mixed_width.sla
judge_ok vecnew-annotated-and-empty "$SA" sla check tests/test_diag_def_vecnew_ok.sla

# DEF-VECNEW-EMPTY: a Vec<infer> binding never concretized in its own
# scope must not flow into a &Vec<T> borrow slot (the callee writes at
# the concrete stride, the caller reads back at the default i64 stride);
# a Vec concretized in its own scope before the borrow stays clean.
# DEF-VECNEW-EMPTY-REOPEN (Muse DM 31363): the rejection moved from the
# borrow call site to the read site — only a read while the binding is
# STILL .infer rejects. Borrow-then-concretize-then-read (tar form)
# stays clean.
judge VecNewEmptyBorrow "TypeMismatch" \
    "$SA" sla check tests/test_error_def_vecnew_empty_borrow.sla
judge_ok vecnew-empty-borrow-ok "$SA" sla check tests/test_diag_def_vecnew_empty_ok.sla
judge_ok vecnew-empty-reopen-ok "$SA" sla check tests/test_diag_def_vecnew_empty_reopen_ok.sla
# DEF-LOOPVEC: a Vec created in a loop body and passed by &Vec to a
# pushing callee, then indexed in the loop scope, must reject at check
# time when never concretized (Vec<infer> reads at i64 stride while the
# callee writes at u8 stride); the annotated form stays clean.
judge LoopVecUnannotated "TypeMismatch" \
    "$SA" sla check tests/test_error_def_loopvec_unannotated.sla
judge_ok loopvec-annotated-ok "$SA" sla check tests/test_diag_def_loopvec_annotated_ok.sla


# D5 (dag): unsigned comparison against literal 0 whose result is
# constant (`u >= 0` always true, `u < 0` always false, and the
# flipped `0 <= u` / `0 > u`) is rejected by the checker.
judge UnsignedZeroComparison-ge "UnsignedZeroComparison" \
    "$SA" sla check tests/test_error_unsigned_ge_zero.sla
judge UnsignedZeroComparison-lt "UnsignedZeroComparison" \
    "$SA" sla check tests/test_error_unsigned_lt_zero.sla
judge UnsignedZeroComparison-le-flipped "UnsignedZeroComparison" \
    "$SA" sla check tests/test_error_unsigned_le_zero_flipped.sla
judge UnsignedZeroComparison-gt-flipped "UnsignedZeroComparison" \
    "$SA" sla check tests/test_error_unsigned_gt_zero_flipped.sla
judge_ok unsigned-zero-legal "$SA" sla check tests/test_diag_unsigned_zero_legal.sla

# BigInt literal (import prescan): an unreachable sla_std import
# whose type is used as a struct literal must report the import
# failure (FileNotFound naming the path), not a SyntaxError at the
# literal's `{`; with the std tree reachable the same literal
# shape must check clean.
judge ImportUnreachableStdLiteral "FileNotFound: sla_std/definitely_missing_zzz.sla" \
    "$SA" sla check tests/neg_import_unreachable_std_literal.sla
judge_ok import-bigint-literal "$SA" sla check tests/test_diag_import_bigint_literal.sla
# B_expr_only: expression-position `Name { ... }` is accepted for any
# name and judged by the checker; head positions keep registry
# disambiguation. An entirely unknown struct name must surface as
# NotAStruct naming the struct, never as a parse SyntaxError.
judge StructLiteralUnknownName "unknown struct" \
    "$SA" sla check tests/test_error_struct_literal_unknown_name.sla
judge_ok struct-literal-heads "$SA" sla check tests/test_diag_struct_literal_heads_ok.sla

# BigInt two-state (RESULT-BIGINT-LIT repro): with the stub sla_std
# reachable from the fixture directory the literal must check clean;
# with no sla_std reachable anywhere the failure must be the import
# error itself (FileNotFound), never the old parse-time
# "found {, expected semicolon" misreport.
judge_ok bigint-literal-pinned "$SA" sla check tests/diagnostics/bigint_expr/repro.sla
# (Run in a mktemp dir outside the repo: any in-repo cwd has the
# repo's own sla_std/ as an ancestor, which would pin the import.)
judge BigIntLiteralUnpinnedImport "FileNotFound" \
    bash -c 'd=$(mktemp -d) && cp tests/diagnostics/bigint_expr_unpinned/repro.sla "$d/" && cd "$d" && env -u SLA_STD_DIR -u SA_STD_DIR "$1" sla check repro.sla' _ "$SA"

# DEF-SLA-FIELD-MOVE-UNTRACKED (SEG93): Rust-style partial moves with
# per-field move tracking. The four Kit minims were rc=0 (silent
# wrong-accepts) at the 45733816 baseline. A moved field is Consumed,
# moving it while a borrow is live is rejected, disjoint siblings stay
# usable, and an unmodelled projection is rejected with a named
# diagnostic rather than accepted silently.
judge FieldMoveBorrowUse "BorrowUseAfterInvalidation" \
    "$SA" sla check tests/test_error_field_move_borrow_a.sla
judge FieldMoveBorrowUseElement "BorrowUseAfterInvalidation" \
    "$SA" sla check tests/test_error_field_move_borrow_a2.sla
judge FieldMoveBorrowUseHeapReuse "BorrowUseAfterInvalidation" \
    "$SA" sla check tests/test_error_field_move_borrow_a3.sla
judge FieldMoveUseAfterMove "UseAfterMove" \
    "$SA" sla check tests/test_error_field_move_use_after.sla
judge FieldMoveUnmodelledPlace "FieldMoveUnmodelledPlace" \
    "$SA" sla check tests/test_error_field_move_unmodelled_place.sla
judge_ok field-move-partial-ok "$SA" sla check tests/test_diag_field_move_partial_ok.sla

# SEG1 (cxxxvii) DEF-SLA-FIELD-MOVE-NOT-TRACKED. The five deterministic
# audit minims, byte-identical copies in tests/test_error_def_cxxxvii_*.sla.
# At base ea98b334 each check/build passed and the binary segfaulted at
# run time; the aggregate-literal path must now feed the place tracker
# and name the moved field path in a UseAfterMove diagnostic.
judge FieldMoveAggregate-plain "UseAfterMove" \
    "$SA" sla check tests/test_error_def_cxxxvii_field_move.sla
judge FieldMoveAggregate-nested "UseAfterMove" \
    "$SA" sla check tests/test_error_def_cxxxvii_nested_field_move.sla
judge FieldMoveAggregate-tuple-element "UseAfterMove" \
    "$SA" sla check tests/test_error_def_cxxxvii_tuple_element_move.sla
judge FieldMoveAggregate-branch-merge "UseAfterMove" \
    "$SA" sla check tests/test_error_def_cxxxvii_field_move_branch_merge.sla
judge FieldMoveAggregate-loop-merge "UseAfterMove" \
    "$SA" sla check tests/test_error_def_cxxxvii_field_move_loop_merge.sla

# SEC-1b (cxxxvii, m67) whole-binding alias. A bare Vec whole-binding let
# is a shallow copy-as-move in both emitters (R1394 correction): one
# VEC_CLONE, zero element clones. The deep-freeing sink then frees the
# source's shared element buffers, so the later read of the source must
# be rejected at check instead of crashing at run time.
judge FieldMoveAggregate-whole-binding-alias "UseAfterMove" \
    "$SA" sla check tests/test_error_def_cxxxvii_whole_binding_alias.sla

# Positive control: the judging frontends must accept a legal program.
judge_ok control-check "$SA" sla check tests/test_diag_control_ok.sla

echo "======================================================"
echo "diag checks: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
