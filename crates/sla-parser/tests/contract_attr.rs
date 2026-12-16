//! contract-attr 55859 S1: `@requires` / `@ensures` attribute
//! parsing onto `FuncDecl.contracts`.

use sla_ast::decls::ContractKind;
use sla_ast::node::Node;
use sla_parser::parse_program;

fn first_func(src: &str) -> sla_ast::FuncDecl {
    let prog = match parse_program(src).expect("program parses") {
        Node::Program(p) => p,
        other => panic!("expected program node, got {:?}", other),
    };
    for d in &prog.decls {
        if let Node::FuncDecl(f) = d {
            return f.clone();
        }
    }
    panic!("no FuncDecl in program");
}

#[test]
fn stacked_requires_ensures_parse_with_lines() {
    let src = "@requires(i < n)\n@ensures(result < n)\nfn next(i: u64, n: u64) -> u64 { (i + 1) % n }\n";
    let f = first_func(src);
    assert_eq!(f.name, "next");
    assert_eq!(f.contracts.len(), 2);
    assert_eq!(f.contracts[0].kind, ContractKind::Requires);
    assert!(!f.contracts[0].is_runtime);
    assert_eq!(f.contracts[0].line, 1);
    assert_eq!(f.contracts[1].kind, ContractKind::Ensures);
    assert_eq!(f.contracts[1].line, 2);
}

#[test]
fn runtime_tier_marker_parses() {
    let src = "@requires(runtime, i < n)\nfn f(i: u64, n: u64) -> u64 { i }\n";
    let f = first_func(src);
    assert_eq!(f.contracts.len(), 1);
    assert!(f.contracts[0].is_runtime);
}

#[test]
fn runtime_as_plain_name_stays_predicate() {
    let src = "@requires(runtime < 3)\nfn f(runtime: u64) -> u64 { runtime }\n";
    let f = first_func(src);
    assert_eq!(f.contracts.len(), 1);
    assert!(!f.contracts[0].is_runtime);
}

#[test]
fn plain_fn_has_no_contracts() {
    let f = first_func("fn f() -> u64 { 1 }\n");
    assert!(f.contracts.is_empty());
}

#[test]
fn contract_attr_without_fn_is_rejected() {
    assert!(parse_program("@requires(i < n)\nstruct S { x: u64 }\n").is_err());
}
