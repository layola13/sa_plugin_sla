//! region-p3 58457 (S1) tests: `@region(...)` clause legality
//! (design §2.3, codes 001/002/005).
//!
//! Every negative case parses and would pass the pre-S1
//! checker (the clause was not judged at all); each is
//! rejected here at the attribute line with its stable
//! SLA-REGION code. Controls pin the boundary: plain ties,
//! `name.*` on a carrier, the empty clause, stacking with
//! `@requires`, and clause-less functions (zero tightening)
//! all stay legal. Definition-point source checks (003/006)
//! and call-site escape (004) are S2 and deliberately not
//! judged here.

use crate::checker::Checker;
use crate::diag::{Diagnostic, ErrorKind};
use sla_ast::node::Node;

fn check_source(source: &str) -> Result<(), Diagnostic> {
    let root = sla_parser::parse_program(source).expect("source must parse");
    let Node::Program(program) = &root else {
        panic!("parser root must be a Program node");
    };
    let mut checker = Checker::new();
    checker.check_program(program)
}

fn expect_ok(source: &str) {
    let result = check_source(source);
    assert!(result.is_ok(), "{result:?}");
}

fn expect_region(source: &str, kind: ErrorKind, code: &'static str) -> Diagnostic {
    let err = check_source(source).expect_err("source must fail check");
    assert_eq!(err.kind, kind, "{err:?}");
    assert_eq!(err.marker, Some(code), "{err:?}");
    err
}

// -- legal clauses (controls) ----------------------------------------------

#[test]
fn plain_tie_is_legal() {
    expect_ok("@region(a)\nfn first(a: &String) -> &String { return a; }\n");
}

#[test]
fn deref_tie_on_carrier_is_legal() {
    expect_ok("@region(b.*)\nfn pick(b: &String) -> &String { return b; }\n");
}

#[test]
fn multi_tie_is_legal() {
    expect_ok(
        "@region(a, b.*)\nfn pick(a: &String, b: &String) -> &String { return a; }\n",
    );
}

#[test]
fn empty_clause_param_return_is_006_at_s2() {
    // S1 accepted the form; S2's 006 judges the source: a
    // parameter borrow is not static data.
    expect_region(
        "@region()\nfn s(a: &String) -> &String { return a; }\n",
        ErrorKind::RegionStaticTie,
        "SLA-REGION-006",
    );
}

#[test]
fn region_stacks_with_requires() {
    expect_ok(
        "@requires(n > 0)\n@region(a)\nfn f(a: &String, n: u64) -> &String { return a; }\n",
    );
}

#[test]
fn no_clause_keeps_current_semantics() {
    expect_ok("fn first(a: &String) -> &String { return a; }\n");
}

#[test]
fn slice_return_carries_borrow() {
    expect_ok("@region(a)\nfn view(a: [u8]) -> [u8] { return a; }\n");
}

// -- SLA-REGION-001: clause on a non-borrow return --------------------------

#[test]
fn region_on_scalar_return_is_001() {
    let err = expect_region(
        "@region(a)\nfn f(a: &String) -> u64 { return 1; }\n",
        ErrorKind::RegionNonBorrowReturn,
        "SLA-REGION-001",
    );
    assert_eq!(err.points.len(), 1, "{err:?}");
    assert_eq!(err.points[0].role, "contract");
    assert_eq!(err.points[0].line, 1);
}

#[test]
fn region_001_json_carries_code_and_point() {
    let err = expect_region(
        "@region(a)\nfn f(a: &String) -> u64 { return 1; }\n",
        ErrorKind::RegionNonBorrowReturn,
        "SLA-REGION-001",
    );
    let json = err.to_json();
    assert!(json.contains("\"code\":\"SLA-REGION-001\""), "{json}");
    assert!(json.contains("\"role\":\"contract\""), "{json}");
}

// -- SLA-REGION-002: undeclared / by-value item -----------------------------

#[test]
fn undeclared_item_is_002() {
    expect_region(
        "@region(z)\nfn f(a: &String) -> &String { return a; }\n",
        ErrorKind::RegionItemUntieable,
        "SLA-REGION-002",
    );
}

#[test]
fn by_value_item_is_002() {
    expect_region(
        "@region(n)\nfn f(a: &String, n: u64) -> &String { return a; }\n",
        ErrorKind::RegionItemUntieable,
        "SLA-REGION-002",
    );
}

// -- SLA-REGION-005: malformed clause ---------------------------------------

#[test]
fn duplicate_item_is_005() {
    expect_region(
        "@region(a, a)\nfn f(a: &String) -> &String { return a; }\n",
        ErrorKind::RegionClauseMalformed,
        "SLA-REGION-005",
    );
}

#[test]
fn deref_on_value_param_is_005() {
    expect_region(
        "@region(n.*)\nfn f(a: &String, n: u64) -> &String { return a; }\n",
        ErrorKind::RegionClauseMalformed,
        "SLA-REGION-005",
    );
}

#[test]
fn item_past_fifteenth_param_is_005() {
    // `a` is parameter 16 (index 15): one past the design cap.
    let params = (0..15)
        .map(|i| format!("p{i}: u64"))
        .collect::<Vec<_>>()
        .join(", ");
    let src = format!(
        "@region(a)\nfn f({params}, a: &String) -> &String {{ return a; }}\n"
    );
    expect_region(&src, ErrorKind::RegionClauseMalformed, "SLA-REGION-005");
}

#[test]
fn fifteenth_param_is_still_tieable() {
    // `a` is parameter 15 (index 14): inside the cap.
    let params = (0..14)
        .map(|i| format!("p{i}: u64"))
        .collect::<Vec<_>>()
        .join(", ");
    let src = format!(
        "@region(a)\nfn f({params}, a: &String) -> &String {{ return a; }}\n"
    );
    expect_ok(&src);
}

// -- S2: SLA-REGION-003 definition-point ties (probe R3/R4) ----------------

#[test]
fn local_tie_is_003() {
    // Probe R3: the return borrow roots at a local, not at
    // the contract item.
    let err = expect_region(
        "@region(a)\nfn bad(a: &String) -> &String {\n    let local: String = \"y\";\n    return &local;\n}\n",
        ErrorKind::RegionReturnTie,
        "SLA-REGION-003",
    );
    // S4 two points: contract line + exit line.
    assert_eq!(err.points.len(), 2, "{err:?}");
    assert_eq!(err.points[0].role, "contract");
    assert_eq!(err.points[0].line, 1);
    assert_eq!(err.points[1].role, "exit");
    assert_eq!(err.points[1].line, 4);
}

#[test]
fn unlisted_param_tie_is_003() {
    expect_region(
        "@region(a)\nfn f(a: &String, b: &String) -> &String { return b; }\n",
        ErrorKind::RegionReturnTie,
        "SLA-REGION-003",
    );
}

#[test]
fn field_projection_needs_deref_item() {
    // Probe R4: `&b.s` crosses into data behind the carrier.
    expect_region(
        "struct Pair { s: String }\n@region(b)\nfn bad_plain(b: &Pair) -> &String { return &b.s; }\n",
        ErrorKind::RegionReturnTie,
        "SLA-REGION-003",
    );
    expect_ok(
        "struct Pair { s: String }\n@region(b.*)\nfn ok_deref(b: &Pair) -> &String { return &b.s; }\n",
    );
}

#[test]
fn index_projection_is_plain_tier() {
    // Probe R1 shape: `&a[0]` is the direct borrow tier.
    expect_ok(
        "@region(a)\nfn first(a: &Vec<String>) -> &String { return &a[0]; }\n",
    );
}

#[test]
fn static_return_under_nonempty_clause_is_003() {
    expect_region(
        "const GREETING: String = \"lit\";\n@region(a)\nfn f(a: &String) -> &String { return &GREETING; }\n",
        ErrorKind::RegionReturnTie,
        "SLA-REGION-003",
    );
}

#[test]
fn tail_form_local_tie_is_003() {
    expect_region(
        "@region(a)\nfn bad(a: &String) -> &String {\n    let local: String = \"y\";\n    &local\n}\n",
        ErrorKind::RegionReturnTie,
        "SLA-REGION-003",
    );
}

#[test]
fn forwarding_through_tied_call_is_legal() {
    expect_ok(
        "@region(a)\nfn first(a: &Vec<String>) -> &String { return &a[0]; }\n@region(a)\nfn fwd(a: &Vec<String>) -> &String { return first(a); }\n",
    );
}

#[test]
fn forwarding_to_unlisted_param_is_003() {
    expect_region(
        "@region(a)\nfn first(a: &Vec<String>) -> &String { return &a[0]; }\n@region(a)\nfn fwd(a: &Vec<String>, b: &Vec<String>) -> &String { return first(b); }\n",
        ErrorKind::RegionReturnTie,
        "SLA-REGION-003",
    );
}

// -- S2: SLA-REGION-006 static-only clause (probe R6) -----------------------

#[test]
fn static_literal_return_is_legal() {
    // Static data: a top-level const (global frame) — the
    // checker has no literal-to-borrow return refinement.
    expect_ok(
        "const GREETING: String = \"lit\";\n@region()\nfn ok_static() -> &String { return &GREETING; }\n",
    );
}

#[test]
fn local_string_return_is_006() {
    expect_region(
        "@region()\nfn bad_static() -> &String {\n    let s: String = \"z\";\n    return &s;\n}\n",
        ErrorKind::RegionStaticTie,
        "SLA-REGION-006",
    );
}

// -- S2: SLA-REGION-004 call-site escape (probes R5/R8) ---------------------

#[test]
fn arena_root_result_return_is_004() {
    // Probe R5.
    let err = expect_region(
        "@region(a)\nfn first(a: &Vec<String>) -> &String { return &a[0]; }\nfn bad_escape() -> &String {\n    arena {\n        let v: Vec<String> = Vec::new();\n        return first(&v);\n    }\n}\n",
        ErrorKind::RegionCallEscape,
        "SLA-REGION-004",
    );
    assert_eq!(err.points.len(), 2, "{err:?}");
    assert_eq!(err.points[0].role, "contract");
    assert_eq!(err.points[1].role, "exit");
}

#[test]
fn multi_item_shortest_is_004() {
    // Probe R8: tied to both an outer local and an arena
    // root; the arena domain is the shortest.
    expect_region(
        "@region(a, b)\nfn pick(a: &Vec<String>, b: &Vec<String>) -> &String { return &b[0]; }\nfn bad_multi() -> &String {\n    let outer: Vec<String> = Vec::new();\n    arena {\n        let inner: Vec<String> = Vec::new();\n        return pick(&outer, &inner);\n    }\n}\n",
        ErrorKind::RegionCallEscape,
        "SLA-REGION-004",
    );
}

#[test]
fn tied_result_used_inside_domain_is_legal() {
    expect_ok(
        "@region(a)\nfn first(a: &Vec<String>) -> &String { return &a[0]; }\nfn use_it() -> i32 {\n    arena {\n        let v: Vec<String> = Vec::new();\n        v.push(format(\"x\"));\n        if len(first(&v)) != 1 { return 1; };\n        return 0;\n    }\n}\n",
    );
}

#[test]
fn tied_result_stored_out_is_004() {
    expect_region(
        "@region(a)\nfn first(a: &Vec<String>) -> &String { return &a[0]; }\nfn bad() -> i32 {\n    let outer: Vec<String> = Vec::new();\n    let out: &String = first(&outer);\n    arena {\n        let v: Vec<String> = Vec::new();\n        out = first(&v);\n    }\n    return 0;\n}\n",
        ErrorKind::RegionCallEscape,
        "SLA-REGION-004",
    );
}

#[test]
fn param_tied_forwarding_is_legal() {
    // Caller-owned roots: returning a result tied only to
    // parameters stays inside the caller's domain.
    expect_ok(
        "@region(a, b)\nfn pick(a: &Vec<String>, b: &Vec<String>) -> &String { return &b[0]; }\n@region(a, b)\nfn fwd(a: &Vec<String>, b: &Vec<String>) -> &String { return pick(a, b); }\n",
    );
}

#[test]
fn unannotated_callee_keeps_current_semantics() {
    // cand-only=0 pin: without a clause on the callee, the
    // arena return shape checks exactly as before P3.
    expect_ok(
        "fn first(a: &Vec<String>) -> &String { return &a[0]; }\nfn caller() -> &String {\n    arena {\n        let v: Vec<String> = Vec::new();\n        return first(&v);\n    }\n}\n",
    );
}

#[test]
fn extern_contract_region_ties_call_site() {
    // .sai modularity: an extern contract's clause ties the
    // call result without a callee body.
    let root = sla_parser::parse_program(
        "fn bad_escape() -> &String {\n    arena {\n        let v: Vec<String> = Vec::new();\n        return ext_first(&v);\n    }\n}\n",
    )
    .expect("source must parse");
    let Node::Program(program) = &root else {
        panic!("parser root must be a Program node");
    };
    let mut checker = Checker::new();
    let mut sig = crate::check_overload3::extern_sig_from_parts(
        &[(
            "a".to_string(),
            "&Vec<String>".to_string(),
            true,
            false,
            false,
        )],
        "&String",
        false,
        false,
    );
    sig.region = Some(sla_ast::decls::RegionClause {
        items: vec![sla_ast::decls::RegionItem {
            param: "a".to_string(),
            deref: false,
        }],
        line: 1,
    });
    checker
        .register_extern_contract("ext_first", sig)
        .expect("extern registration");
    let err = checker
        .check_program(program)
        .expect_err("source must fail check");
    assert_eq!(err.kind, ErrorKind::RegionCallEscape, "{err:?}");
    assert_eq!(err.marker, Some("SLA-REGION-004"), "{err:?}");
}

// -- S3: region_promote (design §3, probes P1-P6 + X2) ----------------------

fn expect_kind(source: &str, kind: ErrorKind) -> Diagnostic {
    let err = check_source(source).expect_err("source must fail check");
    assert_eq!(err.kind, kind, "{err:?}");
    err
}

#[test]
fn promote_return_is_legal() {
    // Probe P1: the promoted value may be returned.
    expect_ok(
        "fn ok_promote() -> Vec<String> {\n    arena {\n        let v: Vec<String> = Vec::new();\n        v.push(format(\"x\"));\n        return region_promote(v);\n    }\n}\n",
    );
}

#[test]
fn promote_binding_return_is_legal() {
    expect_ok(
        "fn ok_promote() -> Vec<String> {\n    arena {\n        let v: Vec<String> = Vec::new();\n        let w = region_promote(v);\n        return w;\n    }\n}\n",
    );
}

#[test]
fn promote_stored_out_is_legal() {
    expect_ok(
        "fn ok_promote() -> Vec<String> {\n    let out: Vec<String> = Vec::new();\n    arena {\n        let v: Vec<String> = Vec::new();\n        out = region_promote(v);\n    }\n    return out;\n}\n",
    );
}

#[test]
fn promote_nested_two_levels_is_legal() {
    // Probe P4: two promotes lift inner -> outer -> ordinary.
    expect_ok(
        "fn ok_promote_nested() -> Vec<String> {\n    arena {\n        arena {\n            let v: Vec<String> = Vec::new();\n            let mid = region_promote(v);\n            return region_promote(mid);\n        }\n    }\n}\n",
    );
}

#[test]
fn promote_once_from_nested_return_escapes() {
    // One promote from the inner domain lands in the outer
    // arena domain; returning it escapes that domain.
    expect_kind(
        "fn bad() -> Vec<String> {\n    arena {\n        arena {\n            let v: Vec<String> = Vec::new();\n            return region_promote(v);\n        }\n    }\n}\n",
        ErrorKind::ArenaEscape,
    );
}

#[test]
fn promote_banned_temporary_is_102() {
    // Probe P2 (temporary form): the type closure reaches a
    // banned class; no root exists, so the call-site point
    // stands alone.
    let err = expect_region(
        "struct Holder { b: Box<i32> }\nfn bad() -> i32 {\n    arena {\n        let w = region_promote(Holder { b: Box::new(1) });\n    }\n    return 0;\n}\n",
        ErrorKind::RegionPromoteBanned,
        "SLA-REGION-102",
    );
    assert_eq!(err.points.len(), 1, "{err:?}");
    assert_eq!(err.points[0].role, "call-site");
}

#[test]
fn promote_banned_root_is_arena_unsafe_first() {
    // Probe P2 (root form): the root gate rejects a banned
    // root at its defining let, before promote runs.
    expect_kind(
        "fn bad() -> i32 {\n    arena {\n        let m: HashMap<String, i32> = HashMap::new();\n        let w = region_promote(m);\n    }\n    return 0;\n}\n",
        ErrorKind::ArenaUnsafe,
    );
}

#[test]
fn promote_borrow_source_is_103() {
    // Probe P3.
    let err = expect_region(
        "fn bad() -> i32 {\n    arena {\n        let v: Vec<String> = Vec::new();\n        let w = region_promote(&v);\n    }\n    return 0;\n}\n",
        ErrorKind::RegionPromoteBorrowSource,
        "SLA-REGION-103",
    );
    assert_eq!(err.points.len(), 1, "{err:?}");
    assert_eq!(err.points[0].role, "call-site");
}

#[test]
fn promote_ordinary_source_is_103() {
    expect_region(
        "fn bad() -> i32 {\n    let v: Vec<String> = Vec::new();\n    arena {\n        let w = region_promote(v);\n    }\n    return 0;\n}\n",
        ErrorKind::RegionPromoteBorrowSource,
        "SLA-REGION-103",
    );
}

#[test]
fn promote_source_reuse_is_use_after_move() {
    // Probe P5: promote consumes the source binding.
    expect_kind(
        "fn bad() -> i32 {\n    arena {\n        let v: Vec<String> = Vec::new();\n        let w = region_promote(v);\n        let n = len(v);\n    }\n    return 0;\n}\n",
        ErrorKind::UseAfterMove,
    );
}

#[test]
fn promote_outside_arena_is_101() {
    // Probe P6.
    let err = expect_region(
        "fn bad() -> i32 {\n    let v: Vec<String> = Vec::new();\n    let w = region_promote(v);\n    return 0;\n}\n",
        ErrorKind::RegionPromoteNoDomain,
        "SLA-REGION-101",
    );
    assert_eq!(err.points.len(), 1, "{err:?}");
    assert_eq!(err.points[0].role, "call-site");
    assert_eq!(err.points[0].line, 3);
}

#[test]
fn promote_moved_back_in_is_104() {
    let err = expect_region(
        "fn bad() -> i32 {\n    arena {\n        let v: Vec<String> = Vec::new();\n        let w = region_promote(v);\n        arena {\n            let x = w;\n        }\n    }\n    return 0;\n}\n",
        ErrorKind::RegionPromoteDirection,
        "SLA-REGION-104",
    );
    assert_eq!(err.points[0].role, "promote");
    assert_eq!(err.points[0].line, 4);
    // S4: the move point carries the let statement's line
    // (an identifier value has no line of its own).
    assert_eq!(err.points.len(), 2, "{err:?}");
    assert_eq!(err.points[1].role, "move");
    assert_eq!(err.points[1].line, 6);
}

#[test]
fn promote_stored_back_in_is_104() {
    let err = expect_region(
        "fn bad() -> i32 {\n    arena {\n        let v: Vec<String> = Vec::new();\n        let w = region_promote(v);\n        arena {\n            let u: Vec<String> = Vec::new();\n            u = w;\n        }\n    }\n    return 0;\n}\n",
        ErrorKind::RegionPromoteDirection,
        "SLA-REGION-104",
    );
    assert_eq!(err.points.len(), 2, "{err:?}");
    assert_eq!(err.points[0].role, "promote");
    assert_eq!(err.points[0].line, 4);
    assert_eq!(err.points[1].role, "move");
    assert_eq!(err.points[1].line, 7);
}

#[test]
fn promote_rename_transfer_is_legal() {
    // A same-frame rename carries the promotion with it.
    expect_ok(
        "fn ok() -> Vec<String> {\n    arena {\n        let v: Vec<String> = Vec::new();\n        let w = region_promote(v);\n        let x = w;\n        return x;\n    }\n}\n",
    );
}

#[test]
fn promote_to_outer_arena_stored_out_escapes() {
    expect_kind(
        "fn bad() -> i32 {\n    let out: Vec<String> = Vec::new();\n    arena {\n        arena {\n            let v: Vec<String> = Vec::new();\n            let w = region_promote(v);\n            out = w;\n        }\n    }\n    return 0;\n}\n",
        ErrorKind::ArenaEscape,
    );
}

#[test]
fn promote_after_region_contract_is_legal() {
    // Probe X2: a borrow tied by @region to a promoted
    // value follows the promoted (outer) domain.
    expect_ok(
        "@region(a)\nfn first(a: &Vec<String>) -> &String {\n    return &a[0];\n}\nfn arena_promoted() -> Vec<String> {\n    arena {\n        let v: Vec<String> = Vec::new();\n        v.push(format(\"x\"));\n        return region_promote(v);\n    }\n}\nfn ok_after_promote() -> i32 {\n    let w = arena_promoted();\n    let s = first(&w);\n    if len(s) != 1 { return 1; };\n    return 0;\n}\n",
    );
}

#[test]
fn promote_struct_and_option_are_legal() {
    expect_ok(
        "struct Pair { s: String }\nfn ok_pair() -> Pair {\n    arena {\n        let p: Pair = Pair { s: format(\"x\") };\n        return region_promote(p);\n    }\n}\nfn ok_opt() -> Option<String> {\n    arena {\n        let o: Option<String> = Some(format(\"x\"));\n        return region_promote(o);\n    }\n}\n",
    );
}

#[test]
fn promote_scalar_is_legal() {
    expect_ok(
        "fn ok() -> i32 {\n    arena {\n        let n: i32 = 3;\n        let m = region_promote(n);\n        if m != 3 { return 1; };\n        return 0;\n    }\n}\n",
    );
}

#[test]
fn promote_arity_is_invalid_args() {
    expect_kind(
        "fn bad() -> i32 {\n    arena {\n        let v: Vec<String> = Vec::new();\n        let w = region_promote(v, v);\n    }\n    return 0;\n}\n",
        ErrorKind::InvalidArgsCount,
    );
}

#[test]
fn promote_name_cannot_be_shadowed() {
    // The builtin arm wins over a user function of the same
    // name (name-special block discipline).
    expect_region(
        "fn region_promote(x: i32) -> i32 { return x; }\nfn f() -> i32 { return region_promote(1); }\n",
        ErrorKind::RegionPromoteNoDomain,
        "SLA-REGION-101",
    );
}
