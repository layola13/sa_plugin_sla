//! frozen-p1 58861 (S3 file-lines split): the borrow-place
//! collection walk (collect_borrow_places and its closure /
//! identifier helpers), split out of check_field_borrow.rs to
//! keep every file under the 700-line limit.

use crate::check_field_borrow::{place_of_expr, place_root_name, FieldPlace};
use crate::checker::Checker;
use sla_ast::exprs::Literal;
use sla_ast::node::Node;
use sla_ast::types::Type;

impl Checker {
    /// frozen-p1 58861 (S1): the borrow places a value carries,
    /// walking every holder form the borrow-escape audit found
    /// (S1-AUDIT-58902): borrow expressions, holder identifiers
    /// (transfer: the new holder re-registers the places), borrow
    /// aggregates (struct/tuple/array/enum literals, struct
    /// update), closure captures (direct borrows and enclosing
    /// borrow bindings the body mentions), and call results whose
    /// type closure carries a borrow or a future (the arguments'
    /// places are the capture set). Plain place reads (`r[i]`,
    /// `s.f` of a non-borrow field) collect nothing — the R-6
    /// false-positive fix stays.
    pub fn collect_borrow_places(
        &self,
        value: &Node,
        out: &mut Vec<(FieldPlace, bool)>,
        direct: bool,
    ) {
        match value {
            Node::BorrowExpr(b) => {
                if let Some(place) = place_of_expr(&b.expr) {
                    out.push((place, !direct));
                }
                // `&s.r` where `s` is a holder: the true roots are
                // the holder's registered places.
                if let Some(root) = place_root_name(&b.expr) {
                    out.extend(self.holder_places(root));
                }
            }
            Node::Identifier(name) => self.collect_identifier_places(name, out, direct),
            Node::StructLiteral(s) => {
                for field in &s.fields {
                    self.collect_borrow_places(&field.value, out, false);
                }
                if let Some(update) = &s.update_expr {
                    self.collect_borrow_places(update, out, false);
                }
            }
            Node::TupleLiteral(t) => {
                for e in &t.elements {
                    self.collect_borrow_places(e, out, false);
                }
            }
            Node::ArrayLiteral(a) => {
                for e in &a.elements {
                    self.collect_borrow_places(e, out, false);
                }
            }
            Node::RepeatArrayLiteral(r) => self.collect_borrow_places(&r.value, out, false),
            Node::EnumLiteral(e) => {
                for field in &e.fields {
                    self.collect_borrow_places(&field.value, out, false);
                }
            }
            Node::ClosureLiteral(c) => {
                let mut inner: Vec<String> =
                    c.params.iter().map(|p| p.name.clone()).collect();
                self.collect_closure_captures(&c.body, &mut inner, out);
            }
            Node::CallExpr(c) => {
                let result_ty = self
                    .expr_types
                    .get(&crate::types_util::node_key_of(value))
                    .cloned();
                let carries = result_ty
                    .as_ref()
                    .map(|t| {
                        matches!(t, Type::Future(_)) || self.go_type_has_borrow(t, 0)
                    })
                    .unwrap_or(false);
                if carries {
                    if let Some(callee) = &c.callee {
                        self.collect_borrow_places(callee, out, false);
                    }
                    for arg in &c.args {
                        self.collect_borrow_places(arg, out, false);
                    }
                }
            }
            Node::MoveExpr(m) => self.collect_borrow_places(&m.expr, out, direct),
            Node::TryExpr(t) => self.collect_borrow_places(&t.expr, out, direct),
            Node::AwaitExpr(a) => self.collect_borrow_places(&a.expr, out, direct),
            Node::CastExpr(c) => self.collect_borrow_places(&c.expr, out, direct),
            Node::FieldExpr(_) | Node::IndexExpr(_) | Node::DerefExpr(_) => {
                let ty = self
                    .expr_types
                    .get(&crate::types_util::node_key_of(value))
                    .cloned();
                if ty
                    .as_ref()
                    .map(crate::types_util::is_borrow_like_type)
                    .unwrap_or(false)
                {
                    if let Some(place) = place_of_expr(value) {
                        out.push((place, !direct));
                    }
                }
                if let Some(root) = place_root_name(value) {
                    out.extend(self.holder_places(root));
                }
            }
            _ => {}
        }
    }

    /// The borrow places an identifier value denotes: its holder
    /// rows, else its borrow source, else itself when borrow-like
    /// typed, else (a borrow-carrying aggregate with no rows, e.g.
    /// a parameter) its own root place.
    fn collect_identifier_places(
        &self,
        name: &str,
        out: &mut Vec<(FieldPlace, bool)>,
        direct: bool,
    ) {
        let rows = self.holder_places(name);
        if !rows.is_empty() {
            out.extend(
                rows.into_iter()
                    .map(|(place, fo)| (place, fo || !direct)),
            );
            return;
        }
        let Some(binding) = self.scopes.lookup(name) else {
            return;
        };
        if let Some(source) = &binding.borrow_source {
            out.push((
                FieldPlace {
                    root: source.clone(),
                    segs: Vec::new(),
                },
                !direct,
            ));
            return;
        }
        if crate::types_util::is_borrow_like_type(&binding.ty)
            || self.go_type_has_borrow(&binding.ty, 0)
        {
            out.push((
                FieldPlace {
                    root: name.to_string(),
                    segs: Vec::new(),
                },
                !direct,
            ));
        }
    }

    /// Closure capture walk (mirrors the spawn guard's walk shape):
    /// collect the enclosing borrow places the body mentions —
    /// direct `&place` borrows, enclosing borrow/holder bindings,
    /// and writes to enclosing places. Names bound inside the
    /// closure (params, lets, pattern bindings) are local.
    fn collect_closure_captures(
        &self,
        node: &Node,
        inner: &mut Vec<String>,
        out: &mut Vec<(FieldPlace, bool)>,
    ) {
        match node {
            Node::BorrowExpr(b) => {
                if let Some(root) = place_root_name(&b.expr) {
                    if !inner.iter().any(|n| n == root) {
                        if let Some(place) = place_of_expr(&b.expr) {
                            out.push((place, true));
                        }
                        out.extend(
                            self.holder_places(root)
                                .into_iter()
                                .map(|(place, _)| (place, true)),
                        );
                    }
                }
                self.collect_closure_captures(&b.expr, inner, out);
            }
            Node::Identifier(name) => {
                if !inner.iter().any(|n| n == name) {
                    // Any enclosing binding the body mentions is
                    // captured by reference — a freeze alias of
                    // that root while the closure lives.
                    if self.scopes.lookup(name).is_some()
                        && self.scopes.frame_of(name) != Some(0)
                    {
                        out.push((
                            FieldPlace {
                                root: name.clone(),
                                segs: Vec::new(),
                            },
                            true,
                        ));
                    }
                    self.collect_identifier_places(name, out, false);
                }
            }
            Node::AssignStmt(a) => {
                if let Some(root) = place_root_name(&a.target) {
                    if !inner.iter().any(|n| n == root) {
                        if let Some(place) = place_of_expr(&a.target) {
                            out.push((place, true));
                        }
                    }
                }
                self.collect_closure_captures(&a.target, inner, out);
                self.collect_closure_captures(&a.value, inner, out);
            }
            Node::ClosureLiteral(c) => {
                let mark = inner.len();
                for p in &c.params {
                    inner.push(p.name.clone());
                }
                self.collect_closure_captures(&c.body, inner, out);
                inner.truncate(mark);
            }
            Node::LetStmt(l) => {
                self.collect_closure_captures(&l.value, inner, out);
                inner.push(l.name.clone());
            }
            Node::ConstStmt(c) => {
                self.collect_closure_captures(&c.value, inner, out);
                inner.push(c.name.clone());
            }
            Node::VarStmt(v) => inner.push(v.name.clone()),
            Node::LetElseStmt(l) => {
                self.collect_closure_captures(&l.value, inner, out);
                self.collect_closure_block(&l.else_block, inner, out);
                for b in &l.pattern.bindings {
                    inner.push(b.clone());
                }
            }
            Node::LetDestructureStmt(l) => {
                self.collect_closure_captures(&l.value, inner, out);
                for name in &l.names {
                    inner.push(name.clone());
                }
                if let Some(rest) = &l.rest_name {
                    inner.push(rest.clone());
                }
                if let Some(alias) = &l.rest_alias {
                    inner.push(alias.clone());
                }
            }
            Node::IfExpr(i) => {
                self.collect_closure_captures(&i.cond, inner, out);
                if let Some(chain) = &i.let_chain {
                    let mark = inner.len();
                    for cond in chain {
                        self.collect_closure_captures(&cond.value, inner, out);
                        for b in &cond.pattern.bindings {
                            inner.push(b.clone());
                        }
                    }
                    self.collect_closure_block(&i.then_block, inner, out);
                    inner.truncate(mark);
                } else {
                    self.collect_closure_block(&i.then_block, inner, out);
                }
                if let Some(else_block) = &i.else_block {
                    self.collect_closure_block(else_block, inner, out);
                }
            }
            Node::MatchExpr(m) => {
                self.collect_closure_captures(&m.val, inner, out);
                for case in &m.cases {
                    let mark = inner.len();
                    for b in &case.pattern.bindings {
                        inner.push(b.clone());
                    }
                    if let Some(guard) = &case.guard {
                        self.collect_closure_captures(guard, inner, out);
                    }
                    self.collect_closure_block(&case.body, inner, out);
                    inner.truncate(mark);
                }
            }
            Node::SwitchExpr(s) => {
                self.collect_closure_captures(&s.val, inner, out);
                for case in &s.cases {
                    self.collect_closure_captures(&case.pattern, inner, out);
                    self.collect_closure_block(&case.body, inner, out);
                }
            }
            Node::ForStmt(f) => {
                self.collect_closure_captures(&f.start, inner, out);
                if let Some(end) = &f.end {
                    self.collect_closure_captures(end, inner, out);
                }
                let mark = inner.len();
                inner.push(f.var_name.clone());
                self.collect_closure_block(&f.body, inner, out);
                inner.truncate(mark);
            }
            Node::WhileStmt(w) => {
                self.collect_closure_captures(&w.cond, inner, out);
                if let Some(pattern) = &w.let_pattern {
                    let mark = inner.len();
                    for b in &pattern.bindings {
                        inner.push(b.clone());
                    }
                    self.collect_closure_block(&w.body, inner, out);
                    inner.truncate(mark);
                } else {
                    self.collect_closure_block(&w.body, inner, out);
                }
            }
            Node::BlockStmt(b) => self.collect_closure_block(&b.body, inner, out),
            Node::ArenaStmt(b) => self.collect_closure_block(&b.body, inner, out),
            Node::ExprStmt(e) => self.collect_closure_captures(e, inner, out),
            Node::ReturnStmt(r) => {
                if let Some(value) = &r.value {
                    self.collect_closure_captures(value, inner, out);
                }
            }
            Node::ReleaseStmt(r) => {
                if !inner.iter().any(|n| n == &r.var_name) {
                    self.collect_identifier_places(&r.var_name, out, false);
                }
            }
            Node::GoStmt(g) => self.collect_closure_captures(&g.call, inner, out),
            Node::DeferStmt(d) => self.collect_closure_captures(&d.call, inner, out),
            Node::SelectStmt(s) => {
                for arm in &s.arms {
                    let mark = inner.len();
                    if let Some((binding, closed)) = &arm.pattern {
                        inner.push(binding.clone());
                        if let Some(closed) = closed {
                            inner.push(closed.clone());
                        }
                    }
                    if let Some(recv) = &arm.recv {
                        self.collect_closure_captures(recv, inner, out);
                    }
                    self.collect_closure_block(&arm.body, inner, out);
                    inner.truncate(mark);
                }
                if let Some(timeout) = &s.timeout {
                    self.collect_closure_captures(&timeout.expr, inner, out);
                    self.collect_closure_block(&timeout.body, inner, out);
                }
            }
            Node::BinaryExpr(b) => {
                self.collect_closure_captures(&b.left, inner, out);
                self.collect_closure_captures(&b.right, inner, out);
            }
            Node::CallExpr(c) => {
                if let Some(callee) = &c.callee {
                    self.collect_closure_captures(callee, inner, out);
                }
                for arg in &c.args {
                    self.collect_closure_captures(arg, inner, out);
                }
            }
            Node::FieldExpr(f) => self.collect_closure_captures(&f.expr, inner, out),
            Node::IndexExpr(i) => {
                self.collect_closure_captures(&i.target, inner, out);
                self.collect_closure_captures(&i.index, inner, out);
            }
            Node::SliceExpr(s) => {
                self.collect_closure_captures(&s.target, inner, out);
                self.collect_closure_captures(&s.start, inner, out);
                self.collect_closure_captures(&s.end, inner, out);
            }
            Node::DerefExpr(d) => self.collect_closure_captures(&d.expr, inner, out),
            Node::CastExpr(c) => self.collect_closure_captures(&c.expr, inner, out),
            Node::AwaitExpr(a) => self.collect_closure_captures(&a.expr, inner, out),
            Node::TryExpr(t) => self.collect_closure_captures(&t.expr, inner, out),
            Node::MoveExpr(m) => self.collect_closure_captures(&m.expr, inner, out),
            Node::TupleLiteral(t) => {
                for e in &t.elements {
                    self.collect_closure_captures(e, inner, out);
                }
            }
            Node::ArrayLiteral(a) => {
                for e in &a.elements {
                    self.collect_closure_captures(e, inner, out);
                }
            }
            Node::RepeatArrayLiteral(r) => {
                self.collect_closure_captures(&r.value, inner, out)
            }
            Node::StructLiteral(s) => {
                for field in &s.fields {
                    self.collect_closure_captures(&field.value, inner, out);
                }
                if let Some(update) = &s.update_expr {
                    self.collect_closure_captures(update, inner, out);
                }
            }
            Node::EnumLiteral(e) => {
                for field in &e.fields {
                    self.collect_closure_captures(&field.value, inner, out);
                }
            }
            Node::UnsafeExpr(u) => self.collect_closure_block(&u.body, inner, out),
            _ => {}
        }
    }

    fn collect_closure_block(
        &self,
        stmts: &[Node],
        inner: &mut Vec<String>,
        out: &mut Vec<(FieldPlace, bool)>,
    ) {
        let mark = inner.len();
        for stmt in stmts {
            self.collect_closure_captures(stmt, inner, out);
        }
        inner.truncate(mark);
    }
}
