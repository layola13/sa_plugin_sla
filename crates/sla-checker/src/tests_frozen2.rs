//! frozen-p1 58861 (S3 file-lines split): the X1 promote+freeze
//! and extern-surface tests, split out of tests_frozen.rs to
//! keep every file under the 700-line limit.

use crate::checker::Checker;
use crate::diag::{Diagnostic, ErrorKind};
use sla_ast::node::Node;
use crate::tests_frozen::{check_source, expect_frozen, expect_kind, expect_ok};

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


// -- S3 differential (muse 59368): R1 param-root exemption ------------------

#[test]
fn r1_return_param_aggregate_is_ok() {
    // Corpus test_error_arena_borrow_field shape: returning a
    // parameter aggregate carrying a borrow is sound — the
    // carried borrow targets caller data.
    expect_ok(
        "struct W {\n    r: &Vec<u8>,\n}\nfn id(w: W) -> W {\n    return w;\n}\nfn ok() -> i32 {\n    return 0;\n}\n",
    );
}

#[test]
fn r1_return_shadowed_param_name_local_borrow_is_rejected() {
    // A local shadowing the parameter name still dangles: its
    // holder place roots at the local Vec, not at the parameter.
    expect_kind(
        "struct W {\n    r: &String,\n}\nfn bad(w: W) -> W {\n    let v: Vec<String> = Vec::new();\n    v.push(format(\"x\"));\n    {\n        let w = W { r: &v[0] };\n        return w;\n    }\n}\n",
        ErrorKind::BorrowConflict,
    );
}
