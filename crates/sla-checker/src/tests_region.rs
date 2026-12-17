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
fn empty_clause_is_legal_at_s1() {
    // `@region()` (static-only) is judged for source legality
    // by S2's 006; the S1 clause gate accepts the form.
    expect_ok("@region()\nfn s(a: &String) -> &String { return a; }\n");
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
