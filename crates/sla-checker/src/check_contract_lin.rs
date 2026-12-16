//! contract-attr 55859 (S3): 1A static proof for
//! `@requires` / `@ensures` (requirement §5-§6, PLAN S3).
//!
//! Scope (1A): same-module, synchronous direct calls,
//! non-recursive, single-width integer conjunctions, ordinary
//! returns. The prover is a small exact linear-arithmetic
//! engine over mathematical integers: every goal is proved by
//! Fourier-Motzkin unsatisfiability of context + negated goal
//! (difference constraints are the coefficient-1 special case;
//! constant multiples like `i * 2` need the general form).
//! Overflow discipline (§8 P0): each linear operation that is
//! *evaluated* (function body ops, `@ensures` subterms at an
//! exit, `@requires` subterms and argument ops at a call site)
//! must be proved inside the contract width, else the proof
//! fails loudly — never a silent wraparound assumption.
//! `a % d` introduces a fresh result with `0 <= r < d` (and
//! `r <= a` when `a >= 0` is proved), which discharges the
//! ring-buffer `next` shape. Failures are loud:
//! SLA-CONTRACT-001 (call-site `@requires` unproved), -002
//! (`@ensures` unproved, including loop bodies and body forms
//! outside the 1A proof subset), -005 (recursive contracted
//! function). Body-less declarations carry assumed contracts:
//! callers must prove their `@requires`, their `@ensures` are
//! axioms at call sites. Functions without contracts and
//! without contracted callees cost one scan.

use crate::types_util::{is_integer_primitive, peel_borrow_pointer};
use sla_ast::node::Node;
use sla_ast::types::{Primitive, Type};
use std::collections::{BTreeMap, HashMap, HashSet};

pub(crate) const MAX_STATES: usize = 128;
pub(crate) const MAX_FM_ROWS: usize = 400;
pub(crate) const MAX_LOOP_DEPTH: usize = 2;

// ---- linear forms ----------------------------------------------------------

#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Lin {
    pub(crate) terms: BTreeMap<String, i128>,
    pub(crate) c: i128,
}

impl Lin {
    pub(crate) fn konst(c: i128) -> Lin {
        Lin { terms: BTreeMap::new(), c }
    }
    pub(crate) fn var(name: &str) -> Lin {
        let mut terms = BTreeMap::new();
        terms.insert(name.to_string(), 1);
        Lin { terms, c: 0 }
    }
    pub(crate) fn add(&self, o: &Lin) -> Option<Lin> {
        let mut terms = self.terms.clone();
        for (k, v) in &o.terms {
            let e = terms.entry(k.clone()).or_insert(0);
            *e = e.checked_add(*v)?;
            if *e == 0 {
                terms.remove(k);
            }
        }
        Some(Lin { terms, c: self.c.checked_add(o.c)? })
    }
    pub(crate) fn neg(&self) -> Option<Lin> {
        let mut terms = BTreeMap::new();
        for (k, v) in &self.terms {
            terms.insert(k.clone(), v.checked_neg()?);
        }
        Some(Lin { terms, c: self.c.checked_neg()? })
    }
    pub(crate) fn sub(&self, o: &Lin) -> Option<Lin> {
        self.add(&o.neg()?)
    }
    pub(crate) fn scale(&self, k: i128) -> Option<Lin> {
        let mut terms = BTreeMap::new();
        for (name, v) in &self.terms {
            let nv = v.checked_mul(k)?;
            if nv != 0 {
                terms.insert(name.clone(), nv);
            }
        }
        Some(Lin { terms, c: self.c.checked_mul(k)? })
    }
    pub(crate) fn plus(&self, k: i128) -> Option<Lin> {
        Some(Lin { terms: self.terms.clone(), c: self.c.checked_add(k)? })
    }
    pub(crate) fn is_konst(&self) -> Option<i128> {
        if self.terms.is_empty() { Some(self.c) } else { None }
    }
}

/// One conjunct: `Le(l)` means `l <= 0`; `Ne(l)` means `l != 0`.
#[derive(Debug, Clone, PartialEq)]
pub(crate) enum Atom {
    Le(Lin),
    Ne(Lin),
}

impl Atom {
    pub(crate) fn lin(&self) -> &Lin {
        match self {
            Atom::Le(l) | Atom::Ne(l) => l,
        }
    }
    /// Negation as a conjunction (one alternative).
    pub(crate) fn negated(&self) -> Option<Vec<Atom>> {
        match self {
            Atom::Le(l) => Some(vec![Atom::Le(l.neg()?.plus(1)?)]),
            Atom::Ne(l) => Some(vec![Atom::Le(l.clone()), Atom::Le(l.neg()?)])
        }
    }
}

// ---- Fourier-Motzkin -------------------------------------------------------

/// Is `sum(coeff_i * x_i) <= rhs` unsatisfiable over the integers?
/// Rows are (coeffs by var index, rhs). Conservative on overflow
/// or row explosion: returns false (not proved), never unsound.
fn fm_unsat(rows_in: Vec<(Vec<i128>, i128)>, nvars: usize) -> bool {
    let mut rows = rows_in;
    for var in 0..nvars {
        let mut next: Vec<(Vec<i128>, i128)> = Vec::new();
        let mut pos: Vec<&(Vec<i128>, i128)> = Vec::new();
        let mut neg: Vec<&(Vec<i128>, i128)> = Vec::new();
        for r in &rows {
            match r.0[var].cmp(&0) {
                std::cmp::Ordering::Greater => pos.push(r),
                std::cmp::Ordering::Less => neg.push(r),
                std::cmp::Ordering::Equal => next.push(r.clone()),
            }
        }
        for p in &pos {
            for n in &neg {
                let a = p.0[var];
                let b = n.0[var]; // b < 0
                let mut coeffs = vec![0i128; nvars];
                let mut ok = true;
                for i in 0..nvars {
                    let v = (-b).checked_mul(p.0[i]).and_then(|x| {
                        a.checked_mul(n.0[i]).and_then(|y| x.checked_add(y))
                    });
                    match v {
                        Some(v) => coeffs[i] = v,
                        None => { ok = false; break; }
                    }
                }
                if !ok {
                    return false;
                }
                let rhs = (-b).checked_mul(p.1).and_then(|x| {
                    a.checked_mul(n.1).and_then(|y| x.checked_add(y))
                });
                match rhs {
                    Some(rhs) => next.push((coeffs, rhs)),
                    None => return false,
                }
                if next.len() > MAX_FM_ROWS {
                    return false;
                }
            }
        }
        rows = next;
        if rows.iter().any(|r| r.0.iter().all(|c| *c == 0) && r.1 < 0) {
            return true;
        }
    }
    rows.iter().any(|r| r.0.iter().all(|c| *c == 0) && r.1 < 0)
}

pub(crate) fn atoms_unsat(atoms: &[Atom], widths: &HashMap<String, (i128, i128)>) -> bool {
    let mut vars: Vec<String> = Vec::new();
    let mut index: HashMap<String, usize> = HashMap::new();
    let mut all: Vec<Lin> = atoms.iter().map(|a| a.lin().clone()).collect();
    for l in &all {
        for k in l.terms.keys() {
            if !index.contains_key(k) {
                index.insert(k.clone(), vars.len());
                vars.push(k.clone());
            }
        }
    }
    // Width bounds for every variable in play.
    let mut bounds: Vec<Lin> = Vec::new();
    for v in &vars {
        let (lo, hi) = widths.get(v).copied().unwrap_or((i64::MIN as i128, i64::MAX as i128));
        if let Some(l) = Lin::var(v).plus(-hi) {
            bounds.push(l);
        }
        if let Some(l) = Lin::var(v).neg().and_then(|n| n.plus(lo)) {
            bounds.push(l);
        }
    }
    all.extend(bounds);
    let rows: Vec<(Vec<i128>, i128)> = all
        .iter()
        .map(|l| {
            let mut coeffs = vec![0i128; vars.len()];
            for (k, v) in &l.terms {
                coeffs[index[k]] = *v;
            }
            (coeffs, -l.c)
        })
        .collect();
    fm_unsat(rows, vars.len())
}

/// Prove every goal atom under the context (branching on `Ne`).
pub(crate) fn prove(ctx: &[Atom], goal: &[Atom], widths: &HashMap<String, (i128, i128)>) -> bool {
    if let Some(pos) = ctx.iter().position(|a| matches!(a, Atom::Ne(_))) {
        let Atom::Ne(l) = &ctx[pos] else { unreachable!() };
        let mut rest: Vec<Atom> = ctx.to_vec();
        rest.remove(pos);
        let mut le = rest.clone();
        let mut ge = rest;
        let (Some(l1), Some(l2)) = (l.plus(1), l.neg().and_then(|n| n.plus(1))) else {
            return false;
        };
        le.push(Atom::Le(l1)); // l <= -1
        ge.push(Atom::Le(l2)); // l >= 1
        return prove(&le, goal, widths) && prove(&ge, goal, widths);
    }
    goal.iter().all(|g| match g.negated() {
        Some(neg) => {
            let mut all = ctx.to_vec();
            all.extend(neg);
            atoms_unsat(&all, widths)
        }
        None => false,
    })
}

// ---- symbolic state --------------------------------------------------------

#[derive(Clone)]
pub(crate) struct State {
    pub(crate) ctx: Vec<Atom>,
    pub(crate) env: HashMap<String, Lin>,
    pub(crate) widths: HashMap<String, (i128, i128)>,
    pub(crate) assigned_bases: HashSet<String>,
    pub(crate) fresh: usize,
}

impl State {
    pub(crate) fn fresh_var(&mut self, width: (i128, i128)) -> Lin {
        self.fresh += 1;
        let name = format!("#f{}", self.fresh);
        self.widths.insert(name.clone(), width);
        Lin::var(&name)
    }
    /// Current symbolic value of a place key (`s`, `s.x`, `len(v)`).
    /// Unassigned places are their entry variables; places under an
    /// assigned base become fresh (their entry value is gone).
    pub(crate) fn place(&mut self, key: &str, width: (i128, i128)) -> Lin {
        if let Some(l) = self.env.get(key) {
            return l.clone();
        }
        let base = key.split(['.', '(']).next().unwrap_or(key);
        let base = if key.starts_with("len(") {
            key[4..].split(['.', ')']).next().unwrap_or(key)
        } else {
            base
        };
        let l = if self.assigned_bases.contains(base) {
            self.fresh_var(width)
        } else {
            self.widths.entry(key.to_string()).or_insert(width);
            Lin::var(key)
        };
        self.env.insert(key.to_string(), l.clone());
        l
    }
    pub(crate) fn assign(&mut self, key: &str, value: Lin) {
        let base = key.split('.').next().unwrap_or(key).to_string();
        if key == base {
            self.assigned_bases.insert(base.clone());
            let dot = format!("{base}.");
            let lenk = format!("len({base}");
            self.env.retain(|k, _| !k.starts_with(&dot) && !k.starts_with(&lenk));
        }
        self.env.insert(key.to_string(), value);
    }
}

// ---- helpers ---------------------------------------------------------------

pub(crate) fn int_range(p: Primitive) -> (i128, i128) {
    match p {
        Primitive::I8 => (i8::MIN as i128, i8::MAX as i128),
        Primitive::I16 => (i16::MIN as i128, i16::MAX as i128),
        Primitive::I32 => (i32::MIN as i128, i32::MAX as i128),
        Primitive::U8 => (0, u8::MAX as i128),
        Primitive::U16 => (0, u16::MAX as i128),
        Primitive::U32 => (0, u32::MAX as i128),
        Primitive::U64 | Primitive::Usize => (0, u64::MAX as i128),
        _ => (i64::MIN as i128, i64::MAX as i128),
    }
}

pub(crate) fn prim_of(ty: &Type) -> Option<Primitive> {
    match peel_borrow_pointer(ty) {
        Type::Primitive(p) if is_integer_primitive(*p) => Some(*p),
        _ => None,
    }
}

/// Place key of a place expression (`s.x.y`), else None.
pub(crate) fn place_key(node: &Node) -> Option<String> {
    match node {
        Node::Identifier(name) => Some(name.clone()),
        Node::FieldExpr(f) => Some(format!("{}.{}", place_key(&f.expr)?, f.field_name)),
        _ => None,
    }
}

pub(crate) fn contains_loop(node: &Node) -> bool {
    match node {
        Node::WhileStmt(_) | Node::ForStmt(_) => true,
        Node::BlockStmt(b) | Node::ArenaStmt(b) => b.body.iter().any(contains_loop),
        Node::IfExpr(i) => {
            contains_loop(&i.cond)
                || i.then_block.iter().any(contains_loop)
                || i.else_block.as_ref().is_some_and(|b| b.iter().any(contains_loop))
        }
        Node::ExprStmt(e) => contains_loop(e),
        Node::LetStmt(l) => contains_loop(&l.value),
        Node::ConstStmt(c) => contains_loop(&c.value),
        Node::AssignStmt(a) => contains_loop(&a.value),
        Node::ReturnStmt(r) => r.value.as_ref().is_some_and(|v| contains_loop(v)),
        Node::BinaryExpr(b) => contains_loop(&b.left) || contains_loop(&b.right),
        Node::CallExpr(c) => c.args.iter().any(contains_loop),
        _ => false,
    }
}

/// Names assigned anywhere inside a node list (for loop havoc).
pub(crate) fn assigned_names(nodes: &[Node], out: &mut HashSet<String>) {
    for n in nodes {
        match n {
            Node::AssignStmt(a) => {
                if let Some(k) = place_key(&a.target) {
                    out.insert(k.split('.').next().unwrap_or(&k).to_string());
                }
                assigned_names(std::slice::from_ref(&a.value), out);
            }
            Node::LetStmt(l) => {
                out.insert(l.name.clone());
                assigned_names(std::slice::from_ref(&l.value), out);
            }
            Node::ConstStmt(c) => {
                out.insert(c.name.clone());
                assigned_names(std::slice::from_ref(&c.value), out);
            }
            Node::VarStmt(v) => {
                out.insert(v.name.clone());
            }
            Node::BlockStmt(b) | Node::ArenaStmt(b) => assigned_names(&b.body, out),
            Node::IfExpr(i) => {
                assigned_names(&i.then_block, out);
                if let Some(b) = &i.else_block {
                    assigned_names(b, out);
                }
            }
            Node::WhileStmt(w) => assigned_names(&w.body, out),
            Node::ForStmt(f) => {
                out.insert(f.var_name.clone());
                assigned_names(&f.body, out);
            }
            Node::ExprStmt(e) => assigned_names(std::slice::from_ref(e), out),
            _ => {}
        }
    }
}

/// Does this subtree call any of `names`?
pub(crate) fn calls_any(node: &Node, names: &HashSet<String>) -> bool {
    match node {
        Node::CallExpr(c) => {
            names.contains(&c.func_name) || c.args.iter().any(|a| calls_any(a, names))
        }
        Node::BinaryExpr(b) => calls_any(&b.left, names) || calls_any(&b.right, names),
        Node::FieldExpr(f) => calls_any(&f.expr, names),
        Node::IfExpr(i) => {
            calls_any(&i.cond, names)
                || i.then_block.iter().any(|n| calls_any(n, names))
                || i.else_block.as_ref().is_some_and(|b| b.iter().any(|n| calls_any(n, names)))
        }
        Node::BlockStmt(b) | Node::ArenaStmt(b) => b.body.iter().any(|n| calls_any(n, names)),
        Node::ExprStmt(e) => calls_any(e, names),
        Node::LetStmt(l) => calls_any(&l.value, names),
        Node::ConstStmt(c) => calls_any(&c.value, names),
        Node::AssignStmt(a) => calls_any(&a.value, names) || calls_any(&a.target, names),
        Node::ReturnStmt(r) => r.value.as_ref().is_some_and(|v| calls_any(v, names)),
        Node::WhileStmt(w) => {
            calls_any(&w.cond, names) || w.body.iter().any(|n| calls_any(n, names))
        }
        Node::ForStmt(f) => {
            calls_any(&f.start, names)
                || f.end.as_ref().is_some_and(|e| calls_any(e, names))
                || f.body.iter().any(|n| calls_any(n, names))
        }
        Node::IndexExpr(i) => calls_any(&i.target, names) || calls_any(&i.index, names),
        Node::BorrowExpr(b) => calls_any(&b.expr, names),
        Node::MoveExpr(m) => calls_any(&m.expr, names),
        Node::DerefExpr(d) => calls_any(&d.expr, names),
        Node::CastExpr(c) => calls_any(&c.expr, names),
        Node::TryExpr(t) => calls_any(&t.expr, names),
        _ => false,
    }
}

/// All plain call names in a body (call graph edges).
pub(crate) fn call_names(nodes: &[Node], out: &mut HashSet<String>) {
    for n in nodes {
        match n {
            Node::CallExpr(c) => {
                if c.callee.is_none() {
                    out.insert(c.func_name.clone());
                }
                call_names(&c.args, out);
            }
            Node::BinaryExpr(b) => {
                call_names(std::slice::from_ref(&b.left), out);
                call_names(std::slice::from_ref(&b.right), out);
            }
            Node::IfExpr(i) => {
                call_names(std::slice::from_ref(&i.cond), out);
                call_names(&i.then_block, out);
                if let Some(b) = &i.else_block {
                    call_names(b, out);
                }
            }
            Node::BlockStmt(b) | Node::ArenaStmt(b) => call_names(&b.body, out),
            Node::ExprStmt(e) => call_names(std::slice::from_ref(e), out),
            Node::LetStmt(l) => call_names(std::slice::from_ref(&l.value), out),
            Node::ConstStmt(c) => call_names(std::slice::from_ref(&c.value), out),
            Node::AssignStmt(a) => {
                call_names(std::slice::from_ref(&a.value), out);
                call_names(std::slice::from_ref(&a.target), out);
            }
            Node::ReturnStmt(r) => {
                if let Some(v) = &r.value {
                    call_names(std::slice::from_ref(v), out);
                }
            }
            Node::WhileStmt(w) => {
                call_names(std::slice::from_ref(&w.cond), out);
                call_names(&w.body, out);
            }
            Node::ForStmt(f) => {
                call_names(&f.body, out);
            }
            Node::FieldExpr(f) => call_names(std::slice::from_ref(&f.expr), out),
            Node::IndexExpr(i) => {
                call_names(std::slice::from_ref(&i.target), out);
                call_names(std::slice::from_ref(&i.index), out);
            }
            _ => {}
        }
    }
}

