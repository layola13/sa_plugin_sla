//! contract-attr 55859 (S3): symbolic execution for the 1A
//! prover — ensures per exit, call-site requires per call.

use crate::check_contract_lin::*;
use crate::check_contract_proof::{Prover, Subst};
use crate::diag::{Diagnostic, ErrorKind};
use sla_ast::decls::{ContractKind, FuncDecl};
use sla_ast::node::Node;
use std::collections::{HashMap, HashSet};

// ---- symbolic execution ----------------------------------------------------

#[derive(Clone, Copy, PartialEq)]
pub(crate) enum Mode {
    /// Prove this function's own `@ensures`; body ops are
    /// overflow-checked; unsupported forms are loud (002).
    Ensures,
    /// Prove call-site `@requires` inside this function;
    /// unsupported forms are loud only when they may hide a
    /// contracted call (001).
    Caller,
}

impl<'a> Prover<'a> {
    pub(crate) fn unsupported_err(&self, mode: Mode, f: &FuncDecl, node: &Node, why: &str) -> Option<Diagnostic> {
        match mode {
            Mode::Ensures => {
                let line = f.contracts.iter()
                    .find(|a| a.kind == ContractKind::Ensures)
                    .map(|a| a.line).unwrap_or(0);
                Some(self.err002(f, line, 0, why))
            }
            Mode::Caller => {
                if calls_any(node, &self.contracted) {
                    let callee = self.funcs.values()
                        .find(|g| !g.contracts.is_empty())
                        .copied();
                    callee.map(|g| {
                        let line = g.contracts.iter()
                            .find(|a| a.kind == ContractKind::Requires)
                            .map(|a| a.line).unwrap_or(0);
                        let call_line = match node {
                            Node::CallExpr(c) => c.line,
                            _ => 0,
                        };
                        self.err001(&f.name, g, line, call_line, why)
                    })
                } else {
                    None
                }
            }
        }
    }

    /// Evaluate an expression in every live state. Returns the
    /// forked states with their values. Call obligations are
    /// discharged here (001 on failure).
    pub(crate) fn eval_expr(
        &self,
        states: Vec<State>,
        f: &FuncDecl,
        node: &Node,
        mode: Mode,
        ovf: &mut Vec<Lin>,
    ) -> Result<Vec<(State, Lin)>, Diagnostic> {
        let mut out: Vec<(State, Lin)> = Vec::new();
        for mut st in states {
            match node {
                Node::CallExpr(c) if c.callee.is_none() && c.func_name != "len" && c.func_name != "old" => {
                    // Evaluate arguments left to right.
                    let mut cur: Vec<(State, Vec<(Lin, Option<String>)>)> =
                        vec![(st, Vec::new())];
                    for arg in &c.args {
                        let mut next = Vec::new();
                        for (s, acc) in cur {
                            let mut aovf = Vec::new();
                            let vals = self.eval_expr(vec![s], f, arg, mode, &mut aovf)?;
                            for (s2, v) in vals {
                                if mode == Mode::Ensures {
                                    let w = self.contract_width(f);
                                    if !self.prove_overflow(&s2, &aovf, w) {
                                        return Err(self.err002(f, self.ensures_line(f), 0,
                                            "an argument operation is not proved inside the contract width"));
                                    }
                                }
                                let mut acc2 = acc.clone();
                                acc2.push((v, place_key(arg)));
                                next.push((s2, acc2));
                            }
                        }
                        cur = next;
                        if cur.len() > MAX_STATES {
                            return Err(self.state_cap_err(mode, f));
                        }
                    }
                    for (mut s, args) in cur {
                        let callee = self.funcs.get(&c.func_name).copied();
                        match callee {
                            Some(g) if !g.contracts.is_empty() => {
                                if args.len() != g.params.len() {
                                    let v = s.fresh_var(self.contract_width(f));
                                    out.push((s, v));
                                    continue;
                                }
                                let subst = Subst::Call { args: &args };
                                for attr in &g.contracts {
                                    if attr.kind == ContractKind::Requires {
                                        let mut rovf = Vec::new();
                                        let goal = self.eval_prop(&mut s, g, &attr.predicate, &subst, &mut rovf)
                                            .map_err(|u| self.err001(&f.name, g, attr.line, c.line, &u.0))?;
                                        if !prove(&s.ctx, &goal, &s.widths) {
                                            return Err(self.err001(&f.name, g, attr.line, c.line,
                                                "the caller context does not imply it"));
                                        }
                                        if !self.prove_overflow(&s, &rovf, self.contract_width(g)) {
                                            return Err(self.err001(&f.name, g, attr.line, c.line,
                                                "a @requires subterm is not proved inside the contract width at this call"));
                                        }
                                    }
                                }
                                // Assume @ensures over a fresh result.
                                let res = s.fresh_var(self.contract_width(g));
                                let subst2 = Subst::CallEnsures { args: &args, result: res.clone() };
                                for attr in &g.contracts {
                                    if attr.kind == ContractKind::Ensures {
                                        let mut eovf = Vec::new();
                                        if let Ok(atoms) = self.eval_prop(&mut s, g, &attr.predicate, &subst2, &mut eovf) {
                                            s.ctx.extend(atoms);
                                        }
                                    }
                                }
                                out.push((s, res));
                            }
                            _ => {
                                let v = s.fresh_var(self.contract_width(f));
                                out.push((s, v));
                            }
                        }
                    }
                }
                Node::IfExpr(i) => {
                    let branches = self.fork_if(vec![st], f, i, mode)?;
                    for (s, block) in branches {
                        let vals = self.exec_block_value(vec![s], f, block, mode)?;
                        out.extend(vals);
                    }
                }
                _ => {
                    match self.eval_lin(&mut st, f, node, &Subst::Entry, ovf) {
                        Ok(v) => out.push((st, v)),
                        Err(u) => {
                            if let Some(d) = self.unsupported_err(mode, f, node, &u.0) {
                                return Err(d);
                            }
                            let v = st.fresh_var(self.contract_width(f));
                            out.push((st, v));
                        }
                    }
                }
            }
            if out.len() > MAX_STATES {
                return Err(self.state_cap_err(mode, f));
            }
        }
        Ok(out)
    }

    pub(crate) fn ensures_line(&self, f: &FuncDecl) -> u32 {
        f.contracts.iter()
            .find(|a| a.kind == ContractKind::Ensures)
            .map(|a| a.line).unwrap_or(0)
    }

    pub(crate) fn state_cap_err(&self, mode: Mode, f: &FuncDecl) -> Diagnostic {
        match mode {
            Mode::Ensures => self.err002(f, self.ensures_line(f), 0,
                "the proof state space exceeds the 1A bound"),
            Mode::Caller => Diagnostic::marked(
                ErrorKind::ContractRequiresUnproven,
                "SLA-CONTRACT-001",
                format!("SLA-CONTRACT-001: proof state space in fn `{}` exceeds the 1A bound; fix: simplify the branching around the contracted call", f.name),
            )
            .with_point("contract", f.contracts.iter().find(|a| a.kind == ContractKind::Requires).map(|a| a.line).unwrap_or(0)),
        }
    }

    /// Fork states on an if condition: (state, block) pairs.
    pub(crate) fn fork_if(
        &self,
        states: Vec<State>,
        f: &FuncDecl,
        i: &sla_ast::exprs::IfExpr,
        mode: Mode,
    ) -> Result<Vec<(State, Vec<Node>)>, Diagnostic> {
        if i.let_chain.is_some() {
            let node = Node::IfExpr(i.clone());
            if let Some(d) = self.unsupported_err(mode, f, &node, "if-let conditions are outside the 1A proof subset") {
                return Err(d);
            }
            return Ok(states.into_iter().map(|s| (s, i.then_block.clone())).collect());
        }
        let mut out = Vec::new();
        for mut st in states {
            let mut ovf = Vec::new();
            let cond = self.eval_prop(&mut st, f, &i.cond, &Subst::Entry, &mut ovf)
                .map_err(|u| match self.unsupported_err(mode, f, &i.cond, &u.0) {
                    Some(d) => d,
                    None => Diagnostic::marked(ErrorKind::CompileError, "OutOfSlice", u.0.clone()),
                });
            let cond = match cond {
                Ok(c) => c,
                Err(d) => {
                    if d.marker == Some("OutOfSlice") {
                        // Caller mode, no contracted call hidden:
                        // take both branches with no facts.
                        out.push((st.clone(), i.then_block.clone()));
                        if let Some(b) = &i.else_block {
                            out.push((st, b.clone()));
                        } else {
                            out.push((st, Vec::new()));
                        }
                        continue;
                    }
                    return Err(d);
                }
            };
            if mode == Mode::Ensures && !self.prove_overflow(&st, &ovf, self.contract_width(f)) {
                return Err(self.err002(f, self.ensures_line(f), 0,
                    "a condition operation is not proved inside the contract width"));
            }
            let mut then_st = st.clone();
            then_st.ctx.extend(cond.iter().cloned());
            out.push((then_st, i.then_block.clone()));
            // Else: negate the conjunction (one alternative per atom).
            if cond.is_empty() {
                // Condition is `true`: else is dead.
            } else {
                for atom in &cond {
                    if let Some(neg) = atom.negated() {
                        let mut else_st = st.clone();
                        else_st.ctx.extend(neg);
                        out.push((else_st, i.else_block.clone().unwrap_or_default()));
                    }
                }
            }
        }
        if out.len() > MAX_STATES {
            return Err(self.state_cap_err(mode, f));
        }
        Ok(out)
    }

    /// Execute a block whose value is its tail expression.
    pub(crate) fn exec_block_value(
        &self,
        states: Vec<State>,
        f: &FuncDecl,
        block: Vec<Node>,
        mode: Mode,
    ) -> Result<Vec<(State, Lin)>, Diagnostic> {
        let (alive, exits) = self.exec_block(states, f, &block, true, mode, 0)?;
        let mut out = exits;
        for st in alive {
            // Fell through without a value: fresh (void-ish path).
            let mut st = st;
            let v = st.fresh_var(self.contract_width(f));
            out.push((st, v));
        }
        Ok(out)
    }

    /// Execute statements. Returns (alive states, exit values
    /// from `return`/tail). In Ensures mode exits are proved
    /// inline and only alive states matter.
    pub(crate) fn exec_block(
        &self,
        states: Vec<State>,
        f: &FuncDecl,
        block: &[Node],
        tail_value: bool,
        mode: Mode,
        loop_depth: usize,
    ) -> Result<(Vec<State>, Vec<(State, Lin)>), Diagnostic> {
        // Block-scoped names: restore their prior bindings after.
        let mut scoped: HashSet<String> = HashSet::new();
        for n in block {
            match n {
                Node::LetStmt(l) => { scoped.insert(l.name.clone()); }
                Node::ConstStmt(c) => { scoped.insert(c.name.clone()); }
                Node::VarStmt(v) => { scoped.insert(v.name.clone()); }
                _ => {}
            }
        }
        let saved: Vec<(HashMap<String, Option<Lin>>, HashSet<String>)> = states
            .iter()
            .map(|s| {
                (
                    scoped.iter().map(|k| (k.clone(), s.env.get(k).cloned())).collect(),
                    s.assigned_bases.clone(),
                )
            })
            .collect();
        let mut alive = states;
        let mut exits: Vec<(State, Lin)> = Vec::new();
        let last = block.len().saturating_sub(1);
        for (idx, node) in block.iter().enumerate() {
            if alive.is_empty() {
                break;
            }
            let is_tail = tail_value && idx == last;
            let (next, mut ex) = self.exec_stmt(alive, f, node, is_tail, mode, loop_depth)?;
            alive = next;
            exits.append(&mut ex);
        }
        // Restore scoped bindings on alive states (pairwise by
        // construction order is not preserved through forks, so
        // restore by name from the union of saved values: a name
        // scoped here must not leak; outer value restored only
        // when every entry state agreed on it).
        for st in &mut alive {
            for name in &scoped {
                let mut vals = saved.iter().map(|(m, _)| m.get(name).cloned().flatten());
                let first = vals.next().flatten();
                if vals.all(|v| v == first) {
                    match first {
                        Some(v) => { st.env.insert(name.clone(), v); }
                        None => { st.env.remove(name); }
                    }
                } else {
                    st.env.remove(name);
                }
            }
        }
        Ok((alive, exits))
    }

    pub(crate) fn exec_stmt(
        &self,
        states: Vec<State>,
        f: &FuncDecl,
        node: &Node,
        is_tail: bool,
        mode: Mode,
        loop_depth: usize,
    ) -> Result<(Vec<State>, Vec<(State, Lin)>), Diagnostic> {
        let mut exits: Vec<(State, Lin)> = Vec::new();
        match node {
            Node::LetStmt(l) => {
                let mut ovf = Vec::new();
                let vals = self.eval_expr(states, f, &l.value, mode, &mut ovf)?;
                let mut out = Vec::new();
                for (mut st, v) in vals {
                    self.check_ovf(&st, &ovf, f, mode)?;
                    let w = l.ty.as_ref().and_then(|t| prim_of(t)).map(int_range)
                        .unwrap_or_else(|| self.contract_width(f));
                    st.widths.insert(l.name.clone(), w);
                    st.env.insert(l.name.clone(), v);
                    out.push(st);
                }
                Ok((out, exits))
            }
            Node::ConstStmt(c) => {
                let mut ovf = Vec::new();
                let vals = self.eval_expr(states, f, &c.value, mode, &mut ovf)?;
                let mut out = Vec::new();
                for (mut st, v) in vals {
                    self.check_ovf(&st, &ovf, f, mode)?;
                    st.env.insert(c.name.clone(), v);
                    out.push(st);
                }
                Ok((out, exits))
            }
            Node::VarStmt(v) => {
                let mut out = Vec::new();
                for mut st in states {
                    let w = prim_of(&v.ty).map(int_range).unwrap_or_else(|| self.contract_width(f));
                    let fresh = st.fresh_var(w);
                    st.widths.insert(v.name.clone(), w);
                    st.env.insert(v.name.clone(), fresh);
                    out.push(st);
                }
                Ok((out, exits))
            }
            Node::AssignStmt(a) => {
                let mut ovf = Vec::new();
                let vals = self.eval_expr(states, f, &a.value, mode, &mut ovf)?;
                let mut out = Vec::new();
                for (mut st, v) in vals {
                    self.check_ovf(&st, &ovf, f, mode)?;
                    match place_key(&a.target) {
                        Some(k) => st.assign(&k, v),
                        None => {
                            if let Some(d) = self.unsupported_err(mode, f, node,
                                "assignment to a non-place target is outside the 1A proof subset") {
                                return Err(d);
                            }
                        }
                    }
                    out.push(st);
                }
                Ok((out, exits))
            }
            Node::BlockStmt(b) | Node::ArenaStmt(b) => {
                self.exec_block(states, f, &b.body, is_tail, mode, loop_depth)
            }
            Node::ExprStmt(e) => {
                if is_tail {
                    let mut ovf = Vec::new();
                    let vals = self.eval_expr(states, f, e, mode, &mut ovf)?;
                    let mut out = Vec::new();
                    for (st, v) in vals {
                        self.check_ovf(&st, &ovf, f, mode)?;
                        exits.push((st.clone(), v.clone()));
                        out.push(st);
                    }
                    // Tail value also exits in Ensures mode.
                    if mode == Mode::Ensures {
                        for (st, v) in &exits {
                            self.prove_exit(st, f, Some(v.clone()), place_key(e), 0)?;
                        }
                        return Ok((Vec::new(), exits));
                    }
                    Ok((out, exits))
                } else {
                    let mut ovf = Vec::new();
                    let vals = self.eval_expr(states, f, e, mode, &mut ovf)?;
                    let mut out = Vec::new();
                    for (st, _) in vals {
                        self.check_ovf(&st, &ovf, f, mode)?;
                        out.push(st);
                    }
                    Ok((out, exits))
                }
            }
            Node::IfExpr(i) => {
                let branches = self.fork_if(states, f, i, mode)?;
                let mut out = Vec::new();
                for (st, block) in branches {
                    let (alive, ex) = self.exec_block(vec![st], f, &block, is_tail, mode, loop_depth)?;
                    out.extend(alive);
                    exits.extend(ex);
                }
                if out.len() > MAX_STATES {
                    return Err(self.state_cap_err(mode, f));
                }
                Ok((out, exits))
            }
            Node::ReturnStmt(r) => {
                match &r.value {
                    Some(v) => {
                        let mut ovf = Vec::new();
                        let vals = self.eval_expr(states, f, v, mode, &mut ovf)?;
                        for (st, val) in vals {
                            self.check_ovf(&st, &ovf, f, mode)?;
                            if mode == Mode::Ensures {
                                self.prove_exit(&st, f, Some(val.clone()), place_key(v), r.line)?;
                            }
                            exits.push((st, val));
                        }
                    }
                    None => {
                        for st in states {
                            if mode == Mode::Ensures {
                                self.prove_exit(&st, f, None, None, r.line)?;
                            }
                            exits.push((st, Lin::konst(0)));
                        }
                    }
                }
                Ok((Vec::new(), exits))
            }
            Node::WhileStmt(w) => {
                if mode == Mode::Ensures {
                    return Err(self.err002(f, self.ensures_line(f), 0,
                        "the body contains a loop; 1A does not prove @ensures over loop bodies"));
                }
                if loop_depth >= MAX_LOOP_DEPTH {
                    if let Some(d) = self.unsupported_err(mode, f, node, "loop nesting exceeds the 1A proof bound") {
                        return Err(d);
                    }
                    return Ok((states, exits));
                }
                let mut assigned = HashSet::new();
                assigned_names(&w.body, &mut assigned);
                let mut out = Vec::new();
                for st in states {
                    // Exit state: havoc loop-assigned names.
                    let mut exit_st = self.havoc(st.clone(), &assigned);
                    let mut ovf = Vec::new();
                    if let Ok(cond) = self.eval_prop(&mut exit_st, f, &w.cond, &Subst::Entry, &mut ovf) {
                        let cond_vars_free = cond.iter().all(|a| {
                            a.lin().terms.keys().all(|k| {
                                !assigned.contains(k.split(['.', '(']).next().unwrap_or(k))
                            })
                        });
                        if cond_vars_free {
                            for atom in &cond {
                                if let Some(neg) = atom.negated() {
                                    exit_st.ctx.extend(neg);
                                    break;
                                }
                            }
                        }
                    }
                    out.push(exit_st);
                    // Body passes: entry env, then havoc env.
                    for pass in 0..2 {
                        let mut body_st = if pass == 0 { st.clone() } else { self.havoc(st.clone(), &assigned) };
                        let mut ovf = Vec::new();
                        if let Ok(cond) = self.eval_prop(&mut body_st, f, &w.cond, &Subst::Entry, &mut ovf) {
                            body_st.ctx.extend(cond);
                        }
                        let _ = self.exec_block(vec![body_st], f, &w.body, false, mode, loop_depth + 1)?;
                    }
                }
                Ok((out, exits))
            }
            Node::ForStmt(fr) => {
                if mode == Mode::Ensures {
                    return Err(self.err002(f, self.ensures_line(f), 0,
                        "the body contains a loop; 1A does not prove @ensures over loop bodies"));
                }
                if loop_depth >= MAX_LOOP_DEPTH {
                    if let Some(d) = self.unsupported_err(mode, f, node, "loop nesting exceeds the 1A proof bound") {
                        return Err(d);
                    }
                    return Ok((states, exits));
                }
                let mut assigned = HashSet::new();
                assigned_names(&fr.body, &mut assigned);
                assigned.insert(fr.var_name.clone());
                let mut out = Vec::new();
                for st in states {
                    out.push(self.havoc(st.clone(), &assigned));
                    for pass in 0..2 {
                        let mut body_st = if pass == 0 { st.clone() } else { self.havoc(st.clone(), &assigned) };
                        let w = self.contract_width(f);
                        let var = body_st.fresh_var(w);
                        body_st.env.insert(fr.var_name.clone(), var);
                        let _ = self.exec_block(vec![body_st], f, &fr.body, false, mode, loop_depth + 1)?;
                    }
                }
                Ok((out, exits))
            }
            Node::BreakStmt(_) | Node::ContinueStmt(_) => Ok((Vec::new(), exits)),
            _ => {
                if let Some(d) = self.unsupported_err(mode, f, node,
                    "this statement form is outside the 1A proof subset") {
                    return Err(d);
                }
                Ok((states, exits))
            }
        }
    }

    pub(crate) fn havoc(&self, mut st: State, names: &HashSet<String>) -> State {
        for n in names {
            let w = st.widths.get(n).copied().unwrap_or_else(|| (i64::MIN as i128, i64::MAX as i128));
            let v = st.fresh_var(w);
            st.assign(n, v);
        }
        st
    }

    pub(crate) fn check_ovf(&self, st: &State, ovf: &[Lin], f: &FuncDecl, mode: Mode) -> Result<(), Diagnostic> {
        if mode == Mode::Ensures && !self.prove_overflow(st, ovf, self.contract_width(f)) {
            return Err(self.err002(f, self.ensures_line(f), 0,
                "a body operation is not proved inside the contract width (wraparound is never assumed)"));
        }
        Ok(())
    }

    pub(crate) fn prove_exit(
        &self,
        st: &State,
        f: &FuncDecl,
        result: Option<Lin>,
        result_place: Option<String>,
        exit_line: u32,
    ) -> Result<(), Diagnostic> {
        let subst = Subst::Exit { result, result_place };
        for attr in &f.contracts {
            if attr.kind != ContractKind::Ensures {
                continue;
            }
            let mut st2 = st.clone();
            let mut ovf = Vec::new();
            let goal = self.eval_prop(&mut st2, f, &attr.predicate, &subst, &mut ovf)
                .map_err(|u| self.err002(f, attr.line, exit_line, &u.0))?;
            if !prove(&st2.ctx, &goal, &st2.widths) {
                return Err(self.err002(f, attr.line, exit_line,
                    "the exit context (requires + path conditions) does not imply it"));
            }
            if !self.prove_overflow(&st2, &ovf, self.contract_width(f)) {
                return Err(self.err002(f, attr.line, exit_line,
                    "an @ensures subterm is not proved inside the contract width at this exit"));
            }
        }
        Ok(())
    }
}

