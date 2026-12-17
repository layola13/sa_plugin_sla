//! frozen-p1 58861 (S1) tests: `freeze(^x)` and the zero-alias
//! gate (design §3-§5, codes SLA-FROZEN-001/003/004/006).
//!
//! Probe map: F1 (basic freeze + copy + projection reads),
//! F2 (001 over the three ledgers), F5 (source consumed), F7
//! (closure captures), F8 (container element borrows), plus
//! 003/004/006 forms, the G7 call-result carry, the R1
//! return-gate expansion (muse 58916), and no-frozen behavior
//! pins (holder rows are freeze-only: pre-P1 borrow discipline
//! is unchanged).
//!
//! S2 (muse 59109, rulings 59169): the SLA-FROZEN-002 write
//! gates (F3/F6), spawn/chan sharing (F4, 005 reusing
//! ArenaEscape/ArenaGoroutine), the promote+freeze
//! combination (X1), user-method mutating determination,
//! call-site argument gates, and the .sai frozen spellings.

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

// -- S2 / F3: SLA-FROZEN-002 write gates -------------------------------------

#[test]
fn f3_field_write_002_two_points() {
    let err = expect_frozen(
        "struct Config {\n    table: Vec<String>,\n    limit: i64,\n}\nfn bad() -> i64 {\n    let c0: Config = Config { table: Vec::new(), limit: 1 };\n    let cfg = freeze(^c0);\n    cfg.limit = 2;\n    return cfg.limit;\n}\n",
        ErrorKind::FrozenWrite,
        "SLA-FROZEN-002",
    );
    assert_eq!(err.points.len(), 2, "{err:?}");
    // Ascending: freeze site (7) before write site (8).
    assert_eq!(err.points[0].role, "freeze site");
    assert_eq!(err.points[0].line, 7);
    assert_eq!(err.points[1].role, "write site");
    assert_eq!(err.points[1].line, 8);
    let json = err.to_json();
    assert!(json.contains("\"code\":\"SLA-FROZEN-002\""), "{json}");
}

#[test]
fn f3_element_write_002() {
    expect_frozen(
        "fn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(^v);\n    f[0] = format(\"x\");\n    return 0;\n}\n",
        ErrorKind::FrozenWrite,
        "SLA-FROZEN-002",
    );
}

#[test]
fn f3_mutating_receiver_002() {
    expect_frozen(
        "fn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(^v);\n    f.push(format(\"x\"));\n    return 0;\n}\n",
        ErrorKind::FrozenWrite,
        "SLA-FROZEN-002",
    );
}

#[test]
fn f3_payload_write_002() {
    expect_frozen(
        "fn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    let o: Option<Vec<String>> = Some(v);\n    let f = freeze(^o);\n    f.unwrap().push(format(\"x\"));\n    return 0;\n}\n",
        ErrorKind::FrozenWrite,
        "SLA-FROZEN-002",
    );
}

#[test]
fn f3_pattern_payload_write_002() {
    expect_frozen(
        "fn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    let o: Option<Vec<String>> = Some(v);\n    let f = freeze(^o);\n    let n = match f {\n        Some(inner) => { inner.push(format(\"x\")); 1 },\n        None => { 0 },\n    };\n    return n;\n}\n",
        ErrorKind::FrozenWrite,
        "SLA-FROZEN-002",
    );
}

#[test]
fn f3_try_payload_write_002() {
    expect_frozen(
        "fn bad() -> Option<i64> {\n    let v: Vec<String> = Vec::new();\n    let o: Option<Vec<String>> = Some(v);\n    let f = freeze(^o);\n    let inner = f?;\n    inner.push(format(\"x\"));\n    return Some(0);\n}\n",
        ErrorKind::FrozenWrite,
        "SLA-FROZEN-002",
    );
}

#[test]
fn f3_identifier_reassign_002() {
    expect_frozen(
        "fn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(^v);\n    let v2: Vec<String> = Vec::new();\n    f = v2;\n    return 0;\n}\n",
        ErrorKind::FrozenWrite,
        "SLA-FROZEN-002",
    );
}

#[test]
fn f3_deref_write_002() {
    expect_frozen(
        "fn bad(p: frozen *Vec<String>) -> i64 {\n    *p = Vec::new();\n    return 0;\n}\n",
        ErrorKind::FrozenWrite,
        "SLA-FROZEN-002",
    );
}

#[test]
fn f3_cast_strip_002() {
    expect_frozen(
        "fn bad(p: frozen *Vec<String>) -> i64 {\n    let q = p as *Vec<String>;\n    q.push(format(\"x\"));\n    return 0;\n}\n",
        ErrorKind::FrozenWrite,
        "SLA-FROZEN-002",
    );
}

#[test]
fn f3_cast_frozen_to_frozen_ok() {
    expect_ok(
        "fn ok(p: frozen *Vec<String>) -> u64 {\n    let q = p as frozen *Vec<String>;\n    return q.len();\n}\n",
    );
}

#[test]
fn f3_clone_escape_ok() {
    expect_ok(
        "fn ok() -> u64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(^v);\n    let c = f.clone();\n    c.push(format(\"x\"));\n    return c.len() + f.len();\n}\n",
    );
}

#[test]
fn f3_readonly_projections_ok() {
    expect_ok(
        "fn ok() -> u64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"a\"));\n    let f = freeze(^v);\n    let n = f.iter().len();\n    let m = f.len();\n    return n + m;\n}\n",
    );
}

#[test]
fn f3_for_elem_write_002() {
    expect_frozen(
        "fn bad() -> i64 {\n    let inner: Vec<String> = Vec::new();\n    let outer = [inner];\n    let f = freeze(^outer);\n    for item in f {\n        item.push(format(\"x\"));\n    }\n    return 0;\n}\n",
        ErrorKind::FrozenWrite,
        "SLA-FROZEN-002",
    );
}

#[test]
fn f3_frozen_param_write_in_body_002() {
    expect_frozen(
        "fn bad(cfg: frozen Vec<String>) -> i64 {\n    cfg.push(format(\"x\"));\n    return 0;\n}\n",
        ErrorKind::FrozenWrite,
        "SLA-FROZEN-002",
    );
}

// -- S2: user-method mutating determination ----------------------------------

#[test]
fn f3_user_method_mutating_002() {
    expect_frozen(
        "struct Counter { n: i64 }\nimpl Counter {\n    fn bump(&self) -> i64 { self.n = self.n + 1; return self.n; }\n}\nfn bad() -> i64 {\n    let c: Counter = Counter { n: 0 };\n    let f = freeze(^c);\n    return f.bump();\n}\n",
        ErrorKind::FrozenWrite,
        "SLA-FROZEN-002",
    );
}

#[test]
fn f3_user_method_readonly_ok() {
    expect_ok(
        "struct Counter { n: i64 }\nimpl Counter {\n    fn get(&self) -> i64 { return self.n; }\n}\nfn ok() -> i64 {\n    let c: Counter = Counter { n: 7 };\n    let f = freeze(^c);\n    return f.get();\n}\n",
    );
}

#[test]
fn f3_user_method_indirect_mutating_002() {
    expect_frozen(
        "struct Counter { n: i64 }\nimpl Counter {\n    fn bump(&self) -> i64 { self.n = self.n + 1; return self.n; }\n    fn bump2(&self) -> i64 { return self.bump(); }\n}\nfn bad() -> i64 {\n    let c: Counter = Counter { n: 0 };\n    let f = freeze(^c);\n    return f.bump2();\n}\n",
        ErrorKind::FrozenWrite,
        "SLA-FROZEN-002",
    );
}

// -- S2: call-site argument gates --------------------------------------------

#[test]
fn f3_arg_may_write_param_002() {
    expect_frozen(
        "fn writer(v: &Vec<String>) -> i64 { v.push(format(\"x\")); return 0; }\nfn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(^v);\n    return writer(&f);\n}\n",
        ErrorKind::FrozenWrite,
        "SLA-FROZEN-002",
    );
}

#[test]
fn f3_arg_readonly_param_ok() {
    expect_ok(
        "fn total(v: &Vec<String>) -> u64 { return v.len(); }\nfn ok() -> u64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"a\"));\n    let f = freeze(^v);\n    return total(&f);\n}\n",
    );
}

#[test]
fn f3_arg_frozen_param_ok() {
    expect_ok(
        "fn count(cfg: frozen Vec<String>) -> u64 { return cfg.len(); }\nfn count_ref(cfg: &frozen Vec<String>) -> u64 { return cfg.len(); }\nfn ok() -> u64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"a\"));\n    let f = freeze(^v);\n    let a = count_ref(&f);\n    let b = count(f);\n    return a + b;\n}\n",
    );
}

#[test]
fn f3_arg_unrelated_param_type_mismatch() {
    // A frozen argument of an unrelated type keeps its
    // ordinary TypeMismatch; 002 judges only arguments that
    // could otherwise match the parameter.
    expect_kind(
        "fn take_i64(x: i64) -> i64 { return x; }\nfn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(^v);\n    return take_i64(f);\n}\n",
        ErrorKind::TypeMismatch,
    );
}

#[test]
fn f3_var_arg_002() {
    expect_frozen(
        "fn fill(var v: Vec<String>) -> i64 { v.push(format(\"x\")); return 0; }\nfn bad() -> i64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(^v);\n    return fill(var f);\n}\n",
        ErrorKind::FrozenWrite,
        "SLA-FROZEN-002",
    );
}

// -- S2 / F6: frozen into mutable slots --------------------------------------

#[test]
fn f6_frozen_into_mutable_field_type_mismatch() {
    expect_kind(
        "struct Crate { items: Vec<String> }\nfn bad() -> u64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(^v);\n    let b: Crate = Crate { items: Vec::new() };\n    b.items = f;\n    return b.items.len();\n}\n",
        ErrorKind::TypeMismatch,
    );
}

#[test]
fn f6_write_into_frozen_container_002() {
    expect_frozen(
        "struct Crate { items: Vec<String> }\nfn bad() -> i64 {\n    let b0: Crate = Crate { items: Vec::new() };\n    let b = freeze(^b0);\n    b.items.push(format(\"x\"));\n    return 0;\n}\n",
        ErrorKind::FrozenWrite,
        "SLA-FROZEN-002",
    );
}

// -- S2 / F4: spawn and chan sharing -----------------------------------------

#[test]
fn f4_005_escape_two_points() {
    // muse 59317: the 005 forms carry two points (escape site
    // + arena root site), ascending.
    let err = expect_kind(
        "fn bad() -> Vec<String> {\n    arena {\n        let v: Vec<String> = Vec::new();\n        v.push(format(\"a\"));\n        let f = freeze(^v);\n        return f;\n    }\n}\n",
        ErrorKind::ArenaEscape,
    );
    let lines: Vec<u32> = err.points.iter().map(|p| p.line).collect();
    assert_eq!(lines, vec![5, 6], "{err:?}");
}

#[test]
fn f4_005_go_two_points() {
    let err = expect_kind(
        "fn reader(cfg: frozen *Vec<String>) -> void {\n    let n = cfg.len();\n}\nfn bad() -> u64 {\n    arena {\n        let v: Vec<String> = Vec::new();\n        v.push(format(\"a\"));\n        let f = freeze(^v);\n        let h = go reader(f);\n        return f.len();\n    }\n}\n",
        ErrorKind::ArenaGoroutine,
    );
    let lines: Vec<u32> = err.points.iter().map(|p| p.line).collect();
    assert_eq!(lines, vec![8, 9], "{err:?}");
}

#[test]
fn f4_go_frozen_share_ok() {
    expect_ok(
        "fn reader(cfg: frozen *Vec<String>) -> void {\n    let n = cfg.len();\n}\nfn ok() -> u64 {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"a\"));\n    v.push(format(\"b\"));\n    let cfg = freeze(^v);\n    let h1 = go reader(cfg);\n    let h2 = go reader(cfg);\n    return cfg.len();\n}\n",
    );
}

#[test]
fn f4_go_borrow_payload_still_rejected() {
    expect_kind(
        "struct B { r: &u64 }\nfn w(b: *B) {}\nfn m() -> i32 { let cell: u64 = 0; let bb = B { r: &cell }; let h = go w(&bb); return 0; }\n",
        ErrorKind::GoBorrowPayload,
    );
}

#[test]
fn f4_chan_frozen_payload_ok() {
    expect_ok(
        "fn ok(ch: Chan<frozen Vec<String>>) -> i64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(^v);\n    ch.send(f);\n    return 0;\n}\n",
    );
}

#[test]
fn f4_chan_plain_payload_rejects_frozen() {
    expect_kind(
        "fn bad(ch: Chan<Vec<String>>) -> i64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(^v);\n    ch.send(f);\n    return 0;\n}\n",
        ErrorKind::TypeMismatch,
    );
}

#[test]
fn f4_spawn_closure_frozen_capture_ok() {
    expect_ok(
        "fn read_len(v: &Vec<String>) -> u64 { return v.len(); }\nfn ok() -> i64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(^v);\n    let h = thread::spawn(^|| read_len(&f));\n    return 0;\n}\n",
    );
}

// -- S2 / X1: promote + freeze combination -----------------------------------

#[test]
fn x1_promote_freeze_go_ok() {
    expect_ok(
        "fn reader(cfg: frozen *Vec<String>) -> void {\n    let n = cfg.len();\n}\nfn ok() -> u64 {\n    arena {\n        let v: Vec<String> = Vec::new();\n        v.push(format(\"a\"));\n        let cfg = freeze(^region_promote(v));\n        let h = go reader(cfg);\n        return cfg.len();\n    }\n}\n",
    );
}

#[test]
fn x1_freeze_arena_borrow_003() {
    expect_frozen(
        "@region(a)\nfn first(a: &Vec<String>) -> &String {\n    return &a[0];\n}\nfn bad() -> u64 {\n    arena {\n        let v: Vec<String> = Vec::new();\n        v.push(format(\"a\"));\n        let f = freeze(^first(&v));\n        return f.len();\n    }\n}\n",
        ErrorKind::FreezeNonOwned,
        "SLA-FROZEN-003",
    );
}

#[test]
fn x1_frozen_arena_escape() {
    expect_kind(
        "fn bad() -> Vec<String> {\n    arena {\n        let v: Vec<String> = Vec::new();\n        v.push(format(\"a\"));\n        let f = freeze(^v);\n        return f;\n    }\n}\n",
        ErrorKind::ArenaEscape,
    );
}

// -- S2: .sai frozen spellings ------------------------------------------------

fn check_with_extern(
    source: &str,
    name: &str,
    sig: crate::checker::ExternSig,
) -> Result<(), Diagnostic> {
    let root = sla_parser::parse_program(source).expect("source must parse");
    let Node::Program(program) = &root else {
        panic!("parser root must be a Program node");
    };
    let mut checker = Checker::new();
    checker
        .register_extern_contract(name, sig)
        .expect("extern registration");
    checker.check_program(program)
}

#[test]
fn sai_frozen_param_accepts_frozen_arg() {
    let sig = crate::check_overload3::extern_sig_from_parts(
        &[("a".to_string(), "frozen Vec".to_string(), false, false, false)],
        "u64",
        false,
        false,
    );
    let result = check_with_extern(
        "fn ok() -> u64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(^v);\n    return ext_read(f);\n}\n",
        "ext_read",
        sig,
    );
    assert!(result.is_ok(), "{result:?}");
}

#[test]
fn sai_plain_param_rejects_frozen_arg() {
    let sig = crate::check_overload3::extern_sig_from_parts(
        &[("a".to_string(), "Vec".to_string(), false, false, false)],
        "u64",
        false,
        false,
    );
    let result = check_with_extern(
        "fn bad() -> u64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(^v);\n    return ext_read(f);\n}\n",
        "ext_read",
        sig,
    );
    assert!(result.is_err(), "{result:?}");
}

#[test]
fn sai_headerless_frozen_arg_002() {
    let sig = crate::check_overload3::extern_sig_from_parts(&[], "u64", false, false);
    let err = check_with_extern(
        "fn bad() -> u64 {\n    let v: Vec<String> = Vec::new();\n    let f = freeze(^v);\n    return ext_any(f);\n}\n",
        "ext_any",
        sig,
    )
    .expect_err("source must fail check");
    assert_eq!(err.kind, ErrorKind::FrozenWrite, "{err:?}");
    assert_eq!(err.marker, Some("SLA-FROZEN-002"), "{err:?}");
}

#[test]
fn sai_frozen_return_write_002() {
    let sig = crate::check_overload3::extern_sig_from_parts(&[], "frozen Vec", false, false);
    let err = check_with_extern(
        "fn bad() -> u64 {\n    let f = ext_mk();\n    f.push(format(\"x\"));\n    return 0;\n}\n",
        "ext_mk",
        sig,
    )
    .expect_err("source must fail check");
    assert_eq!(err.kind, ErrorKind::FrozenWrite, "{err:?}");
    assert_eq!(err.marker, Some("SLA-FROZEN-002"), "{err:?}");
}
