//! frozen-p1 58861 (S1) tests: `freeze(^x)` and the zero-alias
//! gate (design §3-§5, codes SLA-FROZEN-001/003/004/006).
//!
//! Probe map: F1 (basic freeze + copy + projection reads),
//! F2 (001 over the three ledgers), F5 (source consumed), F7
//! (closure captures), F8 (container element borrows), plus
//! 003/004/006 forms, the G7 call-result carry, the R1
//! return-gate expansion (muse 58916), and no-frozen behavior
//! pins (holder rows are freeze-only: pre-P1 borrow discipline
//! is unchanged). Write gates on frozen values (002) and
//! spawn/chan sharing (005) are S2 and deliberately not judged
//! here.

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

fn expect_frozen(source: &str, kind: ErrorKind, code: &'static str) -> Diagnostic {
    let err = check_source(source).expect_err("source must fail check");
    assert_eq!(err.kind, kind, "{err:?}");
    assert_eq!(err.marker, Some(code), "{err:?}");
    err
}

fn expect_kind(source: &str, kind: ErrorKind) -> Diagnostic {
    let err = check_source(source).expect_err("source must fail check");
    assert_eq!(err.kind, kind, "{err:?}");
    err
}

// -- F1: basic freeze, copy, projection reads -------------------------------

#[test]
fn f1_freeze_basic_ok() {
    expect_ok(
        "struct Config {\n    table: Vec<String>,\n    limit: i64,\n}\nfn ok_freeze_basic() -> i64 {\n    let c0: Config = Config { table: Vec::new(), limit: 3 };\n    c0.table.push(format(\"a\"));\n    c0.table.push(format(\"b\"));\n    let cfg = freeze(^c0);\n    let copy = cfg;\n    let n = cfg.table.len() + copy.table.len() + cfg.limit;\n    return n;\n}\n",
    );
}

#[test]
fn f1_freeze_scalar_copy_stays_live() {
    expect_ok(
        "fn ok() -> i64 {\n    let n: i64 = 3;\n    let f = freeze(^n);\n    return n + f;\n}\n",
    );
}

#[test]
fn f1_freeze_temporary_ok() {
    expect_ok(
        "fn mk() -> Vec<String> {\n    let v: Vec<String> = Vec::new();\n    return v;\n}\nfn ok() -> u64 {\n    let f = freeze(^mk());\n    return f.len();\n}\n",
    );
}

// -- F2: SLA-FROZEN-001 over the three ledgers ------------------------------

#[test]
fn f2_field_borrow_is_001_two_points_ascending() {
    let err = expect_frozen(
        "fn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    let r = &v[0];\n    let f = freeze(^v);\n    return r.len();\n}\n",
        ErrorKind::FreezeWithLiveBorrow,
        "SLA-FROZEN-001",
    );
    assert_eq!(err.points.len(), 2, "{err:?}");
    // Ascending line order (muse 59002): borrow site (4)
    // before freeze site (5).
    assert_eq!(err.points[0].role, "borrow site");
    assert_eq!(err.points[0].line, 4);
    assert_eq!(err.points[1].role, "freeze site");
    assert_eq!(err.points[1].line, 5);
    let json = err.to_json();
    assert!(json.contains("\"code\":\"SLA-FROZEN-001\""), "{json}");
    assert!(json.contains("\"hint\":\"end the borrow"), "{json}");
}

#[test]
fn f2_region_view_is_001() {
    let err = expect_frozen(
        "@region(a)\nfn first(a: &Vec<String>) -> &String {\n    return &a[0];\n}\nfn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    let s = first(&v);\n    let f = freeze(^v);\n    return s.len();\n}\n",
        ErrorKind::FreezeWithLiveBorrow,
        "SLA-FROZEN-001",
    );
    assert_eq!(err.points.len(), 2, "{err:?}");
    assert_eq!(err.points[0].line, 8);
    assert_eq!(err.points[1].line, 9);
}

#[test]
fn f2_origin_view_is_001() {
    expect_frozen(
        "fn first(a: &Vec<String>) -> &String[a] {\n    return &a[0];\n}\nfn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    let s = first(&v);\n    let f = freeze(^v);\n    return s.len();\n}\n",
        ErrorKind::FreezeWithLiveBorrow,
        "SLA-FROZEN-001",
    );
}

#[test]
fn f2_borrow_ended_before_freeze_is_ok() {
    // The borrow binding is consumed before the freeze: the
    // alias is dead and the gate passes.
    expect_ok(
        "fn ok() -> u64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    let n = v[0].len();\n    let f = freeze(^v);\n    return n + f.len();\n}\n",
    );
}

// -- F5: source consumed -----------------------------------------------------

#[test]
fn f5_source_reuse_is_use_after_move() {
    expect_kind(
        "fn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(^v);\n    return v.len();\n}\n",
        ErrorKind::UseAfterMove,
    );
}

// -- F7: closure captures -----------------------------------------------------

#[test]
fn f7_direct_capture_is_001() {
    let err = expect_frozen(
        "fn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    let c = || v[0].len();\n    let f = freeze(^v);\n    return c();\n}\n",
        ErrorKind::FreezeWithLiveBorrow,
        "SLA-FROZEN-001",
    );
    assert_eq!(err.points.len(), 2, "{err:?}");
    assert_eq!(err.points[0].line, 4);
    assert_eq!(err.points[1].line, 5);
}

#[test]
fn f7_indirect_capture_is_001() {
    expect_frozen(
        "fn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    let r = &v[0];\n    let c = || r.len();\n    let f = freeze(^v);\n    return c();\n}\n",
        ErrorKind::FreezeWithLiveBorrow,
        "SLA-FROZEN-001",
    );
}

// -- F8: container element borrows -------------------------------------------

#[test]
fn f8_container_alias_is_001() {
    let err = expect_frozen(
        "fn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    let refs: Vec<&String> = Vec::new();\n    refs.push(&v[0]);\n    let f = freeze(^v);\n    return refs[0].len();\n}\n",
        ErrorKind::FreezeWithLiveBorrow,
        "SLA-FROZEN-001",
    );
    assert_eq!(err.points.len(), 2, "{err:?}");
    assert_eq!(err.points[0].line, 5);
    assert_eq!(err.points[1].line, 6);
}

#[test]
fn f8_after_container_scope_ends_is_ok() {
    // No `drop` builtin exists; the container's scope exit is
    // the consumption form (probe F8's intent).
    expect_ok(
        "fn ok() -> u64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    let n: u64 = 0;\n    if n == 0 {\n        let refs: Vec<&String> = Vec::new();\n        refs.push(&v[0]);\n        n = refs[0].len();\n    };\n    let f = freeze(^v);\n    return n + f.len();\n}\n",
    );
}

// -- SLA-FROZEN-003: non-owned sources ---------------------------------------

#[test]
fn freeze_borrow_binding_is_003() {
    expect_frozen(
        "fn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    let r = &v[0];\n    let f = freeze(^r);\n    return r.len();\n}\n",
        ErrorKind::FreezeNonOwned,
        "SLA-FROZEN-003",
    );
}

#[test]
fn freeze_without_move_is_003() {
    expect_frozen(
        "fn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(v);\n    return f.len();\n}\n",
        ErrorKind::FreezeNonOwned,
        "SLA-FROZEN-003",
    );
}

#[test]
fn freeze_projection_is_003() {
    expect_frozen(
        "struct Config {\n    limit: i64,\n}\nfn bad() -> i64 {\n    let c: Config = Config { limit: 3 };\n    let f = freeze(^c.limit);\n    return f;\n}\n",
        ErrorKind::FreezeNonOwned,
        "SLA-FROZEN-003",
    );
}

// -- SLA-FROZEN-004: banned closure ------------------------------------------

#[test]
fn freeze_banned_box_is_004_two_points_ascending() {
    let err = expect_frozen(
        "struct Holder { b: Box<i32> }\nfn bad() -> i32 {\n    let h: Holder = Holder { b: Box::new(1) };\n    let f = freeze(^h);\n    return 0;\n}\n",
        ErrorKind::FreezeBannedType,
        "SLA-FROZEN-004",
    );
    assert_eq!(err.points.len(), 2, "{err:?}");
    assert_eq!(err.points[0].role, "definition site");
    assert_eq!(err.points[0].line, 3);
    assert_eq!(err.points[1].role, "freeze site");
    assert_eq!(err.points[1].line, 4);
}

#[test]
fn freeze_borrow_carrier_is_004() {
    expect_frozen(
        "struct S {\n    r: &String,\n}\nfn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    let s: S = S { r: &v[0] };\n    let f = freeze(^s);\n    return s.r.len();\n}\n",
        ErrorKind::FreezeBannedType,
        "SLA-FROZEN-004",
    );
}

// -- SLA-FROZEN-006: freeze of frozen ----------------------------------------

#[test]
fn freeze_of_frozen_is_006() {
    expect_frozen(
        "fn bad() -> u64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(^v);\n    let g = freeze(^f);\n    return g.len();\n}\n",
        ErrorKind::FreezeOfFrozen,
        "SLA-FROZEN-006",
    );
}

// -- G7: unannotated borrow-return call results ------------------------------

#[test]
fn g7_unannotated_borrow_return_blocks_freeze() {
    expect_frozen(
        "fn first(a: &Vec<String>) -> &String {\n    return &a[0];\n}\nfn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    let s = first(&v);\n    let f = freeze(^v);\n    return s.len();\n}\n",
        ErrorKind::FreezeWithLiveBorrow,
        "SLA-FROZEN-001",
    );
}

// -- Escaped borrows ----------------------------------------------------------

#[test]
fn escaped_holder_borrow_blocks_freeze() {
    // The holder is consumed by a call; its borrow may be
    // retained by the callee, so the freeze gate still sees it.
    expect_frozen(
        "struct S {\n    r: &String,\n}\nfn sink(s: S) -> i64 {\n    return s.r.len();\n}\nfn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    let s: S = S { r: &v[0] };\n    let n = sink(s);\n    let f = freeze(^v);\n    return n + f.len();\n}\n",
        ErrorKind::FreezeWithLiveBorrow,
        "SLA-FROZEN-001",
    );
}

#[test]
fn aggregate_holder_blocks_freeze() {
    expect_frozen(
        "struct S {\n    r: &String,\n}\nfn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    let s: S = S { r: &v[0] };\n    let f = freeze(^v);\n    return s.r.len();\n}\n",
        ErrorKind::FreezeWithLiveBorrow,
        "SLA-FROZEN-001",
    );
}

// -- R1: return gate covers borrow-carrying aggregates (muse 58916) ---------

#[test]
fn r1_return_local_borrow_aggregate_is_rejected() {
    expect_kind(
        "struct S {\n    r: &String,\n}\nfn bad() -> S {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    return S { r: &v[0] };\n}\n",
        ErrorKind::BorrowConflict,
    );
}

#[test]
fn r1_return_param_borrow_aggregate_is_ok() {
    expect_ok(
        "struct S {\n    r: &String,\n}\nfn ok(a: &Vec<String>) -> S {\n    return S { r: &a[0] };\n}\n",
    );
}

#[test]
fn r1_return_holder_of_local_borrow_is_rejected() {
    expect_kind(
        "struct S {\n    r: &String,\n}\nfn bad() -> S {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    let s: S = S { r: &v[0] };\n    return s;\n}\n",
        ErrorKind::BorrowConflict,
    );
}

// -- No-frozen behavior pins ---------------------------------------------------

#[test]
fn no_frozen_disjoint_field_borrows_stay_legal() {
    expect_ok(
        "struct P {\n    a: i64,\n    b: i64,\n}\nfn ok() -> i64 {\n    let p: P = P { a: 1, b: 2 };\n    let x = &p.a;\n    let y = &p.b;\n    return *x + *y;\n}\n",
    );
}

#[test]
fn no_frozen_element_read_then_write_stays_legal() {
    // R-6 pin: a plain element read is a value copy, not a
    // borrow registration.
    expect_ok(
        "fn ok() -> i64 {\n    let r: Vec<i64> = Vec::new();\n    r.push(1);\n    let t = r[0];\n    r[0] = 2;\n    return t + r[0];\n}\n",
    );
}

#[test]
fn no_frozen_holder_then_reborrow_stays_legal() {
    // Holder rows are freeze-only: storing a borrow in an
    // aggregate does not newly block a second borrow.
    expect_ok(
        "struct S {\n    r: &String,\n}\nfn ok() -> i64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    let s: S = S { r: &v[0] };\n    let r2 = &v[0];\n    return s.r.len() + r2.len();\n}\n",
    );
}

#[test]
fn no_frozen_closure_capture_then_borrow_stays_legal() {
    expect_ok(
        "fn ok() -> i64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    let c = || v[0].len();\n    let r = &v[0];\n    return c() + r.len();\n}\n",
    );
}

// -- JSON smoke pins (ascending points, muse 59002) ---------------------------

#[test]
fn json_102_root_form_points_ascending() {
    // Probe P2 root form: the 102 points are [root-def,
    // call-site] in ascending line order.
    // The root's element type concretizes after its let, so
    // the arena root gate passes the let and promote's 102
    // walk is the first to see the banned class.
    let err = check_source(
        "struct Holder { b: Box<i32> }\nfn bad() -> i32 {\n    arena {\n        let v = Vec::new();\n        v.push(Holder { b: Box::new(1) });\n        let w = region_promote(v);\n    }\n    return 0;\n}\n",
    )
    .expect_err("source must fail check");
    assert_eq!(err.marker, Some("SLA-REGION-102"), "{err:?}");
    assert_eq!(err.points.len(), 2, "{err:?}");
    assert_eq!(err.points[0].role, "root-def");
    assert_eq!(err.points[0].line, 4);
    assert_eq!(err.points[1].role, "call-site");
    assert_eq!(err.points[1].line, 6);
    let json = err.to_json();
    let def_pos = json.find("\"role\":\"root-def\"").expect("root-def point");
    let call_pos = json.find("\"role\":\"call-site\"").expect("call-site point");
    assert!(def_pos < call_pos, "{json}");
}
