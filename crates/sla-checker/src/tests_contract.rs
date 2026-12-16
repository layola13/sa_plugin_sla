//! contract-attr 55859 (S2) tests: predicate legality +
//! typing for `@requires` / `@ensures`.
//!
//! Every negative case fails on the S1 checker (predicates
//! stored verbatim, never judged) and is rejected here with
//! SLA-CONTRACT-003 (predicate illegal) or SLA-CONTRACT-004
//! (`result`/`old` placement). Controls pin the boundary:
//! the requirement's `next` example, stacked conjunction,
//! `len`, `old`, field access, boolean parameters, linear
//! multiplication/division by literal constants, and plain
//! uncontracted functions (zero impact) all stay legal.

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

fn expect_illegal(source: &str) -> Diagnostic {
    let err = check_source(source).expect_err("source must fail check");
    assert_eq!(err.kind, ErrorKind::ContractPredicateIllegal, "{err:?}");
    assert_eq!(err.marker, Some("SLA-CONTRACT-003"), "{err:?}");
    err
}

fn expect_placement(source: &str) -> Diagnostic {
    let err = check_source(source).expect_err("source must fail check");
    assert_eq!(err.kind, ErrorKind::ContractResultOldMisplaced, "{err:?}");
    assert_eq!(err.marker, Some("SLA-CONTRACT-004"), "{err:?}");
    err
}

// -- legal predicates (controls) ------------------------------------------

#[test]
fn requirement_next_example_is_legal() {
    expect_ok(
        "@requires(i < n)\n@ensures(result < n)\nfn next(i: u64, n: u64) -> u64 { return i; }\n",
    );
}

#[test]
fn stacked_attributes_conjoin() {
    expect_ok(
        "@requires(i < n)\n@requires(n < 100)\n@ensures(result <= n)\nfn f(i: u64, n: u64) -> u64 { return i; }\n",
    );
}

#[test]
fn logical_combination_and_negation_are_legal() {
    expect_ok(
        "@requires(i < n && n > 0 && i != 0)\nfn f(i: u64, n: u64) -> u64 { return i; }\n",
    );
    expect_ok("@requires(!flag)\nfn f(flag: bool) -> bool { return flag; }\n");
}

#[test]
fn disjunction_is_rejected_outside_1a() {
    expect_illegal(
        "@requires(i < n || i == 0)\nfn f(i: u64, n: u64) -> u64 { return i; }\n",
    );
}

#[test]
fn boolean_parameter_predicates_are_legal() {
    expect_ok("@requires(flag)\nfn f(flag: bool) -> bool { return flag; }\n");
    expect_ok("@requires(flag == true)\nfn f(flag: bool) -> bool { return flag; }\n");
}

#[test]
fn linear_arithmetic_by_constants_is_legal() {
    expect_ok("@requires(i * 2 + 1 < n)\nfn f(i: u64, n: u64) -> u64 { return i; }\n");
    expect_ok("@requires(i % 2 == 0)\nfn f(i: u64) -> u64 { return i; }\n");
    expect_ok("@requires(i / 4 < n)\nfn f(i: u64, n: u64) -> u64 { return i; }\n");
    expect_ok("@requires(n - i > 0)\nfn f(i: u64, n: u64) -> u64 { return i; }\n");
}

#[test]
fn len_call_is_legal() {
    expect_ok(
        "@requires(len(v) <= n)\nfn f(v: Vec<i32>, n: usize) -> usize { return n; }\n",
    );
    expect_ok(
        "@requires(len(s) < n)\nfn f(s: String, n: usize) -> usize { return n; }\n",
    );
}

#[test]
fn len_field_on_string_is_legal() {
    expect_ok("@requires(s.len < n)\nfn f(s: String, n: u64) -> u64 { return n; }\n");
}

#[test]
fn old_snapshot_is_legal_in_ensures() {
    expect_ok(
        "@requires(i < 100)\n@ensures(result == old(i) + 1)\nfn f(i: u64) -> u64 { return i + 1; }\n",
    );
}

#[test]
fn field_access_is_legal() {
    expect_ok(
        "struct S { x: u64 }\n@requires(s.x < n)\nfn f(s: S, n: u64) -> u64 { return n; }\n",
    );
    expect_ok(
        "struct S { x: u64 }\n@ensures(result.x >= old(s.x))\nfn f(s: S) -> S { return s; }\n",
    );
}

#[test]
fn uncontracted_function_is_untouched() {
    expect_ok("fn f(i: u64) -> u64 { return i; }\n");
}

// -- placement (SLA-CONTRACT-004) ------------------------------------------

#[test]
fn result_in_requires_is_placement_error() {
    let err = expect_placement(
        "@requires(result < n)\nfn f(i: u64, n: u64) -> u64 { return i; }\n",
    );
    assert!(err.message.contains("line 1"), "{err:?}");
}

#[test]
fn old_in_requires_is_placement_error() {
    expect_placement("@requires(old(i) < n)\nfn f(i: u64, n: u64) -> u64 { return i; }\n");
}

#[test]
fn result_inside_old_is_placement_error() {
    expect_placement("@ensures(old(result) == result)\nfn f(i: u64) -> u64 { return i; }\n");
}

// -- predicate illegality (SLA-CONTRACT-003) --------------------------------

#[test]
fn runtime_tier_is_rejected_in_1a() {
    let err = expect_illegal(
        "@requires(runtime, i < n)\nfn f(i: u64, n: u64) -> u64 { return i; }\n",
    );
    assert!(err.message.contains("runtime"), "{err:?}");
}

#[test]
fn undeclared_name_is_rejected() {
    let err = expect_illegal("@requires(i < m)\nfn f(i: u64, n: u64) -> u64 { return i; }\n");
    assert!(err.message.contains("`m`"), "{err:?}");
}

#[test]
fn arbitrary_call_is_rejected() {
    expect_illegal("@requires(g(i) < n)\nfn f(i: u64, n: u64) -> u64 { return i; }\n");
}

#[test]
fn non_linear_multiplication_is_rejected() {
    expect_illegal("@requires(i * n < 10)\nfn f(i: u64, n: u64) -> u64 { return i; }\n");
}

#[test]
fn division_by_variable_or_zero_is_rejected() {
    expect_illegal("@requires(i / n < 2)\nfn f(i: u64, n: u64) -> u64 { return i; }\n");
    expect_illegal("@requires(i / 0 < 2)\nfn f(i: u64) -> u64 { return i; }\n");
}

#[test]
fn float_literal_is_rejected() {
    expect_illegal("@requires(i < 1.5)\nfn f(i: u64) -> u64 { return i; }\n");
}

#[test]
fn mixed_integer_widths_are_rejected() {
    expect_illegal("@requires(i < n)\nfn f(i: u32, n: u64) -> u64 { return n; }\n");
}

#[test]
fn literal_outside_width_is_rejected() {
    expect_illegal("@requires(x < 300)\nfn f(x: u8) -> u8 { return x; }\n");
}

#[test]
fn non_boolean_predicate_is_rejected() {
    expect_illegal("@requires(i + n)\nfn f(i: u64, n: u64) -> u64 { return i; }\n");
    expect_illegal("@ensures(result)\nfn f(i: u64) -> u64 { return i; }\n");
}

#[test]
fn logical_operator_on_integers_is_rejected() {
    expect_illegal("@requires(i && n)\nfn f(i: u64, n: u64) -> u64 { return i; }\n");
}

#[test]
fn len_of_integer_is_rejected() {
    expect_illegal("@requires(len(i) < n)\nfn f(i: u64, n: u64) -> u64 { return i; }\n");
}

#[test]
fn indexing_is_rejected() {
    expect_illegal(
        "@requires(buf[0] < n)\nfn f(buf: Vec<u64>, n: u64) -> u64 { return n; }\n",
    );
}

#[test]
fn cast_is_rejected() {
    expect_illegal("@requires(i as u32 < n)\nfn f(i: u64, n: u64) -> u64 { return i; }\n");
}

#[test]
fn nested_old_is_rejected() {
    expect_illegal("@ensures(old(old(i)) == result)\nfn f(i: u64) -> u64 { return i; }\n");
}

#[test]
fn unknown_field_is_rejected() {
    expect_illegal(
        "struct S { x: u64 }\n@requires(s.y < n)\nfn f(s: S, n: u64) -> u64 { return n; }\n",
    );
}

#[test]
fn string_equality_is_rejected() {
    expect_illegal("@requires(s == \"x\")\nfn f(s: String) -> u64 { return 0; }\n");
}

#[test]
fn diagnostic_names_attribute_line() {
    let err = expect_illegal(
        "fn g() -> u64 { return 0; }\n@requires(i < m)\nfn f(i: u64) -> u64 { return i; }\n",
    );
    assert!(err.message.contains("line 2"), "{err:?}");
    assert!(err.message.contains("@requires"), "{err:?}");
}

// -- S4b: two-point structured diagnostics + JSON --------------------------

#[test]
fn s4b_requires_unproven_carries_contract_and_call_site_points() {
    let err = check_source(
        "@requires(x > 0)\nfn g(x: i64) -> i64 { return x; }\nfn f(y: i64) -> i64 { return g(y); }\n",
    )
    .expect_err("unproven @requires must fail");
    assert_eq!(err.marker, Some("SLA-CONTRACT-001"), "{err:?}");
    assert_eq!(
        err.points
            .iter()
            .map(|p| (p.role, p.line))
            .collect::<Vec<_>>(),
        vec![("contract", 1), ("call-site", 3)],
        "{err:?}"
    );
    let json = err.to_json();
    assert!(json.contains("\"code\":\"SLA-CONTRACT-001\""), "{json}");
    assert!(json.contains("\"role\":\"call-site\",\"line\":3"), "{json}");
    assert!(json.contains("\"hint\":\"guard the call"), "{json}");
}

#[test]
fn s4b_ensures_unproven_carries_contract_and_exit_points() {
    let err = check_source("@ensures(result > 0)\nfn f(x: i64) -> i64 { return x; }\n")
        .expect_err("unproven @ensures must fail");
    assert_eq!(err.marker, Some("SLA-CONTRACT-002"), "{err:?}");
    assert_eq!(
        err.points
            .iter()
            .map(|p| (p.role, p.line))
            .collect::<Vec<_>>(),
        vec![("contract", 1), ("exit", 2)],
        "{err:?}"
    );
    let json = err.to_json();
    assert!(json.contains("\"code\":\"SLA-CONTRACT-002\""), "{json}");
    assert!(json.contains("\"role\":\"exit\",\"line\":2"), "{json}");
}

#[test]
fn s4b_predicate_illegal_carries_contract_point_and_hint() {
    let err = expect_illegal(
        "@requires(i < n || i == 0)\nfn f(i: u64, n: u64) -> u64 { return i; }\n",
    );
    assert_eq!(
        err.points
            .iter()
            .map(|p| (p.role, p.line))
            .collect::<Vec<_>>(),
        vec![("contract", 1)],
        "{err:?}"
    );
    assert!(err.hint().is_some(), "{err:?}");
    let json = err.to_json();
    assert!(json.contains("\"code\":\"SLA-CONTRACT-003\""), "{json}");
    assert!(json.contains("\"points\":[{\"role\":\"contract\",\"line\":1}]"), "{json}");
}
