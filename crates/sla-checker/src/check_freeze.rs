//! frozen-p1 58861 (S1): the `freeze(^x)` builtin — design
//! `docs/frozen-p1-58861/DESIGN-FROZEN-P1.md` §3-§5. Freezing
//! consumes an owned value and yields `frozen T`: a deeply
//! immutable, non-affine value. The zero-alias gate proves at
//! the freeze site that nothing else can observe or mutate the
//! value's storage: no live field borrow of the root (including
//! borrows that escaped into calls/channels), no live origin
//! view of the root, and no live region-tied view of the root.
//! The banned-closure gate reuses the arena/promote walk
//! (`type_closure_banned`, whose Borrow arm covers borrow
//! carriers). Diagnostics are two-point (freeze site + borrow
//! site / definition site), mirroring the S4 contract form.

use crate::checker::Checker;
use crate::diag::{CheckResult, Diagnostic, ErrorKind};
use crate::types_util::{is_borrow_like_type, node_key_of, type_desc};
use sla_ast::exprs::CallExpr;
use sla_ast::node::Node;
use sla_ast::types::Type;

impl Checker {
    /// `freeze(^x)` (design §3.1): one argument, a move of an
    /// owned whole value. The argument is NOT checked through
    /// the generic MoveExpr arm — that arm consumes immediately
    /// and reports a live borrow as BorrowConflict; the freeze
    /// gate must classify first and consume last.
    pub fn check_freeze_call(&mut self, call: &CallExpr) -> CheckResult<Type> {
        if call.args.len() != 1 {
            return Err(Diagnostic::new(
                ErrorKind::InvalidArgsCount,
                format!(
                    "InvalidArgsCount: `freeze` expects 1 argument, got {}",
                    call.args.len()
                ),
            ));
        }
        let arg = &call.args[0];
        let Node::MoveExpr(m) = arg else {
            return Err(Self::freeze_non_owned(
                call,
                "freeze expects an owned value moved with `^`",
                "write `freeze(^x)` with the owning binding",
            ));
        };
        let inner = &m.expr;
        match inner.as_ref() {
            Node::BorrowExpr(_) => Err(Self::freeze_non_owned(
                call,
                "freeze expects an owned value, not a borrow",
                "freeze the owning binding instead",
            )),
            Node::FieldExpr(_) | Node::IndexExpr(_) | Node::DerefExpr(_) => {
                Err(Self::freeze_non_owned(
                    call,
                    "freeze takes a whole owned value, not a projection of one",
                    "freeze the owning binding instead",
                ))
            }
            Node::Identifier(name) => self.check_freeze_binding(call, name, inner),
            _ => {
                // A temporary (call result, literal, promote
                // result): no root binding can alias it; its
                // borrow places, if any, are type-visible and
                // the banned-closure gate rejects them.
                let ty = self.check_expr(inner)?;
                if matches!(ty, Type::Frozen(_)) {
                    return Err(Self::freeze_of_frozen(call, "the value"));
                }
                if is_borrow_like_type(&ty) {
                    return Err(Self::freeze_non_owned(
                        call,
                        "freeze expects an owned value, not a borrow",
                        "freeze the owning binding instead",
                    ));
                }
                if let Some((bad, class)) = self.type_closure_banned(&ty, &mut std::collections::HashSet::new())
                {
                    return Err(Self::freeze_banned(call, "the value", &bad, class, 0));
                }
                Ok(Type::Frozen(Box::new(ty)))
            }
        }
    }

    fn check_freeze_binding(
        &mut self,
        call: &CallExpr,
        name: &str,
        inner: &Node,
    ) -> CheckResult<Type> {
        let ty = self.check_identifier(name)?;
        // Mirror the MoveExpr fast path: record the inner
        // identifier's type for the backends.
        self.expr_types.insert(node_key_of(inner), ty.clone());
        if matches!(ty, Type::Frozen(_)) {
            return Err(Self::freeze_of_frozen(call, name));
        }
        if is_borrow_like_type(&ty) {
            return Err(Self::freeze_non_owned(
                call,
                &format!("`{name}` is a borrow, not an owned value"),
                "freeze the owning binding instead",
            ));
        }
        if self.region_views.iter().any(|v| v.binding == name) {
            return Err(Self::freeze_non_owned(
                call,
                &format!("`{name}` is a region-tied view, not an owned value"),
                "freeze the owning binding instead",
            ));
        }
        if self.origin_owner_of(name).is_some() {
            return Err(Self::freeze_non_owned(
                call,
                &format!("`{name}` is a borrow-origin view, not an owned value"),
                "freeze the owning binding instead",
            ));
        }
        if self
            .scopes
            .lookup(name)
            .map(|b| b.is_const)
            .unwrap_or(false)
        {
            return Err(Self::freeze_non_owned(
                call,
                &format!("`{name}` is a const binding; freeze consumes an owned value"),
                "bind the value with `let` and freeze that binding",
            ));
        }
        // Zero-alias gate (design §4): the three ledgers.
        if let Some(conflict) = self.root_has_live_freeze_alias(name) {
            let (place, borrower, line) = (
                crate::check_field_borrow::place_desc(&conflict.place),
                conflict.borrower.clone(),
                conflict.line,
            );
            let holder = if borrower.is_empty() {
                "an escaped borrow".to_string()
            } else {
                format!("`{borrower}`")
            };
            return Err(Diagnostic::marked(
                ErrorKind::FreezeWithLiveBorrow,
                "SLA-FROZEN-001",
                format!(
                    "FreezeWithLiveBorrow: cannot freeze `{name}`: {holder} still borrows `{place}`; fix: end the borrow (consume or release the borrower) before freezing"
                ),
            )
            .with_point("freeze site", call.line)
            .with_point("borrow site", line));
        }
        if let Some((view, line)) = self.origin_live_view_of(name) {
            return Err(Diagnostic::marked(
                ErrorKind::FreezeWithLiveBorrow,
                "SLA-FROZEN-001",
                format!(
                    "FreezeWithLiveBorrow: cannot freeze `{name}`: origin view `{view}` is still live; fix: end the view's use (consume or release `{view}`) before freezing"
                ),
            )
            .with_point("freeze site", call.line)
            .with_point("borrow site", line));
        }
        if let Some((view, line)) = self.region_live_view_of(name) {
            return Err(Diagnostic::marked(
                ErrorKind::FreezeWithLiveBorrow,
                "SLA-FROZEN-001",
                format!(
                    "FreezeWithLiveBorrow: cannot freeze `{name}`: region-tied view `{view}` is still live; fix: end the view's use (consume or release `{view}`) before freezing"
                ),
            )
            .with_point("freeze site", call.line)
            .with_point("borrow site", line));
        }
        // Banned closure (design §2.4): interior-mutable and
        // borrow-carrying classes cannot be deeply frozen.
        if let Some((bad, class)) = self.type_closure_banned(&ty, &mut std::collections::HashSet::new()) {
            let def_line = self.root_def_line(name);
            return Err(Self::freeze_banned(call, name, &bad, class, def_line));
        }
        // Consume last (copy sources stay live, the promote
        // caliber: a copied scalar has no aliasing storage).
        if !self.type_is_copy(&ty) {
            self.consume_binding(name, "freeze")?;
            self.set_consumed_by_call(name, "freeze");
            self.origin_on_move(name);
            self.region_on_move(name);
        }
        let _ = type_desc(&ty);
        Ok(Type::Frozen(Box::new(ty)))
    }

    fn freeze_non_owned(call: &CallExpr, what: &str, fix: &str) -> Diagnostic {
        Diagnostic::marked(
            ErrorKind::FreezeNonOwned,
            "SLA-FROZEN-003",
            format!("FreezeNonOwned: {what}; fix: {fix}"),
        )
        .with_point("freeze site", call.line)
    }

    fn freeze_of_frozen(call: &CallExpr, name: &str) -> Diagnostic {
        Diagnostic::marked(
            ErrorKind::FreezeOfFrozen,
            "SLA-FROZEN-006",
            format!(
                "FreezeOfFrozen: `{name}` is already frozen; fix: drop the outer `freeze`"
            ),
        )
        .with_point("freeze site", call.line)
    }

    fn freeze_banned(
        call: &CallExpr,
        name: &str,
        bad: &str,
        class: &str,
        def_line: u32,
    ) -> Diagnostic {
        Diagnostic::marked(
            ErrorKind::FreezeBannedType,
            "SLA-FROZEN-004",
            format!(
                "FreezeBannedType: cannot freeze `{name}`: its type closure contains {class} `{bad}`, which cannot be deeply immutable; fix: remove the {class} from the value or freeze a narrower part"
            ),
        )
        .with_point("freeze site", call.line)
        .with_point("definition site", def_line)
    }
}

// -- frozen-p1 58861 (S2): SLA-FROZEN-002 write gates ---------------

/// Receiver leaf/std method names that write through the
/// receiver's storage (S2 determination table B1). Atomic /
/// Cell / RefCell / Mutex / RwLock / handle receivers cannot
/// be frozen (the 004 banned closure rejects them), so those
/// names are unreachable on frozen receivers; they stay in
/// the table for completeness.
pub fn leaf_method_is_mutating(name: &str) -> bool {
    matches!(
        name,
        "push"
            | "pop"
            | "remove"
            | "push_back"
            | "pop_front"
            | "rotate_left"
            | "fill"
            | "insert"
            | "clear"
            | "store"
            | "fetch_add"
            | "compare_exchange"
            | "set"
            | "borrow_mut"
            | "lock"
            | "write"
            | "destroy"
            | "close"
    )
}

/// Receiver leaf/std method names proven read-only (S2 table
/// B1). Used by the receiver-write scan; unknown names are
/// treated as may-write there.
pub fn leaf_method_is_readonly(name: &str) -> bool {
    matches!(
        name,
        "load"
            | "get"
            | "contains"
            | "keys"
            | "len"
            | "cap"
            | "is_some"
            | "is_none"
            | "is_ok"
            | "is_err"
            | "is_file"
            | "is_dir"
            | "is_symlink"
            | "try_exists"
            | "modified_ms"
            | "created_ms"
            | "strong_count"
            | "weak_count"
            | "clone"
            | "recv"
            | "join"
            | "send"
            | "borrow"
            | "read"
            | "unwrap"
            | "unwrap_or"
            | "unwrap_or_else"
            | "unwrap_or_default"
            | "map"
            | "and_then"
            | "copied"
            | "iter"
            | "into_iter"
            | "rev"
            | "skip"
            | "take"
            | "filter"
            | "fold"
            | "collect"
            | "join_str"
            | "as_ptr"
            | "as_bytes"
            | "bytes"
            | "add"
            | "sub"
    )
}

/// Method names whose result aliases the receiver's storage
/// (payload / view projections), for the rooted-name
/// propagation in the receiver-write scan.
fn projection_method(name: &str) -> bool {
    matches!(
        name,
        "unwrap"
            | "unwrap_or"
            | "unwrap_or_else"
            | "unwrap_or_default"
            | "get"
            | "borrow"
            | "copied"
    )
}

/// Root binding of a place expression (field / index / deref /
/// borrow / move wrappers), mirroring the spawn guard's walk.
fn freeze_place_root(node: &Node) -> Option<&str> {
    match node {
        Node::Identifier(name) => Some(name.as_str()),
        Node::FieldExpr(f) => freeze_place_root(&f.expr),
        Node::IndexExpr(i) => freeze_place_root(&i.target),
        Node::DerefExpr(d) => freeze_place_root(&d.expr),
        Node::BorrowExpr(b) => freeze_place_root(&b.expr),
        Node::MoveExpr(m) => freeze_place_root(&m.expr),
        Node::SliceExpr(s) => freeze_place_root(&s.target),
        _ => None,
    }
}

/// One rooted-argument pass recorded by the receiver-write
/// scan: the callee's plain name, the argument index, and the
/// method-symbol candidate when the receiver's type name is
/// known (receiver parameter root).
#[derive(Debug, Clone)]
pub struct RootedCall {
    pub name: String,
    pub arg_index: usize,
    pub method_key: Option<String>,
}

/// Registration-time receiver-write facts for one callable
/// (S2 table B2). `direct_write` is a proven write through a
/// receiver-rooted place; `unknown_write` is a rooted pass to
/// an unresolvable callee (conservative); `calls` resolve at
/// fixpoint time against the full signature tables.
#[derive(Debug, Clone, Default)]
pub struct MethodWriteFacts {
    pub direct_write: bool,
    pub unknown_write: bool,
    pub calls: Vec<RootedCall>,
}

struct WriteScan<'a> {
    receiver: Option<&'a str>,
    receiver_type_name: Option<String>,
    rooted: std::collections::HashSet<String>,
    facts: MethodWriteFacts,
}

impl<'a> WriteScan<'a> {
    fn is_rooted_place(&self, node: &Node) -> bool {
        freeze_place_root(node)
            .map(|r| self.rooted.contains(r))
            .unwrap_or(false)
    }

    /// Does this value alias receiver storage (for rooted
    /// local propagation)?
    fn value_is_rooted(&self, node: &Node) -> bool {
        match node {
            Node::Identifier(_)
            | Node::FieldExpr(_)
            | Node::IndexExpr(_)
            | Node::DerefExpr(_)
            | Node::BorrowExpr(_)
            | Node::MoveExpr(_)
            | Node::SliceExpr(_) => self.is_rooted_place(node),
            Node::CastExpr(c) => self.value_is_rooted(&c.expr),
            Node::TryExpr(t) => self.value_is_rooted(&t.expr),
            Node::CallExpr(c) => {
                !c.args.is_empty()
                    && projection_method(&c.func_name)
                    && self.is_rooted_place(&c.args[0])
            }
            Node::StructLiteral(l) => {
                l.fields.iter().any(|f| self.value_is_rooted(&f.value))
                    || l.update_expr
                        .as_ref()
                        .map(|u| self.value_is_rooted(u))
                        .unwrap_or(false)
            }
            Node::TupleLiteral(t) => {
                t.elements.iter().any(|e| self.value_is_rooted(e))
            }
            Node::ArrayLiteral(a) => {
                a.elements.iter().any(|e| self.value_is_rooted(e))
            }
            Node::RepeatArrayLiteral(r) => self.value_is_rooted(&r.value),
            Node::EnumLiteral(e) => {
                e.fields.iter().any(|f| self.value_is_rooted(&f.value))
            }
            Node::IfExpr(i) => {
                i.then_block.iter().any(|s| self.value_is_rooted(s))
                    || i.else_block
                        .as_ref()
                        .map(|b| b.iter().any(|s| self.value_is_rooted(s)))
                        .unwrap_or(false)
            }
            _ => false,
        }
    }

    fn collect_rooted(&mut self, node: &Node) {
        match node {
            Node::LetStmt(l) => {
                if self.value_is_rooted(&l.value) {
                    self.rooted.insert(l.name.clone());
                }
                self.collect_rooted(&l.value);
            }
            Node::ConstStmt(c) => {
                if self.value_is_rooted(&c.value) {
                    self.rooted.insert(c.name.clone());
                }
                self.collect_rooted(&c.value);
            }
            Node::LetDestructureStmt(l) => {
                if self.value_is_rooted(&l.value) {
                    for n in &l.names {
                        self.rooted.insert(n.clone());
                    }
                    if let Some(r) = &l.rest_name {
                        self.rooted.insert(r.clone());
                    }
                    if let Some(a) = &l.rest_alias {
                        self.rooted.insert(a.clone());
                    }
                }
                self.collect_rooted(&l.value);
            }
            Node::LetElseStmt(l) => {
                if self.value_is_rooted(&l.value) {
                    for b in &l.pattern.bindings {
                        self.rooted.insert(b.clone());
                    }
                }
                self.collect_rooted(&l.value);
                for s in &l.else_block {
                    self.collect_rooted(s);
                }
            }
            Node::BlockStmt(b) | Node::ArenaStmt(b) => {
                for s in &b.body {
                    self.collect_rooted(s);
                }
            }
            Node::IfExpr(i) => {
                self.collect_rooted(&i.cond);
                for s in &i.then_block {
                    self.collect_rooted(s);
                }
                if let Some(b) = &i.else_block {
                    for s in b {
                        self.collect_rooted(s);
                    }
                }
            }
            Node::WhileStmt(w) => {
                self.collect_rooted(&w.cond);
                for s in &w.body {
                    self.collect_rooted(s);
                }
            }
            Node::ForStmt(f) => {
                self.collect_rooted(&f.start);
                for s in &f.body {
                    self.collect_rooted(s);
                }
            }
            Node::MatchExpr(m) => {
                self.collect_rooted(&m.val);
                for c in &m.cases {
                    for s in &c.body {
                        self.collect_rooted(s);
                    }
                }
            }
            Node::ClosureLiteral(c) => self.collect_rooted(&c.body),
            Node::ExprStmt(e) => self.collect_rooted(e),
            Node::AssignStmt(a) => {
                self.collect_rooted(&a.target);
                self.collect_rooted(&a.value);
            }
            Node::CallExpr(c) => {
                for a in &c.args {
                    self.collect_rooted(a);
                }
            }
            Node::ReturnStmt(r) => {
                if let Some(v) = &r.value {
                    self.collect_rooted(v);
                }
            }
            _ => {}
        }
    }

    fn walk(&mut self, node: &Node) {
        match node {
            Node::AssignStmt(a) => {
                // A bare-identifier target rebinds the slot; a
                // place target (field / index / deref) rooted
                // at a rooted name writes receiver storage.
                if !matches!(&*a.target, Node::Identifier(_))
                    && self.is_rooted_place(&a.target)
                {
                    self.facts.direct_write = true;
                }
                self.walk(&a.target);
                self.walk(&a.value);
            }
            Node::CallExpr(c) => {
                self.walk_call(c);
                for a in &c.args {
                    self.walk(a);
                }
                if let Some(callee) = &c.callee {
                    self.walk(callee);
                }
            }
            Node::GoStmt(g) => {
                if let Node::CallExpr(c) = &*g.call {
                    if c.args.iter().any(|a| self.is_rooted_place(a)) {
                        // A goroutine receiving receiver storage
                        // may write it concurrently.
                        self.facts.direct_write = true;
                    }
                    for a in &c.args {
                        self.walk(a);
                    }
                }
            }
            Node::DeferStmt(d) => self.walk(&d.call),
            Node::ClosureLiteral(c) => {
                let saved: Vec<String> = c
                    .params
                    .iter()
                    .filter(|p| self.rooted.contains(&p.name))
                    .map(|p| p.name.clone())
                    .collect();
                for p in &c.params {
                    self.rooted.remove(&p.name);
                }
                self.walk(&c.body);
                for n in saved {
                    self.rooted.insert(n);
                }
            }
            Node::BlockStmt(b) | Node::ArenaStmt(b) => {
                for s in &b.body {
                    self.walk(s);
                }
            }
            Node::IfExpr(i) => {
                self.walk(&i.cond);
                for s in &i.then_block {
                    self.walk(s);
                }
                if let Some(b) = &i.else_block {
                    for s in b {
                        self.walk(s);
                    }
                }
            }
            Node::WhileStmt(w) => {
                self.walk(&w.cond);
                for s in &w.body {
                    self.walk(s);
                }
            }
            Node::ForStmt(f) => {
                self.walk(&f.start);
                if let Some(e) = &f.end {
                    self.walk(e);
                }
                for s in &f.body {
                    self.walk(s);
                }
            }
            Node::MatchExpr(m) => {
                self.walk(&m.val);
                for c in &m.cases {
                    if let Some(g) = &c.guard {
                        self.walk(g);
                    }
                    for s in &c.body {
                        self.walk(s);
                    }
                }
            }
            Node::SwitchExpr(s) => {
                self.walk(&s.val);
                for c in &s.cases {
                    for st in &c.body {
                        self.walk(st);
                    }
                }
            }
            Node::SelectStmt(s) => {
                for arm in &s.arms {
                    if let Some(recv) = &arm.recv {
                        self.walk(recv);
                    }
                    for st in &arm.body {
                        self.walk(st);
                    }
                }
            }
            Node::LetStmt(l) => self.walk(&l.value),
            Node::ConstStmt(c) => self.walk(&c.value),
            Node::LetElseStmt(l) => {
                self.walk(&l.value);
                for s in &l.else_block {
                    self.walk(s);
                }
            }
            Node::LetDestructureStmt(l) => self.walk(&l.value),
            Node::ExprStmt(e) => self.walk(e),
            Node::ReturnStmt(r) => {
                if let Some(v) = &r.value {
                    self.walk(v);
                }
            }
            Node::BinaryExpr(b) => {
                self.walk(&b.left);
                self.walk(&b.right);
            }
            Node::FieldExpr(f) => self.walk(&f.expr),
            Node::IndexExpr(i) => {
                self.walk(&i.target);
                self.walk(&i.index);
            }
            Node::SliceExpr(s) => {
                self.walk(&s.target);
                self.walk(&s.start);
                self.walk(&s.end);
            }
            Node::DerefExpr(d) => self.walk(&d.expr),
            Node::BorrowExpr(b) => self.walk(&b.expr),
            Node::MoveExpr(m) => self.walk(&m.expr),
            Node::CastExpr(c) => self.walk(&c.expr),
            Node::TryExpr(t) => self.walk(&t.expr),
            Node::AwaitExpr(a) => self.walk(&a.expr),
            Node::UnsafeExpr(u) => {
                for st in &u.body {
                    self.walk(st);
                }
            }
            Node::StructLiteral(l) => {
                for f in &l.fields {
                    self.walk(&f.value);
                }
                if let Some(u) = &l.update_expr {
                    self.walk(u);
                }
            }
            Node::TupleLiteral(t) => {
                for e in &t.elements {
                    self.walk(e);
                }
            }
            Node::ArrayLiteral(a) => {
                for e in &a.elements {
                    self.walk(e);
                }
            }
            Node::RepeatArrayLiteral(r) => self.walk(&r.value),
            Node::EnumLiteral(e) => {
                for f in &e.fields {
                    self.walk(&f.value);
                }
            }
            Node::InlineAsmExpr(_) => {
                // Inline asm may write anything it names; the
                // scan cannot see its operands' places, so a
                // rooted receiver stays conservative.
                if self.receiver.is_some() {
                    self.facts.unknown_write = true;
                }
            }
            _ => {}
        }
    }

    fn walk_call(&mut self, c: &CallExpr) {
        let name = c.func_name.as_str();
        // Closure-value callee: unknown body.
        if c.callee.is_some() {
            if c.args.iter().any(|a| self.is_rooted_place(a)) {
                self.facts.unknown_write = true;
            }
            return;
        }
        let recv_rooted = !c.args.is_empty() && self.is_rooted_place(&c.args[0]);
        if recv_rooted {
            if leaf_method_is_mutating(name) {
                self.facts.direct_write = true;
            } else if !leaf_method_is_readonly(name) {
                let method_key = match (
                    freeze_place_root(&c.args[0]),
                    self.receiver,
                    &self.receiver_type_name,
                ) {
                    (Some(root), Some(recv), Some(tname)) if root == recv => {
                        Some(format!("{tname}_{name}"))
                    }
                    _ => None,
                };
                self.facts.calls.push(RootedCall {
                    name: name.to_string(),
                    arg_index: 0,
                    method_key,
                });
            }
        }
        // Rooted passes in argument positions (borrow or
        // plain place forms) resolve against the callee's
        // per-parameter may-write flags at fixpoint time.
        for (i, arg) in c.args.iter().enumerate() {
            if i == 0 && recv_rooted {
                continue;
            }
            let rooted_arg = match arg {
                Node::BorrowExpr(b) => self.is_rooted_place(&b.expr),
                _ => self.is_rooted_place(arg),
            };
            if rooted_arg {
                self.facts.calls.push(RootedCall {
                    name: name.to_string(),
                    arg_index: i,
                    method_key: None,
                });
            }
        }
    }
}

/// Registration-time parameter-write scan (S2 table B2):
/// rooted locals propagate from `params[idx]` through
/// place/borrow/projection bindings to a fixpoint. Index 0
/// is the receiver scan for methods.
pub fn param_write_facts(
    func: &sla_ast::decls::FuncDecl,
    idx: usize,
) -> MethodWriteFacts {
    if func.is_decl_only || idx >= func.params.len() {
        return MethodWriteFacts {
            direct_write: func.is_decl_only,
            unknown_write: false,
            calls: Vec::new(),
        };
    }
    let receiver = func.params[idx].name.as_str();
    let receiver_type_name =
        crate::types_util::concrete_type_name(&func.params[idx].ty)
            .map(|s| s.to_string());
    let mut scan = WriteScan {
        receiver: Some(receiver),
        receiver_type_name,
        rooted: std::collections::HashSet::new(),
        facts: MethodWriteFacts::default(),
    };
    scan.rooted.insert(receiver.to_string());
    loop {
        let before = scan.rooted.len();
        for stmt in &func.body {
            scan.collect_rooted(stmt);
        }
        if scan.rooted.len() == before {
            break;
        }
    }
    for stmt in &func.body {
        scan.walk(stmt);
    }
    scan.facts
}

impl Checker {
    /// SLA-FROZEN-002 diagnostic: write site + freeze site.
    pub fn frozen_write_diag(
        &self,
        line: u32,
        root: Option<&str>,
        what: &str,
    ) -> Diagnostic {
        Diagnostic::marked(
            ErrorKind::FrozenWrite,
            "SLA-FROZEN-002",
            format!(
                "FrozenWrite: {what}; fix: clone a mutable copy (e.g. `.clone()`) or region_promote instead of writing through frozen"
            ),
        )
        .with_point("write site", line)
        .with_point(
            "freeze site",
            root.map(|r| self.frozen_line_of(r)).unwrap_or(0),
        )
    }

    /// The freeze-production line recorded for a frozen
    /// binding (0 when unknown; the diagnostic drops it).
    pub fn frozen_line_of(&self, name: &str) -> u32 {
        let recorded = self
            .frozen_lines
            .iter()
            .rev()
            .find(|(n, _)| n == name)
            .map(|(_, l)| *l)
            .unwrap_or(0);
        if recorded > 0 {
            recorded
        } else {
            self.root_def_line(name)
        }
    }

    pub fn record_frozen_line(&mut self, name: &str, line: u32) {
        if line > 0 {
            self.frozen_lines.push((name.to_string(), line));
        }
    }

    /// The freeze line a new frozen binding inherits from its
    /// value: a `freeze` call's line, else the value root's
    /// recorded line, else the statement line.
    pub fn frozen_line_for_value(&self, value: &Node, stmt_line: u32) -> u32 {
        if let Node::CallExpr(call) = value {
            if call.func_name == "freeze" && call.associated_target.is_none() {
                return call.line;
            }
        }
        if let Some(root) = freeze_place_root(value) {
            let line = self.frozen_line_of(root);
            if line > 0 {
                return line;
            }
        }
        stmt_line
    }

    /// Leaf/std receiver gate (S2 table B3): a mutating leaf
    /// method on a frozen-head receiver is SLA-FROZEN-002.
    pub fn frozen_leaf_receiver_gate(
        &self,
        call: &CallExpr,
        recv_ty_raw: &Type,
    ) -> Option<Diagnostic> {
        if !crate::types_util::type_is_frozen_head(recv_ty_raw) {
            return None;
        }
        if !leaf_method_is_mutating(&call.func_name) {
            return None;
        }
        let root = call
            .args
            .first()
            .and_then(|a| freeze_place_root(a));
        Some(self.frozen_write_diag(
            call.line,
            root,
            &format!(
                "cannot call mutating method `{}` on a frozen value",
                call.func_name
            ),
        ))
    }

    /// Whether parameter `idx` of callable `symbol` may be
    /// written through (fixpoint over the registration-time
    /// facts; unknown callables are may-write).
    pub fn param_is_mutating(&mut self, symbol: &str, idx: usize) -> bool {
        if self.mutating_params.is_none() {
            let mut set: std::collections::HashSet<(String, usize)> =
                std::collections::HashSet::new();
            loop {
                let mut changed = false;
                let symbols: Vec<String> =
                    self.param_write_facts.keys().cloned().collect();
                for sym in symbols {
                    let count = self.param_write_facts[&sym].len();
                    for i in 0..count {
                        if set.contains(&(sym.clone(), i)) {
                            continue;
                        }
                        let facts = self.param_write_facts[&sym][i].clone();
                        let mut writes =
                            facts.direct_write || facts.unknown_write;
                        if !writes {
                            for call in &facts.calls {
                                if self.rooted_call_writes(call, &set) {
                                    writes = true;
                                    break;
                                }
                            }
                        }
                        if writes {
                            set.insert((sym.clone(), i));
                            changed = true;
                        }
                    }
                }
                if !changed {
                    break;
                }
            }
            self.mutating_params = Some(set);
        }
        self.mutating_params
            .as_ref()
            .map(|s| s.contains(&(symbol.to_string(), idx)))
            .unwrap_or(true)
    }

    /// Whether the callable `symbol` may write through its
    /// receiver (parameter 0).
    pub fn method_is_mutating(&mut self, symbol: &str) -> bool {
        self.param_is_mutating(symbol, 0)
    }

    fn rooted_call_writes(
        &self,
        call: &RootedCall,
        mutating: &std::collections::HashSet<(String, usize)>,
    ) -> bool {
        // Plain functions resolve before receiver methods in
        // the call dispatch, so a plain-name hit wins. The
        // per-parameter scan verdict is finer than the coarse
        // `param_may_write` flags (read-only leaf calls on a
        // rooted receiver do not count as writes).
        if self.param_write_facts.contains_key(&call.name) {
            return mutating.contains(&(call.name.clone(), call.arg_index));
        }
        if let Some(sig) = self
            .funcs
            .get(&call.name)
            .or_else(|| self.imported_funcs.get(&call.name))
        {
            return sig
                .param_may_write
                .get(call.arg_index)
                .copied()
                .unwrap_or(true);
        }
        if let Some(key) = &call.method_key {
            if self.param_write_facts.contains_key(key) {
                return mutating.contains(&(key.clone(), 0));
            }
            if let Some(sig) = self
                .funcs
                .get(key)
                .or_else(|| self.imported_funcs.get(key))
            {
                return sig
                    .param_may_write
                    .get(call.arg_index)
                    .copied()
                    .unwrap_or(true);
            }
        }
        // Unresolvable callee: conservative may-write.
        true
    }

    /// Call-site gate (S2 table A5): a frozen-head argument
    /// may not flow into a parameter that may write through
    /// it, unless the parameter itself is frozen-typed (the
    /// callee body is then gated by A2/A4).
    pub fn frozen_arg_gate(
        &mut self,
        callee: Option<&str>,
        param_index: usize,
        param: &crate::checker::ParamSig,
        may_write_fallback: bool,
        arg: &Node,
        arg_ty: &Type,
        line: u32,
    ) -> CheckResult<()> {
        if !crate::types_util::type_is_frozen_head(arg_ty) {
            return Ok(());
        }
        if crate::types_util::type_is_frozen_head(&param.ty) {
            return Ok(());
        }
        // Only judge arguments that could otherwise match the
        // parameter (peeled comparison): an unrelated frozen
        // argument keeps its ordinary TypeMismatch downstream
        // instead of a misleading FrozenWrite.
        let arg_base = crate::types_util::peel_frozen(arg_ty);
        let param_base = crate::types_util::peel_frozen(&param.ty);
        let peel_inner = |t: &Type| match t {
            Type::Borrow(inner) => {
                Some(crate::types_util::peel_frozen(inner))
            }
            _ => None,
        };
        let compatible = crate::types_util::types_equal(&param_base, &arg_base)
            || peel_inner(&arg_base)
                .map(|i| crate::types_util::types_equal(&param_base, &i))
                .unwrap_or(false)
            || match &param_base {
                Type::Borrow(pi) => {
                    crate::types_util::types_equal(pi, &arg_base)
                        || peel_inner(&arg_base)
                            .map(|i| crate::types_util::types_equal(pi, &i))
                            .unwrap_or(false)
                }
                Type::Pointer(pi) => peel_inner(&arg_base)
                    .map(|i| crate::types_util::types_equal(pi, &i))
                    .unwrap_or(false),
                _ => false,
            }
            || crate::types_util::dyn_trait_name(&param_base).is_some();
        if !compatible {
            return Ok(());
        }
        let may_write = match callee {
            Some(sym) if self.param_write_facts.contains_key(sym) => {
                self.param_is_mutating(sym, param_index)
            }
            _ => may_write_fallback,
        };
        if param.is_var || may_write {
            let root = freeze_place_root(arg);
            return Err(self.frozen_write_diag(
                line,
                root,
                &format!(
                    "cannot pass a frozen value to parameter `{}` which may write through it",
                    param.name
                ),
            ));
        }
        Ok(())
    }
}

/// Best-effort statement line for second-point fallbacks
/// (parameter definition vicinity).
pub fn node_stmt_line(node: &Node) -> u32 {
    match node {
        Node::LetStmt(l) => l.line,
        Node::AssignStmt(a) => a.line,
        Node::ReturnStmt(r) => r.line,
        Node::CallExpr(c) => c.line,
        Node::ExprStmt(e) => node_stmt_line(e),
        _ => crate::check_arena::value_line(node),
    }
}
