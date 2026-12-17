//! frozen-p1 58861 (S3 file-lines split): the S2 receiver-write
//! scan and leaf mutating tables, split out of check_freeze.rs
//! to keep every file under the 700-line limit. Paths are
//! re-exported from check_freeze.rs.

use crate::diag::{CheckResult, Diagnostic, ErrorKind};
use crate::types_util::{is_borrow_like_type, node_key_of, type_desc};
use sla_ast::exprs::CallExpr;
use sla_ast::node::Node;
use sla_ast::types::Type;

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
pub(crate) fn freeze_place_root(node: &Node) -> Option<&str> {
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
