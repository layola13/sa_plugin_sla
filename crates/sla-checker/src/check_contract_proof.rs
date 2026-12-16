//! contract-attr 55859 (S3): predicate/linear evaluation for
//! the 1A prover (see check_contract_lin for the arithmetic
//! engine and check_contract_exec for symbolic execution).

use crate::check_contract_exec::Mode;
use crate::check_contract_lin::*;
use crate::checker::Checker;
use crate::diag::{CheckResult, Diagnostic, ErrorKind};
use crate::types_util::peel_borrow_pointer;
use sla_ast::decls::{ContractKind, FuncDecl, Program};
use sla_ast::exprs::{BinaryOp, Literal};
use sla_ast::node::Node;
use sla_ast::types::{Primitive, Type};
use std::collections::{HashMap, HashSet};

// ---- prover ----------------------------------------------------------------

pub(crate) struct Unsupported(pub(crate) String);

pub(crate) type PResult<T> = Result<T, Unsupported>;

pub(crate) fn unsup<T>(why: impl Into<String>) -> PResult<T> {
    Err(Unsupported(why.into()))
}

/// Leaf resolution for predicate/linear evaluation.
pub(crate) enum Subst<'a> {
    /// Own function entry: params/places are entry variables.
    Entry,
    /// Own function exit: `result` bound, `old(...)` = entry.
    Exit { result: Option<Lin>, result_place: Option<String> },
    /// Call site: callee params bound to argument values.
    Call { args: &'a [(Lin, Option<String>)] },
    /// Call site, assuming the callee `@ensures`: params bound
    /// to argument (entry) values, `result` to a fresh variable.
    CallEnsures { args: &'a [(Lin, Option<String>)], result: Lin },
}

pub(crate) struct Prover<'a> {
    pub(crate) checker: &'a Checker,
    pub(crate) funcs: HashMap<String, &'a FuncDecl>,
    pub(crate) contracted: HashSet<String>,
}

impl<'a> Prover<'a> {
    pub(crate) fn err001(&self, caller: &str, callee: &FuncDecl, line: u32, call_line: u32, why: &str) -> Diagnostic {
        // S4b two points: the @requires declaration line plus
        // the failing call site (CallExpr.line, S4a).
        Diagnostic::marked(
            ErrorKind::ContractRequiresUnproven,
            "SLA-CONTRACT-001",
            format!(
                "SLA-CONTRACT-001: call to `{}` in fn `{caller}` does not prove its @requires at line {line} ({why}); fix: guard the call, strengthen `{caller}`'s @requires, or pass a satisfying value",
                callee.name
            ),
        )
        .with_point("contract", line)
        .with_point("call-site", call_line)
    }
    pub(crate) fn err002(&self, func: &FuncDecl, line: u32, exit_line: u32, why: &str) -> Diagnostic {
        // S4b two points: the @ensures declaration line plus
        // the failing exit point (ReturnStmt.line, S4a) when
        // the exit is a concrete return.
        Diagnostic::marked(
            ErrorKind::ContractEnsuresUnproven,
            "SLA-CONTRACT-002",
            format!(
                "SLA-CONTRACT-002: @ensures at line {line} of fn `{}` is not proved ({why}); fix: strengthen @requires, fix the body, or restate the contract",
                func.name
            ),
        )
        .with_point("contract", line)
        .with_point("exit", exit_line)
    }

    pub(crate) fn contract_width(&self, f: &FuncDecl) -> (i128, i128) {
        for p in &f.params {
            if let Some(pr) = prim_of(&p.ty) {
                return int_range(pr);
            }
        }
        if let Some(pr) = prim_of(&f.ret_ty) {
            return int_range(pr);
        }
        int_range(Primitive::I64)
    }

    pub(crate) fn field_width(&self, base_ty: &Type, field: &str) -> (i128, i128) {
        if field == "len" {
            return int_range(Primitive::U64);
        }
        if let Type::UserDefined(u) = peel_borrow_pointer(base_ty) {
            if let Some(info) = self.checker.structs.get(&u.name) {
                if let Some(ty) = info.field_ty(field) {
                    if let Some(pr) = prim_of(ty) {
                        return int_range(pr);
                    }
                }
            }
        }
        int_range(Primitive::I64)
    }

    pub(crate) fn param_width(&self, f: &FuncDecl, name: &str) -> (i128, i128) {
        for p in &f.params {
            if p.name == name {
                if let Some(pr) = prim_of(&p.ty) {
                    return int_range(pr);
                }
                if matches!(peel_borrow_pointer(&p.ty), Type::Primitive(Primitive::Boolean)) {
                    return (0, 1);
                }
            }
        }
        self.contract_width(f)
    }

    /// Width of a place key of `f` (`s.x`, `len(v)`, `s.len`).
    pub(crate) fn place_width(&self, f: &FuncDecl, key: &str) -> (i128, i128) {
        if key.starts_with("len(") {
            return int_range(Primitive::Usize);
        }
        let mut parts = key.splitn(2, '.');
        let base = parts.next().unwrap_or(key);
        let Some(rest) = parts.next() else {
            return self.param_width(f, base);
        };
        let base_ty = if base == "result" {
            Some((*f.ret_ty).clone())
        } else {
            f.params.iter().find(|p| p.name == base).map(|p| (*p.ty).clone())
        };
        match base_ty {
            Some(ty) => {
                let field = rest.split('.').next().unwrap_or(rest);
                self.field_width(&ty, field)
            }
            None => self.contract_width(f),
        }
    }

    pub(crate) fn entry_state(&self, f: &FuncDecl) -> PResult<State> {
        let mut st = State {
            ctx: Vec::new(),
            env: HashMap::new(),
            widths: HashMap::new(),
            assigned_bases: HashSet::new(),
            fresh: 0,
        };
        for p in &f.params {
            st.widths.insert(p.name.clone(), self.param_width(f, &p.name));
        }
        for attr in &f.contracts {
            if attr.kind == ContractKind::Requires {
                let mut ovf = Vec::new();
                let atoms = self.eval_prop(&mut st, f, &attr.predicate, &Subst::Entry, &mut ovf)?;
                st.ctx.extend(atoms);
            }
        }
        Ok(st)
    }

    // -- leaf resolution --

    pub(crate) fn resolve_place(
        &self,
        st: &mut State,
        f: &FuncDecl,
        key: &str,
        subst: &Subst,
    ) -> PResult<Lin> {
        match subst {
            Subst::Entry => Ok(st.place(key, self.place_width(f, key))),
            Subst::Exit { result, result_place } => {
                if key == "result" {
                    return result.clone().ok_or_else(|| Unsupported("result of a void exit".into()));
                }
                if let Some(rest) = key.strip_prefix("result.") {
                    if let Some(rp) = result_place {
                        let k = format!("{rp}.{rest}");
                        return Ok(st.place(&k, self.place_width(f, key)));
                    }
                    return unsup("result field of a non-place return value is outside the 1A proof subset");
                }
                Ok(st.place(key, self.place_width(f, key)))
            }
            Subst::Call { args } | Subst::CallEnsures { args, .. } => {
                if key == "result" {
                    if let Subst::CallEnsures { result, .. } = subst {
                        return Ok(result.clone());
                    }
                    return unsup("result in a callee @requires");
                }
                if let Some(rest) = key.strip_prefix("result.") {
                    let _ = rest;
                    return Ok(st.fresh_var(self.place_width(f, key)));
                }
                let base = key.split('.').next().unwrap_or(key);
                let idx = f.params.iter().position(|p| p.name == base);
                let Some(idx) = idx else {
                    return unsup(format!("name `{base}` is not a callee parameter"));
                };
                let (arg_lin, arg_place) = &args[idx];
                if key == base {
                    return Ok(arg_lin.clone());
                }
                let rest = &key[base.len() + 1..];
                match arg_place {
                    Some(ap) => {
                        let k = format!("{ap}.{rest}");
                        Ok(st.place(&k, self.place_width(f, key)))
                    }
                    None => unsup("callee field contract over a non-place argument is outside the 1A proof subset"),
                }
            }
        }
    }

    pub(crate) fn resolve_len(
        &self,
        st: &mut State,
        f: &FuncDecl,
        arg: &Node,
        subst: &Subst,
        old: bool,
    ) -> PResult<Lin> {
        let Some(pk) = place_key(arg) else {
            return unsup("len(...) of a non-place is outside the 1A proof subset");
        };
        let key = format!("len({pk})");
        match subst {
            Subst::Call { args } | Subst::CallEnsures { args, .. } => {
                let base = pk.split('.').next().unwrap_or(&pk);
                let Some(idx) = f.params.iter().position(|p| p.name == base) else {
                    return unsup("len(...) of a non-parameter in a callee predicate");
                };
                match &args[idx].1 {
                    Some(ap) => {
                        let rest = if pk.len() > base.len() { &pk[base.len()..] } else { "" };
                        Ok(st.place(&format!("len({ap}{rest})"), int_range(Primitive::Usize)))
                    }
                    None => Ok(st.fresh_var(int_range(Primitive::Usize))),
                }
            }
            Subst::Exit { .. } if old => {
                // Entry snapshot: the entry variable itself, even if
                // the base was assigned since.
                st.widths.entry(key.clone()).or_insert(int_range(Primitive::Usize));
                Ok(Lin::var(&key))
            }
            _ => Ok(st.place(&key, int_range(Primitive::Usize))),
        }
    }

    // -- linear / proposition evaluation (no forking) --

    pub(crate) fn eval_lin(
        &self,
        st: &mut State,
        f: &FuncDecl,
        node: &Node,
        subst: &Subst,
        ovf: &mut Vec<Lin>,
    ) -> PResult<Lin> {
        let width = self.contract_width(f);
        match node {
            Node::Literal(Literal::IntVal(v)) => Ok(Lin::konst(*v as i128)),
            Node::Literal(Literal::BoolVal(b)) => Ok(Lin::konst(if *b { 1 } else { 0 })),
            Node::Identifier(name) => {
                if name == "result" || f.params.iter().any(|p| &p.name == name) {
                    self.resolve_place(st, f, name, subst)
                } else if matches!(subst, Subst::Entry | Subst::Exit { .. }) {
                    // A body local (only reached from body eval,
                    // which passes Entry-shaped resolution via env).
                    Ok(st.place(name, width))
                } else {
                    unsup(format!("name `{name}` is not in scope for the proof"))
                }
            }
            Node::FieldExpr(_) => {
                let Some(key) = place_key(node) else {
                    return unsup("field access on a non-place value is outside the 1A proof subset");
                };
                self.resolve_place(st, f, &key, subst)
            }
            Node::CallExpr(c) if c.func_name == "len" && c.callee.is_none() && c.args.len() == 1 => {
                self.resolve_len(st, f, &c.args[0], subst, false)
            }
            Node::CallExpr(c) if c.func_name == "old" && c.callee.is_none() && c.args.len() == 1 => {
                let arg = &c.args[0];
                if let Node::CallExpr(lc) = arg {
                    if lc.func_name == "len" && lc.args.len() == 1 {
                        return self.resolve_len(st, f, &lc.args[0], subst, true);
                    }
                }
                let Some(key) = place_key(arg) else {
                    return unsup("old(...) of a non-place is outside the 1A proof subset");
                };
                match subst {
                    Subst::Exit { .. } => {
                        let w = self.place_width(f, &key);
                        st.widths.entry(key.clone()).or_insert(w);
                        Ok(Lin::var(&key))
                    }
                    Subst::Call { .. } | Subst::CallEnsures { .. } => {
                        self.resolve_place(st, f, &key, subst)
                    }
                    Subst::Entry => unsup("old(...) outside an exit context"),
                }
            }
            Node::BinaryExpr(b) => {
                let l = self.eval_lin(st, f, &b.left, subst, ovf)?;
                let r = self.eval_lin(st, f, &b.right, subst, ovf)?;
                match b.op {
                    BinaryOp::Add => {
                        let v = l.add(&r).ok_or_else(|| Unsupported("coefficient overflow".into()))?;
                        ovf.push(v.clone());
                        Ok(v)
                    }
                    BinaryOp::Sub => {
                        let v = l.sub(&r).ok_or_else(|| Unsupported("coefficient overflow".into()))?;
                        ovf.push(v.clone());
                        Ok(v)
                    }
                    BinaryOp::Mul => {
                        let v = if let Some(k) = l.is_konst() {
                            r.scale(k)
                        } else if let Some(k) = r.is_konst() {
                            l.scale(k)
                        } else {
                            None
                        };
                        let v = v.ok_or_else(|| Unsupported("non-linear multiplication".into()))?;
                        ovf.push(v.clone());
                        Ok(v)
                    }
                    BinaryOp::Mod => {
                        let res = st.fresh_var(width);
                        // 0 <= res
                        st.ctx.push(Atom::Le(res.neg().ok_or_else(|| Unsupported("overflow".into()))?));
                        if let Some(d) = r.is_konst() {
                            if d <= 0 {
                                return unsup("modulo by a non-positive constant");
                            }
                            st.ctx.push(Atom::Le(res.sub(&Lin::konst(d)).and_then(|x| x.plus(1))
                                .ok_or_else(|| Unsupported("overflow".into()))?));
                        } else {
                            // Symbolic divisor: needs d > 0 proved.
                            let dpos = vec![Atom::Le(r.neg().and_then(|n| n.plus(1))
                                .ok_or_else(|| Unsupported("overflow".into()))?)];
                            if !prove(&st.ctx, &dpos, &st.widths) {
                                return unsup("modulo divisor is not proved positive");
                            }
                            st.ctx.push(Atom::Le(res.sub(&r).and_then(|x| x.plus(1))
                                .ok_or_else(|| Unsupported("overflow".into()))?));
                        }
                        // res <= l when l >= 0 is proved.
                        let lpos = vec![Atom::Le(l.neg().ok_or_else(|| Unsupported("overflow".into()))?)];
                        if prove(&st.ctx, &lpos, &st.widths) {
                            st.ctx.push(Atom::Le(res.sub(&l).ok_or_else(|| Unsupported("overflow".into()))?));
                        }
                        Ok(res)
                    }
                    BinaryOp::Div => {
                        let Some(d) = r.is_konst() else {
                            return unsup("division by a non-constant divisor");
                        };
                        if d <= 0 {
                            return unsup("division by a non-positive constant");
                        }
                        let lpos = vec![Atom::Le(l.neg().ok_or_else(|| Unsupported("overflow".into()))?)];
                        if !prove(&st.ctx, &lpos, &st.widths) {
                            return unsup("division of a value not proved non-negative");
                        }
                        let q = st.fresh_var(width);
                        let qd = q.scale(d).ok_or_else(|| Unsupported("overflow".into()))?;
                        st.ctx.push(Atom::Le(qd.sub(&l).ok_or_else(|| Unsupported("overflow".into()))?));
                        st.ctx.push(Atom::Le(l.sub(&qd).and_then(|x| x.plus(1 - d))
                            .ok_or_else(|| Unsupported("overflow".into()))?));
                        Ok(q)
                    }
                    _ => unsup("operator is outside the 1A proof subset"),
                }
            }
            Node::BorrowExpr(b) => self.eval_lin(st, f, &b.expr, subst, ovf),
            Node::MoveExpr(m) => self.eval_lin(st, f, &m.expr, subst, ovf),
            Node::DerefExpr(d) => self.eval_lin(st, f, &d.expr, subst, ovf),
            Node::IndexExpr(_) => Ok(st.fresh_var(width)),
            _ => unsup("expression form is outside the 1A proof subset"),
        }
    }

    pub(crate) fn eval_prop(
        &self,
        st: &mut State,
        f: &FuncDecl,
        node: &Node,
        subst: &Subst,
        ovf: &mut Vec<Lin>,
    ) -> PResult<Vec<Atom>> {
        match node {
            Node::BinaryExpr(b) => match b.op {
                BinaryOp::LogicalAnd => {
                    let mut a = self.eval_prop(st, f, &b.left, subst, ovf)?;
                    a.extend(self.eval_prop(st, f, &b.right, subst, ovf)?);
                    Ok(a)
                }
                BinaryOp::Eq | BinaryOp::Ne | BinaryOp::Lt | BinaryOp::Le
                | BinaryOp::Gt | BinaryOp::Ge => {
                    let l = self.eval_lin(st, f, &b.left, subst, ovf)?;
                    let r = self.eval_lin(st, f, &b.right, subst, ovf)?;
                    let d = l.sub(&r).ok_or_else(|| Unsupported("coefficient overflow".into()))?;
                    let neg = d.neg().ok_or_else(|| Unsupported("coefficient overflow".into()))?;
                    Ok(match b.op {
                        BinaryOp::Eq => vec![Atom::Le(d), Atom::Le(neg)],
                        BinaryOp::Ne => vec![Atom::Ne(d)],
                        BinaryOp::Lt => vec![Atom::Le(d.plus(1).ok_or_else(|| Unsupported("overflow".into()))?)],
                        BinaryOp::Le => vec![Atom::Le(d)],
                        BinaryOp::Gt => vec![Atom::Le(neg.plus(1).ok_or_else(|| Unsupported("overflow".into()))?)],
                        _ => vec![Atom::Le(neg)],
                    })
                }
                _ => unsup("proposition form is outside the 1A proof subset"),
            },
            Node::Literal(Literal::BoolVal(true)) => Ok(Vec::new()),
            Node::Literal(Literal::BoolVal(false)) => Ok(vec![Atom::Le(Lin::konst(1))]),
            Node::Identifier(_) | Node::FieldExpr(_) => {
                let v = self.eval_lin(st, f, node, subst, ovf)?;
                let one = v.sub(&Lin::konst(1)).ok_or_else(|| Unsupported("overflow".into()))?;
                let neg = one.neg().ok_or_else(|| Unsupported("overflow".into()))?;
                Ok(vec![Atom::Le(one), Atom::Le(neg)])
            }
            _ => unsup("proposition form is outside the 1A proof subset"),
        }
    }

    pub(crate) fn prove_overflow(
        &self,
        st: &State,
        terms: &[Lin],
        width: (i128, i128),
    ) -> bool {
        let (lo, hi) = width;
        terms.iter().all(|t| {
            let (Some(a), Some(b)) = (t.plus(-hi), t.neg().and_then(|n| n.plus(lo))) else {
                return false;
            };
            prove(&st.ctx, &[Atom::Le(a), Atom::Le(b)], &st.widths)
        })
    }
}

// ---- program entry ---------------------------------------------------------

impl Checker {
    /// contract-attr 55859 (S3): 1A static proof pass. Runs
    /// after every body has type-checked, so proof failures
    /// are reported against well-typed programs only.
    pub fn check_contract_proofs(&mut self, program: &Program) -> CheckResult<()> {
        let mut funcs: HashMap<String, &FuncDecl> = HashMap::new();
        let mut contracted: HashSet<String> = HashSet::new();
        for decl in &program.decls {
            match decl {
                Node::FuncDecl(f) => {
                    if !f.contracts.is_empty() {
                        contracted.insert(f.name.clone());
                    }
                    funcs.insert(f.name.clone(), f);
                }
                Node::ImplDecl(imp) => {
                    for m in &imp.methods {
                        if let Node::FuncDecl(f) = m {
                            if !f.contracts.is_empty() {
                                return Err(Diagnostic::marked(
                                    ErrorKind::ContractEnsuresUnproven,
                                    "SLA-CONTRACT-002",
                                    format!(
                                        "SLA-CONTRACT-002: contracts on impl method `{}` are outside the 1A proof scope (same-module free functions); fix: move the contract to a free function",
                                        f.name
                                    ),
                                ));
                            }
                        }
                    }
                }
                Node::OverloadDecl(o) => {
                    for m in &o.methods {
                        if let Node::FuncDecl(f) = m {
                            if !f.contracts.is_empty() {
                                return Err(Diagnostic::marked(
                                    ErrorKind::ContractEnsuresUnproven,
                                    "SLA-CONTRACT-002",
                                    format!(
                                        "SLA-CONTRACT-002: contracts on overload method `{}` are outside the 1A proof scope; fix: move the contract to a free function",
                                        f.name
                                    ),
                                ));
                            }
                        }
                    }
                }
                _ => {}
            }
        }
        if contracted.is_empty() {
            return Ok(());
        }
        let prover = Prover { checker: self, funcs, contracted };

        // 005: a contracted function on a call cycle gets no
        // recursive certificate in 1A.
        let mut graph: HashMap<String, HashSet<String>> = HashMap::new();
        for (name, f) in &prover.funcs {
            let mut names = HashSet::new();
            call_names(&f.body, &mut names);
            names.retain(|n| prover.funcs.contains_key(n));
            graph.insert(name.clone(), names);
        }
        for name in &prover.contracted {
            if reaches(&graph, name, name) {
                let f = prover.funcs[name];
                let line = f.contracts.first().map(|a| a.line).unwrap_or(0);
                return Err(Diagnostic::marked(
                    ErrorKind::ContractRecursive,
                    "SLA-CONTRACT-005",
                    format!(
                        "SLA-CONTRACT-005: fn `{name}` is recursive and carries contracts at line {line}; 1A issues no recursive contract certificate; fix: remove the contracts or restructure the recursion"
                    ),
                )
                .with_point("contract", line));
            }
        }

        // Ensures obligations for contracted functions with bodies.
        for f in prover.funcs.values() {
            if f.contracts.is_empty() || f.is_decl_only || f.body.is_empty() {
                continue;
            }
            if !f.contracts.iter().any(|a| a.kind == ContractKind::Ensures) {
                // Still walk the body: its calls carry 001
                // obligations under this function's requires.
                let st = prover.entry_state(f)
                    .map_err(|u| prover.err002(f, prover.ensures_line(f), 0, &u.0))?;
                let _ = prover.exec_block(vec![st], f, &f.body, true, Mode::Caller, 0)?;
                continue;
            }
            if f.body.iter().any(contains_loop) {
                return Err(prover.err002(f, prover.ensures_line(f), 0,
                    "the body contains a loop; 1A does not prove @ensures over loop bodies"));
            }
            let st = prover.entry_state(f)
                .map_err(|u| prover.err002(f, prover.ensures_line(f), 0, &u.0))?;
            let (alive, _exits) = prover.exec_block(vec![st], f, &f.body, true, Mode::Ensures, 0)?;
            let void_ret = matches!(&*f.ret_ty, Type::Primitive(Primitive::VoidType));
            for st in &alive {
                if void_ret {
                    prover.prove_exit(st, f, None, None, 0)?;
                } else {
                    return Err(prover.err002(f, prover.ensures_line(f), 0,
                        "a path reaches the end of the body without a return value"));
                }
            }
        }

        // Call-site obligations inside uncontracted functions
        // (contracted bodies were walked above in both modes).
        for f in prover.funcs.values() {
            if !f.contracts.is_empty() || f.is_decl_only || f.body.is_empty() {
                continue;
            }
            let mut names = HashSet::new();
            call_names(&f.body, &mut names);
            if names.iter().all(|n| !prover.contracted.contains(n)) {
                continue;
            }
            let st = prover.entry_state(f)
                .map_err(|u| Diagnostic::marked(ErrorKind::CompileError, "OutOfSlice", u.0))?;
            let _ = prover.exec_block(vec![st], f, &f.body, true, Mode::Caller, 0)?;
        }
        Ok(())
    }
}

fn reaches(graph: &HashMap<String, HashSet<String>>, from: &str, target: &str) -> bool {
    let mut seen: HashSet<String> = HashSet::new();
    let mut stack: Vec<String> = graph.get(from).map(|s| s.iter().cloned().collect()).unwrap_or_default();
    while let Some(n) = stack.pop() {
        if n == target {
            return true;
        }
        if seen.insert(n.clone()) {
            if let Some(next) = graph.get(&n) {
                stack.extend(next.iter().cloned());
            }
        }
    }
    false
}

