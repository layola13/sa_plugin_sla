//! Stage-1 field-borrow ledger (R-6 family F3), mirroring the
//! `FieldPlace` / `FieldBorrow` machinery of the Zig checker
//! (def-deepcopy staging type_checker.zig:518-600, 2004-2075).
//!
//! A field borrow (`let x = &s.b`) is registered against the PLACE
//! it borrows (root binding + field/index/deref path). While the
//! borrower binding stays active, the checker rejects:
//!   * a second borrow/move of an overlapping place (borrow_expr /
//!     move_expr arms, check_expr.rs);
//!   * a direct write to an overlapping place (assign arm);
//!   * a reassignment or move of the borrowed ROOT (assign / let
//!     arms).
//! Places overlap when they share a root and one path is a prefix
//! of the other; a dynamic-index segment (`*`) matches any single
//! segment. Disjoint field borrows are legal.

use crate::checker::Checker;
use crate::diag::{CheckResult, Diagnostic, ErrorKind};
use crate::rules::ValueState;
use sla_ast::exprs::Literal;
use sla_ast::node::Node;
use sla_ast::types::Type;

/// A place: a root binding plus a path of segments from root to
/// leaf. Segments are field names, `"@"` for a deref step, `"*"`
/// for a dynamic index, or decimal digits for a literal index.
#[derive(Debug, Clone, PartialEq)]
pub struct FieldPlace {
    pub root: String,
    pub segs: Vec<String>,
}

/// One registered field borrow (Zig `FieldBorrow`): the borrowed
/// place, the borrower binding's name, and the frame index that
/// defined the borrower (the def-scope identity; liveness requires
/// that exact frame's binding to still be active).
///
/// frozen-p1 58861 (S1): `line` is the registration site's source
/// line (the borrow point for SLA-FROZEN-001's second point);
/// `escaped` marks a borrow whose holder gave it away (consumed
/// by a call, sent on a channel, destructured) — an escaped borrow
/// stays live for the freeze gate for the rest of the function,
/// the conservative mirror of the origin ledger's invalidation.
#[derive(Debug, Clone)]
pub struct FieldBorrow {
    pub place: FieldPlace,
    pub borrower: String,
    pub def_frame: usize,
    pub line: u32,
    pub escaped: bool,
    /// frozen-p1 58861 (S1): a holder-registration row (closure
    /// capture, container element, aggregate field, call-result
    /// carry). Freeze-only rows are invisible to the pre-P1
    /// borrow gates (borrow/move/write conflicts keep their
    /// exact pre-P1 behavior); only the freeze gate's alias
    /// query sees them.
    pub freeze_only: bool,
}

/// Compute the place an expression denotes, if any (Zig
/// `placeOfExpr`): walks field/index/deref chains, skipping
/// borrow/move wrappers, down to an identifier root.
pub fn place_of_expr(node: &Node) -> Option<FieldPlace> {
    fn walk(node: &Node, segs: &mut Vec<String>) -> Option<String> {
        match node {
            Node::Identifier(name) => Some(name.clone()),
            Node::FieldExpr(f) => {
                let root = walk(&f.expr, segs)?;
                segs.push(f.field_name.clone());
                Some(root)
            }
            Node::IndexExpr(i) => {
                let root = walk(&i.target, segs)?;
                let seg = match &*i.index {
                    Node::Literal(Literal::IntVal(v)) => v.to_string(),
                    _ => "*".to_string(),
                };
                segs.push(seg);
                Some(root)
            }
            Node::DerefExpr(d) => {
                let root = walk(&d.expr, segs)?;
                segs.push("@".to_string());
                Some(root)
            }
            Node::BorrowExpr(b) => walk(&b.expr, segs),
            Node::MoveExpr(m) => walk(&m.expr, segs),
            _ => None,
        }
    }
    let mut segs = Vec::new();
    let root = walk(node, &mut segs)?;
    segs.reverse();
    Some(FieldPlace { root, segs })
}

fn segs_match(a: &str, b: &str) -> bool {
    a == b || a == "*" || b == "*"
}

fn is_prefix(short: &[String], long: &[String]) -> bool {
    short.len() <= long.len()
        && short
            .iter()
            .zip(long.iter())
            .all(|(a, b)| segs_match(a, b))
}

/// Zig `fieldPlacesOverlap`: same root, and one path is a prefix
/// of the other (`*` matches any single segment).
pub fn places_overlap(a: &FieldPlace, b: &FieldPlace) -> bool {
    a.root == b.root && (is_prefix(&a.segs, &b.segs) || is_prefix(&b.segs, &a.segs))
}

/// Zig `fieldPlaceDesc`: dotted rendering (`@` -> `.*`,
/// `*` -> `[_]`).
pub fn place_desc(place: &FieldPlace) -> String {
    let mut out = place.root.clone();
    for seg in &place.segs {
        match seg.as_str() {
            "@" => out.push_str(".*"),
            "*" => out.push_str("[_]"),
            other => {
                out.push('.');
                out.push_str(other);
            }
        }
    }
    out
}

impl Checker {
    /// Zig `fieldBorrowIsLive`: the borrower's defining frame still
    /// holds that binding, active. frozen-p1 58861 (S1): an
    /// escaped borrow (holder consumed by a call / channel send /
    /// destructure) stays live — the borrow may be held by the
    /// callee or receiver for the rest of the function.
    fn field_borrow_is_live(&self, entry: &FieldBorrow) -> bool {
        entry.escaped
            || (self.scopes.frame_of(&entry.borrower) == Some(entry.def_frame)
                && self
                    .scopes
                    .lookup(&entry.borrower)
                    .map(|b| b.state == ValueState::Active)
                    .unwrap_or(false))
    }

    /// Zig `liveFieldBorrowConflict`: the first live registered
    /// borrow whose place overlaps `place`.
    pub fn live_field_borrow_conflict(&self, place: &FieldPlace) -> Option<FieldBorrow> {
        self.field_borrows
            .iter()
            .find(|e| {
                !e.freeze_only
                    && self.field_borrow_is_live(e)
                    && places_overlap(&e.place, place)
            })
            .cloned()
    }

    /// Zig `rootHasLiveFieldBorrow`: the first live registered
    /// borrow rooted at `root`.
    pub fn root_has_live_field_borrow(&self, root: &str) -> Option<FieldBorrow> {
        self.field_borrows
            .iter()
            .find(|e| {
                !e.freeze_only && e.place.root == root && self.field_borrow_is_live(e)
            })
            .cloned()
    }

    /// frozen-p1 58861 (S1): the freeze gate's alias query —
    /// any live borrow of `root`, including holder rows and
    /// escaped rows.
    pub fn root_has_live_freeze_alias(&self, root: &str) -> Option<FieldBorrow> {
        self.field_borrows
            .iter()
            .find(|e| e.place.root == root && self.field_borrow_is_live(e))
            .cloned()
    }

    /// Zig `dropFieldBorrowsOf`: forget every borrow registered to
    /// the binding that currently defines `borrower`. Escaped rows
    /// survive (frozen-p1 S1): the borrow was given away and may
    /// still be held elsewhere.
    pub fn drop_field_borrows_of(&mut self, borrower: &str) {
        let Some(def_frame) = self.scopes.frame_of(borrower) else {
            return;
        };
        self.field_borrows.retain(|e| {
            e.escaped || !(e.borrower == borrower && e.def_frame == def_frame)
        });
    }

    /// Zig `registerFieldBorrow`: a fresh registration replaces the
    /// borrower's previous one.
    pub fn register_field_borrow(
        &mut self,
        place: FieldPlace,
        borrower: &str,
        line: u32,
    ) {
        self.drop_field_borrows_of(borrower);
        self.register_field_borrow_add(place, borrower, line, false);
    }

    /// frozen-p1 58861 (S1): append one holder registration
    /// without dropping the holder's other rows (a holder may
    /// carry several borrow places at once).
    pub fn register_field_borrow_add(
        &mut self,
        place: FieldPlace,
        borrower: &str,
        line: u32,
        freeze_only: bool,
    ) {
        if let Some(def_frame) = self.scopes.frame_of(borrower) {
            // A normal registration upgrades a freeze-only row
            // for the same holder+place; a freeze-only one
            // never downgrades a normal row.
            if let Some(row) = self.field_borrows.iter_mut().find(|e| {
                e.borrower == borrower
                    && e.def_frame == def_frame
                    && e.place == place
                    && !e.escaped
            }) {
                if !freeze_only {
                    row.freeze_only = false;
                }
                return;
            }
            self.field_borrows.push(FieldBorrow {
                place,
                borrower: borrower.to_string(),
                def_frame,
                line,
                escaped: false,
                freeze_only,
            });
        }
    }

    /// frozen-p1 58861 (S1): forget one holder row by place (a
    /// place store overwrites that place's previous borrow).
    pub fn drop_field_borrow_place(&mut self, holder: &str, place: &FieldPlace) {
        let def_frame = self.scopes.frame_of(holder);
        self.field_borrows.retain(|e| {
            e.escaped
                || !(e.borrower == holder
                    && e.place == *place
                    && def_frame.map(|f| f == e.def_frame).unwrap_or(false))
        });
    }

    /// frozen-p1 58861 (S1): register a borrow place that escaped
    /// with no surviving holder binding (a borrow expression sent
    /// on a channel). The row is permanently live.
    pub fn register_escaped_borrow(&mut self, place: FieldPlace, line: u32) {
        let exists = self
            .field_borrows
            .iter()
            .any(|e| e.escaped && e.place == place);
        if !exists {
            self.field_borrows.push(FieldBorrow {
                place,
                borrower: String::new(),
                def_frame: usize::MAX,
                line,
                escaped: true,
                freeze_only: true,
            });
        }
    }

    /// frozen-p1 58861 (S1): the holder binding gave its borrows
    /// away (consumed by a call, sent, destructured): its rows
    /// stay live as escaped.
    pub fn mark_borrows_escaped(&mut self, borrower: &str) {
        let def_frame = self.scopes.frame_of(borrower);
        for e in &mut self.field_borrows {
            if e.borrower == borrower
                && def_frame.map(|f| f == e.def_frame).unwrap_or(true)
            {
                e.escaped = true;
            }
        }
    }

    /// frozen-p1 58861 (S1): the borrow places a live holder
    /// binding currently carries (its non-escaped rows in its
    /// defining frame).
    fn holder_places(&self, name: &str) -> Vec<(FieldPlace, bool)> {
        let frame = self.scopes.frame_of(name);
        self.field_borrows
            .iter()
            .filter(|e| {
                e.borrower == name
                    && !e.escaped
                    && frame.map(|f| f == e.def_frame).unwrap_or(false)
            })
            .map(|e| (e.place.clone(), e.freeze_only))
            .collect()
    }

    /// Zig `borrowPlaceOfValue`: the place a value expression
    /// borrows from, if it denotes one — a borrow expression's inner
    /// place, an identifier's registered borrow (or its recorded
    /// borrow source as a root-only place), or a field/index place.
    pub fn borrow_place_of_value(&self, value: &Node) -> Option<FieldPlace> {
        match value {
            Node::BorrowExpr(b) => place_of_expr(&b.expr),
            Node::Identifier(name) => {
                if let Some(entry) = self.field_borrows.iter().find(|e| {
                    e.borrower == *name
                        && !e.freeze_only
                        && self.field_borrow_is_live(e)
                }) {
                    return Some(entry.place.clone());
                }
                let binding = self.scopes.lookup(name)?;
                binding.borrow_source.as_ref().map(|src| FieldPlace {
                    root: src.clone(),
                    segs: Vec::new(),
                })
            }
            Node::FieldExpr(_) | Node::IndexExpr(_) => place_of_expr(value),
            _ => None,
        }
    }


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

    /// frozen-p1 58861 (S1): a value sent on a channel (or
    /// otherwise handed to an unknown holder): its borrow places
    /// escape — holder rows are marked escaped, holder-less
    /// places (a borrow expression) register as escaped rows.
    pub fn mark_sent_borrows_escaped(&mut self, value: &Node, line: u32) {
        let mut places = Vec::new();
        self.collect_borrow_places(value, &mut places, false);
        if let Node::Identifier(name) = value {
            self.mark_borrows_escaped(name);
        }
        for (place, _) in places {
            self.register_escaped_borrow(place, line);
        }
    }

    /// frozen-p1 58861 (S1): register every borrow place `value`
    /// carries under holder binding `holder` (bind / assign /
    /// store / push sites).
    pub fn register_borrow_holders(
        &mut self,
        holder: &str,
        value: &Node,
        line: u32,
        force_freeze_only: bool,
    ) {
        let mut places = Vec::new();
        self.collect_borrow_places(value, &mut places, true);
        for (place, freeze_only) in places {
            self.register_field_borrow_add(
                place,
                holder,
                line,
                freeze_only || force_freeze_only,
            );
        }
    }

    // -- statement/expression gates (Zig call sites) ----------------

    fn borrow_conflict(message: String) -> Diagnostic {
        Diagnostic::marked(ErrorKind::BorrowConflict, "BorrowConflict", message)
    }

    /// borrow_expr arm (staging :7587): a fresh borrow of a place
    /// that is already borrowed live is rejected.
    pub fn check_borrow_place_free(&self, place: &FieldPlace) -> CheckResult<()> {
        if let Some(conflict) = self.live_field_borrow_conflict(place) {
            return Err(Self::borrow_conflict(format!(
                "BorrowConflict: cannot borrow `{}` while `{}` is still borrowed by `{}`; disjoint field borrows are allowed, overlapping field borrows are not",
                place_desc(place),
                place_desc(&conflict.place),
                conflict.borrower
            )));
        }
        Ok(())
    }

    /// move_expr arm (staging :7606): moving a place that is
    /// borrowed live is rejected.
    pub fn check_move_place_free(&self, place: &FieldPlace) -> CheckResult<()> {
        if let Some(conflict) = self.live_field_borrow_conflict(place) {
            return Err(Self::borrow_conflict(format!(
                "BorrowConflict: cannot move `{}` while `{}` is still borrowed by `{}`",
                place_desc(place),
                place_desc(&conflict.place),
                conflict.borrower
            )));
        }
        Ok(())
    }

    /// let arm (staging :6943): moving a root binding into a new
    /// let while one of its fields is borrowed live is rejected.
    pub fn check_let_move_root_free(&self, src: &str, name: &str) -> CheckResult<()> {
        if let Some(conflict) = self.root_has_live_field_borrow(src) {
            return Err(Self::borrow_conflict(format!(
                "BorrowConflict: cannot move `{src}` into `{name}` while `{}` is still borrowed by `{}`",
                place_desc(&conflict.place),
                conflict.borrower
            )));
        }
        Ok(())
    }

    /// assign arm, identifier target (staging :7053): reassigning
    /// a root with a live field borrow is rejected; otherwise the
    /// assignment drops the target's own registered borrows.
    pub fn check_assign_root_free(&mut self, name: &str) -> CheckResult<()> {
        if let Some(conflict) = self.root_has_live_field_borrow(name) {
            return Err(Self::borrow_conflict(format!(
                "BorrowConflict: cannot reassign `{name}` while `{}` is still borrowed by `{}`",
                place_desc(&conflict.place),
                conflict.borrower
            )));
        }
        self.drop_field_borrows_of(name);
        Ok(())
    }

    /// assign arm, place target (staging :7067): a direct write to
    /// a place borrowed live is rejected. Deref targets never
    /// reach here (writing through a borrow is its own use).
    pub fn check_assign_place_free(&self, target: &Node) -> CheckResult<()> {
        if let Some(place) = place_of_expr(target) {
            if let Some(conflict) = self.live_field_borrow_conflict(&place) {
                return Err(Self::borrow_conflict(format!(
                    "BorrowConflict: cannot assign to `{}` while `{}` is still borrowed by `{}`",
                    place_desc(&place),
                    place_desc(&conflict.place),
                    conflict.borrower
                )));
            }
        }
        Ok(())
    }

    /// Registration shared by the let arm (staging :6952) and the
    /// assign tail (:7170): when the defined value denotes a
    /// borrowed place, register it against the new borrower.
    /// Zig gates this on `isBorrowLikeType(declared_ty)`: a plain
    /// struct-field or element READ (`let t = r[i]`, i64) denotes a
    /// place in `place_of_expr` but is a VALUE copy, not a borrow —
    /// registering it made later writes to that place false-positive
    /// BorrowConflicts (corpus test_unit_bend2_parity_array /
    /// _list / vec_push_pod / field_compare: `let t = r[i]` then
    /// `r[i] = ...` rejected). Only a genuinely borrow-like declared
    /// type registers.
    pub fn register_borrow_from_value(
        &mut self,
        name: &str,
        value: &Node,
        declared_ty: &Type,
        line: u32,
    ) {
        // frozen-p1 58861 (S1): the holder walk subsumes the
        // borrow-like gate — a plain borrow bind collects the
        // same single place `borrow_place_of_value` returned,
        // and holder forms (aggregates, closures, containers,
        // borrow-carrying call results) now register too.
        let _ = declared_ty;
        self.register_borrow_holders(name, value, line, false);
    }

    /// Return gate (the element-borrow discipline the corpus
    /// negative `test_error_growvec_ref_escape` pins, mirroring
    /// the Vec form): a borrow whose place roots at a
    /// function-local OWNED binding must not be returned — the
    /// root's storage is dropped when the function returns, so
    /// the borrow would dangle. A root that is itself borrow-like
    /// (a borrow parameter, or a binding aliasing one) points
    /// into the caller's frame and passes. A root that is a raw
    /// pointer (`*T`, `Type::Pointer`) dereferenced by the borrow
    /// (`&(*p)`, first segment `"@"`) likewise passes: the borrow
    /// reborrows the pointee, which the pointer does not own, so
    /// the pointee outlives the pointer variable's frame (task 43,
    /// D-1). A bare `&p` (no deref) still borrows the pointer slot
    /// itself and stays rejected. `root_ty` is the root
    /// binding's type as resolved by the caller (the live scope
    /// table at a `return` statement; the recorded root-identifier
    /// type at a tail expression, where the body frame is already
    /// popped); `None` means the root is not a visible local
    /// (e.g. a global), which cannot be proven local and passes.
    pub fn check_return_borrow_escape(
        &self,
        value: &Node,
        value_ty: &Type,
        root_ty: Option<&Type>,
    ) -> CheckResult<()> {
        // frozen-p1 58861 (S1, retention R1, muse 58916): the
        // gate also covers borrow-carrying aggregates — returning
        // a struct/tuple/array/enum/closure whose fields borrow a
        // function-local root dangles exactly like returning the
        // borrow itself. The holder walk enumerates the places;
        // the same root exemptions apply per place.
        if !crate::types_util::is_borrow_like_type(value_ty)
            && self.go_type_has_borrow(value_ty, 0)
        {
            let mut places = Vec::new();
            self.collect_borrow_places(value, &mut places, true);
            for (place, _) in &places {
                let Some(rty) = self.scopes.lookup(&place.root).map(|b| b.ty.clone())
                else {
                    continue;
                };
                if crate::types_util::is_borrow_like_type(&rty) {
                    continue;
                }
                if self.scopes.frame_of(&place.root) == Some(0) {
                    continue;
                }
                if matches!(rty, Type::Pointer(_))
                    && place.segs.first().map(|s| s.as_str()) == Some("@")
                {
                    continue;
                }
                return Err(Self::borrow_conflict(format!(
                    "BorrowConflict: cannot return a value carrying a borrow of `{}`: it borrows from `{}`, a function-local value that is dropped when the function returns",
                    place_desc(place),
                    place.root
                )));
            }
            return Ok(());
        }
        if !crate::types_util::is_borrow_like_type(value_ty) {
            return Ok(());
        }
        let place = match value {
            Node::MoveExpr(m) => self.borrow_place_of_value(&m.expr),
            _ => self.borrow_place_of_value(value),
        };
        let Some(place) = place else { return Ok(()) };
        let Some(root_ty) = root_ty else { return Ok(()) };
        if crate::types_util::is_borrow_like_type(root_ty) {
            return Ok(());
        }
        // region-p3 58457 (S2): a global-scope root (frame 0,
        // top-level consts) is static data — it is not dropped
        // when the function returns, so borrowing it cannot
        // dangle. The gate's premise is a function-local root.
        if self.scopes.frame_of(&place.root) == Some(0) {
            return Ok(());
        }
        // D-1 (task 43): a borrow through a raw-pointer deref
        // (`&(*p)` where `p: *T`) reborrows the pointee, which the
        // pointer does not own - the pointee's lifetime is not tied
        // to the pointer variable's frame, so returning it does not
        // dangle when the frame exits. `*T` is `Type::Pointer`, not
        // the `RawPtr` primitive, so `is_borrow_like_type` (Borrow
        // | RawPtr) does not cover it. The first segment must be a
        // deref ("@"): a bare `&p` borrows the pointer slot itself
        // and stays rejected.
        if matches!(root_ty, Type::Pointer(_))
            && place.segs.first().map(|s| s.as_str()) == Some("@")
        {
            return Ok(());
        }
        Err(Self::borrow_conflict(format!(
            "BorrowConflict: cannot return `{}`: it borrows from `{}`, a function-local value that is dropped when the function returns",
            place_desc(&place),
            place.root
        )))
    }
}

/// The root identifier node of a place chain (field / index /
/// deref / borrow / move wrappers), for type lookups keyed by
/// node identity.
/// The root binding name of a place chain (field / index /
/// deref / borrow / move wrappers).
pub fn place_root_name(node: &Node) -> Option<&str> {
    match node {
        Node::Identifier(name) => Some(name.as_str()),
        Node::BorrowExpr(b) => place_root_name(&b.expr),
        Node::MoveExpr(m) => place_root_name(&m.expr),
        Node::FieldExpr(f) => place_root_name(&f.expr),
        Node::IndexExpr(i) => place_root_name(&i.target),
        Node::DerefExpr(d) => place_root_name(&d.expr),
        _ => None,
    }
}

pub fn place_root_node(node: &Node) -> Option<&Node> {
    match node {
        Node::Identifier(_) => Some(node),
        Node::BorrowExpr(b) => place_root_node(&b.expr),
        Node::MoveExpr(m) => place_root_node(&m.expr),
        Node::FieldExpr(f) => place_root_node(&f.expr),
        Node::IndexExpr(i) => place_root_node(&i.target),
        Node::DerefExpr(d) => place_root_node(&d.expr),
        _ => None,
    }
}
