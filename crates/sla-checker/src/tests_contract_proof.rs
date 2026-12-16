//! contract-attr 55859 (S3) tests: 1A static proof.
//!
//! Positive cases are proved end-to-end (ensures per exit,
//! requires per call site, overflow per evaluated operation).
//! Negative cases fail on the S2 checker (predicates judged
//! legal, never proved) and are rejected here with
//! SLA-CONTRACT-001 / -002 / -005.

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

fn expect_code(source: &str, kind: ErrorKind, marker: &'static str) -> Diagnostic {
    let err = check_source(source).expect_err("source must fail check");
    assert_eq!(err.kind, kind, "{err:?}");
    assert_eq!(err.marker, Some(marker), "{err:?}");
    err
}

// -- ensures proved --------------------------------------------------------

#[test]
fn ring_buffer_next_is_proved() {
    expect_ok(
        "@requires(i < n)\n@ensures(result < n)\nfn next(i: u64, n: u64) -> u64 { return (i + 1) % n; }\n",
    );
}

#[test]
fn identity_ensures_is_proved() {
    expect_ok(
        "@requires(i < n)\n@ensures(result < n)\nfn f(i: u64, n: u64) -> u64 { return i; }\n",
    );
}

#[test]
fn branch_exits_are_proved_per_path() {
    expect_ok(
        "@requires(i < n)\n@ensures(result <= n)\nfn f(i: u64, n: u64) -> u64 { if i + 1 < n { return i + 1; } else { return n; }; }\n",
    );
}

#[test]
fn bounded_increment_is_proved() {
    expect_ok(
        "@requires(i < 100)\n@ensures(result == old(i) + 1)\nfn f(i: u64) -> u64 { return i + 1; }\n",
    );
}

#[test]
fn len_bound_transfers() {
    expect_ok(
        "@requires(len(v) <= n)\n@ensures(result <= n)\nfn f(v: Vec<u64>, n: usize) -> usize { return len(v); }\n",
    );
}

#[test]
fn ne_context_is_proved() {
    expect_ok(
        "@requires(i != n)\n@ensures(result != n)\nfn f(i: u64, n: u64) -> u64 { return i; }\n",
    );
}

#[test]
fn field_ensures_is_proved() {
    expect_ok(
        "struct S { x: u64 }\n@ensures(result.x >= old(s.x))\nfn f(s: S) -> S { return s; }\n",
    );
}

#[test]
fn local_binding_flows() {
    expect_ok(
        "@requires(i < n)\n@ensures(result < n)\nfn f(i: u64, n: u64) -> u64 { let j = i; return j; }\n",
    );
}

// -- ensures unproved (SLA-CONTRACT-002) ------------------------------------

#[test]
fn false_ensures_is_rejected() {
    let err = expect_code(
        "@requires(i < n)\n@ensures(result < n)\nfn f(i: u64, n: u64) -> u64 { return n; }\n",
        ErrorKind::ContractEnsuresUnproven,
        "SLA-CONTRACT-002",
    );
    assert!(err.message.contains("line 2"), "{err:?}");
}

#[test]
fn unbounded_increment_overflows() {
    // The i+1 wraparound hunter: no bound on i, so neither the
    // body operation nor the ensures subterm is in width.
    expect_code(
        "@ensures(result == old(i) + 1)\nfn f(i: u64) -> u64 { return i + 1; }\n",
        ErrorKind::ContractEnsuresUnproven,
        "SLA-CONTRACT-002",
    );
}

#[test]
fn ensures_without_requires_is_rejected() {
    expect_code(
        "@ensures(result < n)\nfn f(i: u64, n: u64) -> u64 { return i; }\n",
        ErrorKind::ContractEnsuresUnproven,
        "SLA-CONTRACT-002",
    );
}

#[test]
fn loop_body_ensures_is_rejected() {
    expect_code(
        "@ensures(result < 10)\nfn f(i: u64) -> u64 { let j = i; while j < 5 { j = j + 1; } return j; }\n",
        ErrorKind::ContractEnsuresUnproven,
        "SLA-CONTRACT-002",
    );
}

#[test]
fn one_bad_branch_is_rejected() {
    expect_code(
        "@requires(i < n)\n@ensures(result < n)\nfn f(i: u64, n: u64) -> u64 { if i == 0 { return n; } else { return i; }; }\n",
        ErrorKind::ContractEnsuresUnproven,
        "SLA-CONTRACT-002",
    );
}

// -- call-site requires (SLA-CONTRACT-001) ----------------------------------

#[test]
fn guarded_call_is_proved() {
    expect_ok(
        "@requires(i < n)\nfn g(i: u64, n: u64) -> u64 { return i; }\nfn c(i: u64, n: u64) -> u64 { if i < n { return g(i, n); } else { return 0; }; }\n",
    );
}

#[test]
fn caller_requires_transfers() {
    expect_ok(
        "@requires(i < n)\nfn g(i: u64, n: u64) -> u64 { return i; }\n@requires(i < n)\nfn c(i: u64, n: u64) -> u64 { return g(i, n); }\n",
    );
}

#[test]
fn unguarded_call_is_rejected() {
    let err = expect_code(
        "@requires(i < n)\nfn g(i: u64, n: u64) -> u64 { return i; }\nfn c(i: u64, n: u64) -> u64 { return g(i, n); }\n",
        ErrorKind::ContractRequiresUnproven,
        "SLA-CONTRACT-001",
    );
    assert!(err.message.contains("line 1"), "{err:?}");
    assert!(err.message.contains("`c`"), "{err:?}");
}

#[test]
fn constant_call_is_proved() {
    expect_ok(
        "@requires(i < n)\nfn g(i: u64, n: u64) -> u64 { return i; }\nfn c() -> u64 { return g(3, 10); }\n",
    );
}

#[test]
fn callee_ensures_chains() {
    expect_ok(
        "@requires(i < n)\n@ensures(result < n)\nfn g(i: u64, n: u64) -> u64 { return i; }\n@requires(i < n)\n@ensures(result < n)\nfn c(i: u64, n: u64) -> u64 { return g(i, n); }\n",
    );
}

#[test]
fn call_in_loop_needs_invariant_free_proof() {
    expect_code(
        "@requires(i < n)\nfn g(i: u64, n: u64) -> u64 { return i; }\nfn c(i: u64, n: u64) -> u64 { let j = i; while j < 100 { j = g(j, n); } return j; }\n",
        ErrorKind::ContractRequiresUnproven,
        "SLA-CONTRACT-001",
    );
}

// -- recursion (SLA-CONTRACT-005) --------------------------------------------

#[test]
fn recursive_contracted_function_is_rejected() {
    expect_code(
        "@requires(i < 10)\n@ensures(result < 10)\nfn f(i: u64) -> u64 { return f(i); }\n",
        ErrorKind::ContractRecursive,
        "SLA-CONTRACT-005",
    );
}

#[test]
fn mutual_recursion_is_rejected() {
    expect_code(
        "@requires(i < 10)\nfn f(i: u64) -> u64 { return g(i); }\nfn g(i: u64) -> u64 { return f(i); }\n",
        ErrorKind::ContractRecursive,
        "SLA-CONTRACT-005",
    );
}

#[test]
fn uncontracted_recursion_is_untouched() {
    expect_ok("fn f(i: u64) -> u64 { return f(i); }\n");
}
