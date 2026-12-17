//! region-p3 58457 S1: `@region(...)` clause parsing onto
//! `FuncDecl.region` (design §2.1). Clause legality is the
//! checker's S1 gate; here only the parse shapes are pinned.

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
fn region_single_item_parses_with_line() {
    let f = first_func("@region(a)\nfn first(a: &String) -> &String { return a; }\n");
    let clause = f.region.expect("region clause present");
    assert_eq!(clause.line, 1);
    assert_eq!(clause.items.len(), 1);
    assert_eq!(clause.items[0].param, "a");
    assert!(!clause.items[0].deref);
}

#[test]
fn region_deref_and_multi_items_parse() {
    let f = first_func(
        "@region(a, b.*)\nfn pick(a: &String, b: &String) -> &String { return a; }\n",
    );
    let clause = f.region.expect("region clause present");
    assert_eq!(clause.items.len(), 2);
    assert_eq!(clause.items[0].param, "a");
    assert!(!clause.items[0].deref);
    assert_eq!(clause.items[1].param, "b");
    assert!(clause.items[1].deref);
}

#[test]
fn region_empty_list_parses() {
    let f = first_func("@region()\nfn s(a: &String) -> &String { return a; }\n");
    let clause = f.region.expect("region clause present");
    assert!(clause.items.is_empty());
}

#[test]
fn region_trailing_comma_parses() {
    let f = first_func("@region(a,)\nfn first(a: &String) -> &String { return a; }\n");
    let clause = f.region.expect("region clause present");
    assert_eq!(clause.items.len(), 1);
}

#[test]
fn region_stacks_with_contracts_in_any_order() {
    let f = first_func(
        "@region(a)\n@requires(n > 0)\nfn f(a: &String, n: u64) -> &String { return a; }\n",
    );
    assert!(f.region.is_some());
    assert_eq!(f.contracts.len(), 1);
    assert_eq!(f.region.as_ref().map(|c| c.line), Some(1));
    assert_eq!(f.contracts[0].line, 2);

    let f = first_func(
        "@requires(n > 0)\n@region(a)\nfn f(a: &String, n: u64) -> &String { return a; }\n",
    );
    assert!(f.region.is_some());
    assert_eq!(f.contracts.len(), 1);
    assert_eq!(f.region.as_ref().map(|c| c.line), Some(2));
}

#[test]
fn plain_fn_has_no_region() {
    let f = first_func("fn f() -> u64 { 1 }\n");
    assert!(f.region.is_none());
}

#[test]
fn second_region_clause_is_rejected() {
    assert!(parse_program(
        "@region(a)\n@region(a)\nfn f(a: &String) -> &String { return a; }\n"
    )
    .is_err());
}

#[test]
fn region_attr_without_fn_is_rejected() {
    assert!(parse_program("@region(a)\nstruct S { x: u64 }\n").is_err());
}

#[test]
fn region_item_must_be_a_name() {
    assert!(parse_program("@region(1)\nfn f(a: &String) -> &String { return a; }\n").is_err());
    assert!(parse_program("@region(a.)\nfn f(a: &String) -> &String { return a; }\n").is_err());
}
