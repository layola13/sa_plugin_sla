//! R-3: arena domain checking — the `arena { ... }` block statement
//! and the `@arena fn` sugar (F2-A C1 design, Jev U1 = C block form +
//! attribute sugar; U2 = A v1 banned classes; U3 = A clone-only
//! export; U4 = A nested blocks are independent domains).
//!
//! The design postdates the Zig tree this port mirrors (the local
//! `sa_plugin_sla` has no arena surface at all), so the corpus files
//! (`test_error_arena_*` / `test_arena_ok_*`, whose `// expect:` lines
//! and design-section comments are the authority) define the gates:
//!
//! * **ArenaUnsafe** — a root's type closure reaches a banned class:
//!   reference-counted (Arc/Rc/Weak), independent heap (Box),
//!   self-managed containers (HashMap/BTreeMap/HashSet/BTreeSet/
//!   VecDeque/StringBuf), handles (File/Tcp*/Chan/Mutex/RwLock/
//!   OnceLock/RefCell/Sender/Receiver), raw pointers, borrow fields,
//!   unions, opaque structs, and undeclared types (closed world).
//!   The closure substitutes generics and never cuts recursion
//!   (design 2.4: greatest fixpoint still reaches through cycles).
//! * **ArenaEscape** — a root leaves its domain: returned (directly
//!   or reachable through a literal / a closure that captured it),
//!   stored into an outer-domain place, or passed by value to an
//!   ordinary function. Clone-out (borrow in, fresh value out) is the
//!   sanctioned export and stays legal.
//! * **ArenaDomain** — an ordinary-domain (or outer-arena) deep value
//!   is moved INTO an arena binding (design 3 R3 / R6).
//! * **ArenaGoroutine** — a root crosses the goroutine boundary:
//!   sent on a channel or passed to a `go` spawn (design 4).
//!   The written rule (region-p3 58457 S4, design §4.1) is the
//!   Concurrency-Lifetime Rule: a task must terminate before
//!   the arena memory it borrows or holds is reclaimed — with
//!   task interval T = [spawn point, join/drain point] and
//!   domain interval D = [arena entry, arena exit], legal iff
//!   T ⊆ D, statically decidable from lexical structure. The
//!   §4.2 relaxation table (carrier: P2 lexical `scope{}`):
//!   spawn inside the block + join inside the block relaxes
//!   (GoBorrowPayload still applies); a scope-contained chan
//!   receiver relaxes likewise, a chan escaping stays
//!   rejected; spawn outside / handle stored outward / join
//!   outside stays rejected (G-1..G-3, ArenaGoroutine, points
//!   = spawn point + arena exit point). No scope exists yet,
//!   so today every crossing rejects; S4 changes no verdict,
//!   it only writes the rule down (G probes SPEC-ONLY in
//!   `docs/region-p3-58457/probes/`, G4 wired as corpus gate).
//!
//! State lives in a thread-local stack: `checker.rs` is at the
//! 700-line cap, and arena checking is a single-threaded pass, so a
//! scoped stack beside the checker keeps the wiring to a few lines.
//! The stack is always empty outside arena checking.

use std::cell::RefCell;
use std::collections::HashSet;

use sla_ast::exprs::CallExpr;
use sla_ast::node::Node;
use sla_ast::types::Type;

use crate::checker::Checker;
use crate::diag::{CheckResult, Diagnostic, ErrorKind};

/// One live arena domain.
pub struct ArenaFrame {
    /// Scope-frame index of the arena block's own scope. Bindings
    /// defined in exactly this frame are this domain's roots.
    pub frame: usize,
    /// Root names defined directly in this domain so far.
    pub roots: Vec<String>,
    /// Bindings defined in this domain whose value is a closure that
    /// captured one of this domain's roots (escape via return).
    pub tainted_closures: Vec<String>,
    /// region-p3 58457 (S3): root definition lines, parallel to
    /// `roots` entries as (name, line); line 0 when the defining
    /// value carries no line. Feeds the SLA-REGION-102 root-def
    /// point.
    pub root_lines: Vec<(String, u32)>,
    /// region-p3 58457 (S3): bindings defined in this frame
    /// whose value is a `region_promote` result (design §3).
    pub promoted: Vec<PromotedBinding>,
}

/// region-p3 58457 (S3): one promoted binding's domain record.
/// `target` is the arena-stack index of the domain the value
/// now belongs to (`None` = the ordinary domain); `def_index`
/// is the stack index of the frame the binding was defined in.
#[derive(Clone)]
pub struct PromotedBinding {
    pub name: String,
    pub target: Option<usize>,
    pub call_line: u32,
    pub def_index: usize,
}

/// region-p3 58457 (S3): the promote verdict handed from the
/// call check (inside `check_expr`) to `arena_on_let` (after
/// the binding is defined). A stack: nested promotes push
/// inner-first; the consumer takes the top and clears the
/// rest, and frame pop clears leftovers (return-position
/// promotes never reach a let).
#[derive(Clone, Copy)]
pub struct PendingPromote {
    pub target: Option<usize>,
    pub call_line: u32,
}

thread_local! {
    static ARENA_STACK: RefCell<Vec<ArenaFrame>> = const { RefCell::new(Vec::new()) };
    static PENDING_PROMOTE: RefCell<Vec<PendingPromote>> = const { RefCell::new(Vec::new()) };
}

/// region-p3 58457 (S3): record a checked promote's target
/// domain for the enclosing let / return gate.
pub fn push_pending_promote(target: Option<usize>, call_line: u32) {
    PENDING_PROMOTE.with(|p| p.borrow_mut().push(PendingPromote { target, call_line }));
}

/// region-p3 58457 (S3): the innermost pending promote's
/// target (`Some(None)` = ordinary domain), if any.
pub fn pending_promote_target() -> Option<Option<usize>> {
    PENDING_PROMOTE.with(|p| p.borrow().last().map(|pp| pp.target))
}

fn take_pending_promote() -> Option<PendingPromote> {
    PENDING_PROMOTE.with(|p| {
        let mut v = p.borrow_mut();
        let top = v.pop();
        v.clear();
        top
    })
}

fn clear_pending_promote() {
    PENDING_PROMOTE.with(|p| p.borrow_mut().clear());
}

/// region-p3 58457 (S3): best-effort source line of a value
/// node (0 when the form carries none; points skip line 0).
pub fn value_line(node: &Node) -> u32 {
    match node {
        Node::CallExpr(call) => call.line,
        Node::MoveExpr(m) => value_line(&m.expr),
        Node::CastExpr(c) => value_line(&c.expr),
        Node::TryExpr(t) => value_line(&t.expr),
        _ => 0,
    }
}

/// region-p3 58457 (S3): is this call the `region_promote`
/// operator (bare-name form; the checker claims it in the
/// name-special block, so a user function cannot shadow it)?
pub fn is_region_promote_call(call: &CallExpr) -> bool {
    call.func_name == "region_promote"
        && call.associated_target.is_none()
        && call.callee.is_none()
}

/// Push a domain whose roots live in scope frame `frame`
/// (used by `check_arena_block` and the `@arena fn` path).
pub fn push_arena_frame(frame: usize) {
    with_stack(|s| {
        s.push(ArenaFrame {
            frame,
            roots: Vec::new(),
            tainted_closures: Vec::new(),
            root_lines: Vec::new(),
            promoted: Vec::new(),
        })
    });
}

/// Pop the innermost domain.
pub fn pop_arena_frame() {
    clear_pending_promote();
    with_stack(|s| {
        s.pop();
    });
}

fn with_stack<R>(f: impl FnOnce(&mut Vec<ArenaFrame>) -> R) -> R {
    ARENA_STACK.with(|s| f(&mut s.borrow_mut()))
}

/// Whether any arena domain is currently live.
pub fn arena_active() -> bool {
    with_stack(|s| !s.is_empty())
}

fn err(kind: ErrorKind, msg: String) -> Diagnostic {
    Diagnostic::new(kind, msg)
}

const BANNED: &[&str] = &[
    "Arc", "Rc", "Weak", "Box", "RefCell", "Mutex", "RwLock", "OnceLock", "HashMap", "BTreeMap",
    "HashSet", "BTreeSet", "VecDeque", "StringBuf", "File", "TcpStream", "TcpListener",
    "UdpSocket", "Chan", "Sender", "Receiver",
];

/// Flat-world leaf types that need no declaration lookup.
const SAFE_LEAVES: &[&str] = &[
    "String", "Vec", "GrowVec", "Option", "Result", "Self",
];

impl Checker {
    /// Check an `arena { ... }` block (or an `@arena fn` body) as one
    /// arena domain: push a frame, check the body, pop.
    pub fn check_arena_block(&mut self, body: &[Node]) -> CheckResult<()> {
        // `check_block`'s push returns the new frame's index (it
        // appends to the frames vec): depth() is that index exactly.
        let frame = self.scopes.depth();
        push_arena_frame(frame);
        let result = self.check_block(body);
        pop_arena_frame();
        result
    }

    /// Record a freshly defined binding (from `check_let`) with the
    /// arena gates: root safety for this domain's own bindings,
    /// move-in rejection for outer deep values, closure taint.
    pub fn arena_on_let(
        &mut self,
        name: &str,
        ty: &Type,
        value: &Node,
        // region-p3 58457 (S4): the let statement's line; an
        // identifier value carries no line, so the 104 move
        // point falls back to it.
        stmt_line: u32,
    ) -> CheckResult<()> {
        if !arena_active() {
            return Ok(());
        }
        // Domain gate FIRST (design 3 R3 / R6): a let whose value
        // moves a non-Copy, non-borrow value in from outside the
        // CURRENT (innermost) arena domain crosses domains — whether
        // the target lands in the arena frame itself (move_in) or in
        // a nested arena (nested_cross). A bare identifier or an
        // explicit `^` move wrapper is a move source; a root of the
        // current domain is same-domain (its consumption is the
        // ordinary let-move's business). This must precede root
        // registration: "defined in the arena frame" does not make a
        // moved-in outer value an arena root.
        let move_src = match value {
            Node::Identifier(src) => Some(src.as_str()),
            Node::MoveExpr(m) => match &*m.expr {
                Node::Identifier(src) => Some(src.as_str()),
                _ => None,
            },
            _ => None,
        };
        // region-p3 58457 (S3): a move of a promoted binding.
        // Into a deeper frame than the one that defined it the
        // direction is wrong (SLA-REGION-104, design §3.2);
        // in the defining frame it is a rename and the
        // promotion record transfers to the new name.
        if let Some(src) = move_src {
            if let Some(p) = self.promoted_binding(src) {
                let current = with_stack(|s| s.len() - 1);
                if current > p.def_index {
                    return Err(Diagnostic::marked(
                        ErrorKind::RegionPromoteDirection,
                        "SLA-REGION-104",
                        format!(
                            "SLA-REGION-104: promoted value `{src}` is moved back into an inner arena domain; fix: keep the promoted value in its target domain or promote it again at the outer level"
                        ),
                    )
                    .with_point("promote", p.call_line)
                    .with_point("move", if stmt_line != 0 { stmt_line } else { value_line(value) }));
                }
                self.register_promoted(name, p.target, p.call_line);
                return Ok(());
            }
        }
        if let Some(src) = move_src {
            if !self.is_current_root(src) {
                if let Some(t) = self.lookup_ty(src) {
                    if !self.type_is_copy(&t)
                        && !crate::types_util::is_borrow_like_type(&t)
                    {
                        return Err(err(
                            ErrorKind::ArenaDomain,
                            format!(
                                "ArenaDomain: moving ordinary-domain value `{src}` into an arena binding crosses domains; clone it explicitly"
                            ),
                        ));
                    }
                }
            }
        }
        // region-p3 58457 (S3): a promote result binding lives
        // in its TARGET domain, not the defining one: register
        // the promotion (and, for an arena target, root
        // membership in that frame) instead of the generic
        // root registration below.
        if let Node::CallExpr(call) = value {
            // frozen-p1 58861 (S2): `freeze(^region_promote(v))`
            // binds a frozen value in the promote's TARGET
            // domain (X1 combination point) — same registration
            // as the bare promote result.
            let promote_shaped = is_region_promote_call(call)
                || (call.func_name == "freeze"
                    && call.args.len() == 1
                    && matches!(
                        &call.args[0],
                        Node::MoveExpr(m) if matches!(
                            &*m.expr,
                            Node::CallExpr(pc) if is_region_promote_call(pc)
                        )
                    ));
            if promote_shaped {
                if let Some(p) = take_pending_promote() {
                    self.register_promoted(name, p.target, p.call_line);
                    return Ok(());
                }
            }
        }
        let frame_of = self.scopes.frame_of(name);
        let is_root = with_stack(|s| {
            s.last().map(|f| Some(f.frame) == frame_of).unwrap_or(false)
        });
        if is_root {
            // `let b = a;` moving a live root or an outer binding in
            // is judged by the escape/domain gates below the root
            // registration, not by the root-safety closure (whose
            // closed world would misjudge the source type).
            let value_is_move = matches!(value, Node::Identifier(_));
            if !value_is_move {
                self.arena_check_root_safe(name, ty)?;
            }
            let captured = self.expr_reaches_current_root(value);
            let def_line = value_line(value);
            with_stack(|s| {
                if let Some(f) = s.last_mut() {
                    f.roots.push(name.to_string());
                    f.root_lines.push((name.to_string(), def_line));
                    if captured {
                        // Route 4 taint is about VALUES that can carry
                        // the capture out (closures): a plain aggregate
                        // holding a root is itself arena-owned and is
                        // judged by the escape gates on its own root.
                        let closure_like = matches!(
                            value,
                            Node::ClosureLiteral(_) | Node::Identifier(_)
                        );
                        if closure_like {
                            f.tainted_closures.push(name.to_string());
                        }
                    }
                }
            });
            return Ok(());
        }
        Ok(())
    }

    /// Which live arena frame (index into the stack) owns `name` as a
    /// root, if any.
    pub(crate) fn arena_root_domain(&self, name: &str) -> Option<usize> {
        with_stack(|s| {
            s.iter()
                .rposition(|f| f.roots.iter().any(|r| r == name))
        })
    }

    fn is_current_root(&self, name: &str) -> bool {
        with_stack(|s| {
            s.last()
                .map(|f| f.roots.iter().any(|r| r == name))
                .unwrap_or(false)
        })
    }

    /// region-p3 58457 (S3): number of live arena domains.
    pub(crate) fn arena_stack_len(&self) -> usize {
        with_stack(|s| s.len())
    }

    /// region-p3 58457 (S3): the promotion record of `name`,
    /// searching innermost frame first.
    pub(crate) fn promoted_binding(&self, name: &str) -> Option<PromotedBinding> {
        with_stack(|s| {
            s.iter().rev().find_map(|f| {
                f.promoted.iter().rev().find(|p| p.name == name).cloned()
            })
        })
    }

    /// region-p3 58457 (S3): `Some(k)` when `name` is a
    /// promoted binding whose value still belongs to arena
    /// domain `k` (escaping it is an arena escape).
    pub(crate) fn promoted_arena_target(&self, name: &str) -> Option<usize> {
        self.promoted_binding(name).and_then(|p| p.target)
    }

    /// region-p3 58457 (S3): definition line of root `name`
    /// (0 when unknown).
    pub(crate) fn root_def_line(&self, name: &str) -> u32 {
        let arena_line = with_stack(|s| {
            s.iter().rev().find_map(|f| {
                f.root_lines
                    .iter()
                    .rev()
                    .find(|(n, _)| n == name)
                    .map(|(_, l)| *l)
            })
        })
        .unwrap_or(0);
        if arena_line > 0 {
            return arena_line;
        }
        // frozen-p1 58861 (S1): fall back to the let-site ledger
        // so SLA-FROZEN-004's definition point also resolves
        // outside arena blocks.
        self.def_lines
            .iter()
            .rev()
            .find(|(n, _)| n == name)
            .map(|(_, l)| *l)
            .unwrap_or(0)
    }

    /// region-p3 58457 (S3): register `name` (just defined in
    /// the innermost frame) as a promote result living in
    /// `target` domain; an arena target also gains root
    /// membership in that frame.
    fn register_promoted(&self, name: &str, target: Option<usize>, call_line: u32) {
        with_stack(|s| {
            let def_index = s.len() - 1;
            if let Some(f) = s.last_mut() {
                f.promoted.push(PromotedBinding {
                    name: name.to_string(),
                    target,
                    call_line,
                    def_index,
                });
            }
            if let Some(k) = target {
                if let Some(f) = s.get_mut(k) {
                    f.roots.push(name.to_string());
                    f.root_lines.push((name.to_string(), call_line));
                }
            }
        });
    }

    /// region-p3 58457 (S3): does `expr` reach a promoted
    /// binding that still belongs to an arena domain?
    pub fn expr_reaches_promoted_arena(&self, expr: &Node) -> bool {
        match expr {
            Node::Identifier(name) => self.promoted_arena_target(name).is_some(),
            Node::MoveExpr(m) => self.expr_reaches_promoted_arena(&m.expr),
            Node::CastExpr(c) => self.expr_reaches_promoted_arena(&c.expr),
            Node::TryExpr(t) => self.expr_reaches_promoted_arena(&t.expr),
            Node::FieldExpr(f) => self.expr_reaches_promoted_arena(&f.expr),
            Node::IndexExpr(i) => self.expr_reaches_promoted_arena(&i.target),
            Node::StructLiteral(lit) => lit
                .fields
                .iter()
                .any(|f| self.expr_reaches_promoted_arena(&f.value)),
            Node::EnumLiteral(lit) => lit
                .fields
                .iter()
                .any(|f| self.expr_reaches_promoted_arena(&f.value)),
            Node::TupleLiteral(lit) => lit
                .elements
                .iter()
                .any(|e| self.expr_reaches_promoted_arena(e)),
            Node::ArrayLiteral(lit) => lit
                .elements
                .iter()
                .any(|e| self.expr_reaches_promoted_arena(e)),
            _ => false,
        }
    }

    /// region-p3 58457 (S3): the outermost `region_promote`
    /// call inside `expr`, if any (return-position promote
    /// results are judged by their target domain).
    fn find_promote_call<'n>(&self, expr: &'n Node) -> Option<&'n CallExpr> {
        match expr {
            Node::CallExpr(call) => {
                if is_region_promote_call(call) {
                    Some(call)
                } else {
                    call.args.iter().find_map(|a| self.find_promote_call(a))
                }
            }
            Node::MoveExpr(m) => self.find_promote_call(&m.expr),
            Node::CastExpr(c) => self.find_promote_call(&c.expr),
            Node::TryExpr(t) => self.find_promote_call(&t.expr),
            Node::FieldExpr(f) => self.find_promote_call(&f.expr),
            Node::IndexExpr(i) => self.find_promote_call(&i.target),
            Node::StructLiteral(lit) => lit
                .fields
                .iter()
                .find_map(|f| self.find_promote_call(&f.value)),
            Node::EnumLiteral(lit) => lit
                .fields
                .iter()
                .find_map(|f| self.find_promote_call(&f.value)),
            Node::TupleLiteral(lit) => lit
                .elements
                .iter()
                .find_map(|e| self.find_promote_call(e)),
            Node::ArrayLiteral(lit) => lit
                .elements
                .iter()
                .find_map(|e| self.find_promote_call(e)),
            _ => None,
        }
    }

    /// region-p3 58457 (S3): static source-domain derivation
    /// for a promote argument, mirroring
    /// `classify_promote_source` without its diagnostics
    /// (the return gate runs before the value is typed).
    /// `None` = not an owned root / owned temporary shape.
    pub(crate) fn promote_source_domain(&self, arg: &Node) -> Option<usize> {
        match arg {
            Node::Identifier(name) => self.arena_root_domain(name),
            Node::MoveExpr(m) => self.promote_source_domain(&m.expr),
            Node::CastExpr(c) => self.promote_source_domain(&c.expr),
            Node::TryExpr(t) => self.promote_source_domain(&t.expr),
            Node::BorrowExpr(_)
            | Node::FieldExpr(_)
            | Node::IndexExpr(_)
            | Node::DerefExpr(_)
            | Node::ClosureLiteral(_) => None,
            Node::CallExpr(inner) if is_region_promote_call(inner) => {
                let domain = inner
                    .args
                    .first()
                    .and_then(|a| self.promote_source_domain(a))?;
                if domain == 0 {
                    None
                } else {
                    Some(domain - 1)
                }
            }
            _ => Some(self.arena_stack_len() - 1),
        }
    }

    /// ArenaUnsafe gate: the root type's closure must stay inside the
    /// flat value world (design 2.2 / 2.4).
    fn arena_check_root_safe(&mut self, name: &str, ty: &Type) -> CheckResult<()> {
        let mut visiting: HashSet<String> = HashSet::new();
        if let Some((bad, class)) = self.type_closure_banned(ty, &mut visiting) {
            return Err(err(
                ErrorKind::ArenaUnsafe,
                format!(
                    "ArenaUnsafe: arena root `{name}` of type {} reaches forbidden type {bad} ({class}) in its type closure",
                    crate::types_util::type_desc(ty)
                ),
            ));
        }
        Ok(())
    }

    /// Greatest-fixpoint closure walk: returns the first banned leaf
    /// `(type description, class)` reachable from `ty`. `visiting`
    /// accumulates every user type already entered — recursion is
    /// NOT cut for reachability (a recursive type is unsafe iff any
    /// unfolding reaches a banned leaf), so a name is only skipped
    /// after its full expansion found nothing.
    pub(crate) fn type_closure_banned(
        &mut self,
        ty: &Type,
        visiting: &mut HashSet<String>,
    ) -> Option<(String, &'static str)> {
        match ty {
            Type::Pointer(_) => Some(("raw pointer".to_string(), "raw pointer")),
            Type::Borrow(_) => Some(("borrow".to_string(), "borrow view")),
            Type::Array(at) => self.type_closure_banned(&at.elem, visiting),
            Type::Tuple(tt) => {
                for e in &tt.elems {
                    if let Some(b) = self.type_closure_banned(e, visiting) {
                        return Some(b);
                    }
                }
                None
            }
            Type::Future(inner) => self.type_closure_banned(inner, visiting),
            // frozen-p1 58861 (S1): the banned closure walk
            // penetrates the frozen wrapper (a banned class
            // inside a frozen payload stays banned).
            Type::Frozen(inner) => self.type_closure_banned(inner, visiting),
            Type::UserDefined(ud) => {
                let (name, generics) = (&ud.name, &ud.generics);
                let base = name.rsplit("::").next().unwrap_or(name.as_str());
                if BANNED.contains(&base) {
                    return Some((base.to_string(), "forbidden arena type class"));
                }
                if base == "Vec" || base == "GrowVec" {
                    if let Some(elem) = generics.first() {
                        return self.type_closure_banned(&elem.clone(), visiting);
                    }
                    return None;
                }
                if base == "Option" || base == "Result" {
                    for g in generics.clone() {
                        if let Some(b) = self.type_closure_banned(&g, visiting) {
                            return Some(b);
                        }
                    }
                    return None;
                }
                if SAFE_LEAVES.contains(&base) {
                    return None;
                }
                if visiting.contains(base) {
                    return None;
                }
                // User struct: expand fields with generic substitution.
                if let Some(info) = self.structs.get(base).cloned() {
                    if info.is_union {
                        return Some((base.to_string(), "union"));
                    }
                    if info.is_opaque {
                        return Some((base.to_string(), "opaque type"));
                    }
                    visiting.insert(base.to_string());
                    let params = info.generics.clone();
                    for (_, fty) in &info.fields {
                        let sub = substitute_generics(fty, &params, generics);
                        if let Some(b) = self.type_closure_banned(&sub, visiting) {
                            return Some(b);
                        }
                    }
                    return None;
                }
                if let Some(variants) = self.enum_variants.get(base).cloned() {
                    visiting.insert(base.to_string());
                    for v in &variants {
                        let params = v.generics.clone();
                        for f in &v.fields {
                            let sub = substitute_generics(&f.1, &params, generics);
                            if let Some(b) = self.type_closure_banned(&sub, visiting) {
                                return Some(b);
                            }
                        }
                    }
                    return None;
                }
                if self.aliases.contains_key(base) {
                    let target = self.aliases.get(base).cloned().unwrap();
                    visiting.insert(base.to_string());
                    return self.type_closure_banned(&target, visiting);
                }
                // Closed world: an undeclared type is unverifiable.
                Some((base.to_string(), "unverifiable (undeclared type)"))
            }
            _ => None,
        }
    }

    /// Does `expr` reach a root of the CURRENT (innermost) arena
    /// domain by value? Walks literals, moves, casts, field/index
    /// projections and closure bodies; call results are fresh values
    /// (only a call's by-value root ARGUMENT is an escape, handled by
    /// the call-arg gate, and a tainted closure callee is an escape).
    pub fn expr_reaches_current_root(&self, expr: &Node) -> bool {
        match expr {
            Node::Identifier(name) => {
                self.is_current_root(name)
                    || with_stack(|s| {
                        s.last()
                            .map(|f| f.tainted_closures.iter().any(|t| t == name))
                            .unwrap_or(false)
                    })
            }
            Node::MoveExpr(m) => self.expr_reaches_current_root(&m.expr),
            Node::CastExpr(c) => self.expr_reaches_current_root(&c.expr),
            Node::TryExpr(t) => self.expr_reaches_current_root(&t.expr),
            Node::FieldExpr(f) => self.expr_reaches_current_root(&f.expr),
            Node::IndexExpr(i) => self.expr_reaches_current_root(&i.target),
            Node::StructLiteral(lit) => lit
                .fields
                .iter()
                .any(|f| self.expr_reaches_current_root(&f.value)),
            Node::EnumLiteral(lit) => lit
                .fields
                .iter()
                .any(|f| self.expr_reaches_current_root(&f.value)),
            Node::TupleLiteral(lit) => lit
                .elements
                .iter()
                .any(|e| self.expr_reaches_current_root(e)),
            Node::ArrayLiteral(lit) => lit
                .elements
                .iter()
                .any(|e| self.expr_reaches_current_root(e)),
            Node::ClosureLiteral(c) => self.expr_mentions_current_root(&c.body),
            Node::CallExpr(call) => {
                // A call THROUGH a tainted closure binding invokes
                // the capture: `return f(1)` moves the closure (and
                // with it the root it captured) out of the domain.
                // The callee binding arrives either as `call.callee`
                // (immediately-invoked form) or, for bare-name calls,
                // as `call.func_name` with no callee/associated
                // target — the second shape is the ordinary one and
                // was previously unexamined (R-3 closure_capture).
                let callee_name = match &call.callee {
                    Some(c) => match c.as_ref() {
                        Node::Identifier(name) => Some(name.as_str()),
                        _ => None,
                    },
                    None => {
                        if call.associated_target.is_none() {
                            Some(call.func_name.as_str())
                        } else {
                            None
                        }
                    }
                };
                if let Some(name) = callee_name {
                    if with_stack(|s| {
                        s.last()
                            .map(|f| f.tainted_closures.iter().any(|t| t == name))
                            .unwrap_or(false)
                    }) {
                        return true;
                    }
                }
                false
            }
            _ => false,
        }
    }

    /// Deep mention scan for closure bodies ONLY (route 4 taint):
    /// a closure whose body mentions a current root anywhere —
    /// including inside call arguments (`len(v)`) — captures it.
    /// Ordinary reachability deliberately does NOT scan call
    /// arguments (a call RESULT is a fresh value: clone_out).
    fn expr_mentions_current_root(&self, expr: &Node) -> bool {
        if self.expr_reaches_current_root(expr) {
            return true;
        }
        match expr {
            Node::CallExpr(call) => {
                call.args.iter().any(|a| self.expr_mentions_current_root(a))
                    || call
                        .callee
                        .as_deref()
                        .map(|c| self.expr_mentions_current_root(c))
                        .unwrap_or(false)
            }
            Node::BinaryExpr(b) => {
                self.expr_mentions_current_root(&b.left)
                    || self.expr_mentions_current_root(&b.right)
            }
            Node::CastExpr(c) => self.expr_mentions_current_root(&c.expr),
            Node::MoveExpr(m) => self.expr_mentions_current_root(&m.expr),
            Node::BorrowExpr(b) => self.expr_mentions_current_root(&b.expr),
            Node::TryExpr(t) => self.expr_mentions_current_root(&t.expr),
            Node::FieldExpr(f) => self.expr_mentions_current_root(&f.expr),
            Node::IndexExpr(i) => {
                self.expr_mentions_current_root(&i.target)
                    || self.expr_mentions_current_root(&i.index)
            }
            Node::StructLiteral(lit) => lit
                .fields
                .iter()
                .any(|f| self.expr_mentions_current_root(&f.value)),
            Node::EnumLiteral(lit) => lit
                .fields
                .iter()
                .any(|f| self.expr_mentions_current_root(&f.value)),
            Node::TupleLiteral(lit) => lit
                .elements
                .iter()
                .any(|e| self.expr_mentions_current_root(e)),
            Node::ArrayLiteral(lit) => lit
                .elements
                .iter()
                .any(|e| self.expr_mentions_current_root(e)),
            _ => false,
        }
    }

    /// frozen-p1 58861 (S2, muse 59317): the definition line of
    /// the first current-domain root `expr` reaches (0 when
    /// none) — the arena anchor point of the escape/goroutine
    /// diagnostics (SLA-FROZEN-005 reuses these codes, and the
    /// two-point form is required).
    fn expr_root_line(&self, expr: &Node) -> u32 {
        match expr {
            Node::Identifier(name) => {
                if self.is_current_root(name) {
                    self.root_def_line(name)
                } else {
                    0
                }
            }
            Node::CallExpr(call) => call
                .args
                .iter()
                .map(|a| self.expr_root_line(a))
                .find(|l| *l > 0)
                .unwrap_or(0),
            Node::BinaryExpr(b) => {
                let l = self.expr_root_line(&b.left);
                if l > 0 { l } else { self.expr_root_line(&b.right) }
            }
            Node::CastExpr(c) => self.expr_root_line(&c.expr),
            Node::MoveExpr(m) => self.expr_root_line(&m.expr),
            Node::BorrowExpr(b) => self.expr_root_line(&b.expr),
            Node::TryExpr(t) => self.expr_root_line(&t.expr),
            Node::FieldExpr(f) => self.expr_root_line(&f.expr),
            Node::IndexExpr(i) => {
                let l = self.expr_root_line(&i.target);
                if l > 0 { l } else { self.expr_root_line(&i.index) }
            }
            Node::StructLiteral(lit) => lit
                .fields
                .iter()
                .map(|f| self.expr_root_line(&f.value))
                .find(|l| *l > 0)
                .unwrap_or(0),
            Node::EnumLiteral(lit) => lit
                .fields
                .iter()
                .map(|f| self.expr_root_line(&f.value))
                .find(|l| *l > 0)
                .unwrap_or(0),
            Node::TupleLiteral(lit) => lit
                .elements
                .iter()
                .map(|e| self.expr_root_line(e))
                .find(|l| *l > 0)
                .unwrap_or(0),
            Node::ArrayLiteral(lit) => lit
                .elements
                .iter()
                .map(|e| self.expr_root_line(e))
                .find(|l| *l > 0)
                .unwrap_or(0),
            _ => 0,
        }
    }

    /// frozen-p1 58861 (S2, muse 59317): the promote call line of
    /// the first promoted-arena identifier `expr` reaches (0
    /// when none) — the anchor point of the promoted arms.
    fn expr_promoted_line(&self, expr: &Node) -> u32 {
        match expr {
            Node::Identifier(name) => self
                .promoted_binding(name)
                .filter(|_| self.promoted_arena_target(name).is_some())
                .map(|p| p.call_line)
                .unwrap_or(0),
            Node::CallExpr(call) => call
                .args
                .iter()
                .map(|a| self.expr_promoted_line(a))
                .find(|l| *l > 0)
                .unwrap_or(0),
            Node::CastExpr(c) => self.expr_promoted_line(&c.expr),
            Node::MoveExpr(m) => self.expr_promoted_line(&m.expr),
            Node::BorrowExpr(b) => self.expr_promoted_line(&b.expr),
            Node::TryExpr(t) => self.expr_promoted_line(&t.expr),
            Node::FieldExpr(f) => self.expr_promoted_line(&f.expr),
            Node::IndexExpr(i) => self.expr_promoted_line(&i.target),
            Node::StructLiteral(lit) => lit
                .fields
                .iter()
                .map(|f| self.expr_promoted_line(&f.value))
                .find(|l| *l > 0)
                .unwrap_or(0),
            Node::TupleLiteral(lit) => lit
                .elements
                .iter()
                .map(|e| self.expr_promoted_line(e))
                .find(|l| *l > 0)
                .unwrap_or(0),
            _ => 0,
        }
    }

    /// Return gate (escape route 1): a return value that reaches a
    /// current-domain root moves block memory to the caller.
    pub fn arena_check_return(
        &self,
        value: Option<&Node>,
        // frozen-p1 58861 (S2, muse 59317): the return
        // statement's line, for the escape point (identifier
        // values carry no line of their own).
        stmt_line: u32,
    ) -> CheckResult<()> {
        if !arena_active() {
            return Ok(());
        }
        if let Some(v) = value {
            let escape_line = if stmt_line != 0 {
                stmt_line
            } else {
                value_line(v)
            };
            if self.expr_reaches_current_root(v) {
                return Err(err(
                    ErrorKind::ArenaEscape,
                    "ArenaEscape: returning an arena-owned value moves it out of its arena domain; clone it out explicitly".to_string(),
                )
                .with_point("escape site", escape_line)
                .with_point("arena root site", self.expr_root_line(v)));
            }
            // region-p3 58457 (S3): a promoted value that still
            // belongs to an outer arena domain escapes that
            // domain by returning; a promote result in return
            // position is judged by its pending target domain.
            if self.expr_reaches_promoted_arena(v) {
                return Err(err(
                    ErrorKind::ArenaEscape,
                    "ArenaEscape: returning a promoted value that still belongs to an outer arena domain moves it out of that domain; promote it again to the ordinary domain".to_string(),
                )
                .with_point("escape site", escape_line)
                .with_point("promote site", self.expr_promoted_line(v)));
            }
            // The return gate runs before the value is
            // checked, so the promote target is derived
            // statically from the source's domain (the call
            // check re-judges 101-103 when the value is typed).
            if let Some(call) = self.find_promote_call(v) {
                if let Some(domain) = call.args.first().and_then(|a| self.promote_source_domain(a)) {
                    if domain > 0 {
                        return Err(err(
                            ErrorKind::ArenaEscape,
                            "ArenaEscape: returning a value promoted only to an outer arena domain moves it out of that domain; promote it again to the ordinary domain".to_string(),
                        )
                        .with_point("escape site", escape_line)
                        .with_point("promote site", call.line));
                    }
                }
            }
        }
        Ok(())
    }

    /// Store gate (escape route 2): assigning a current-domain root
    /// into a place owned by an outer domain.
    pub fn arena_check_assign(
        &self,
        target: &Node,
        value: &Node,
        // region-p3 58457 (S4): the assign statement's line,
        // for the 104 move point (identifier values carry
        // no line of their own).
        stmt_line: u32,
    ) -> CheckResult<()> {
        if !arena_active() {
            return Ok(());
        }
        if let Node::Identifier(name) = target {
            // region-p3 58457 (S3): storing a promoted value
            // into a deeper domain's root is SLA-REGION-104;
            // storing one that still belongs to an arena
            // domain into an outer place is an escape.
            if let Node::Identifier(src) = value {
                if let Some(p) = self.promoted_binding(src) {
                    if let Some(t_idx) = self.arena_root_domain(name) {
                        if t_idx > p.def_index {
                            return Err(Diagnostic::marked(
                                ErrorKind::RegionPromoteDirection,
                                "SLA-REGION-104",
                                format!(
                                    "SLA-REGION-104: promoted value `{src}` is stored back into an inner arena domain; fix: keep the promoted value in its target domain or promote it again at the outer level"
                                ),
                            )
                            .with_point("promote", p.call_line)
                            .with_point("move", if stmt_line != 0 { stmt_line } else { value_line(value) }));
                        }
                    }
                }
            }
            if !self.is_current_root(name) && self.expr_reaches_current_root(value) {
                return Err(err(
                    ErrorKind::ArenaEscape,
                    format!(
                        "ArenaEscape: storing an arena-owned value into outer-domain place `{name}` moves it out of its arena domain"
                    ),
                )
                .with_point(
                    "escape site",
                    if stmt_line != 0 { stmt_line } else { value_line(value) },
                )
                .with_point("arena root site", self.expr_root_line(value)));
            }
            if !self.is_current_root(name) && self.expr_reaches_promoted_arena(value) {
                return Err(err(
                    ErrorKind::ArenaEscape,
                    format!(
                        "ArenaEscape: storing a promoted value that still belongs to an arena domain into outer-domain place `{name}` moves it out of that domain"
                    ),
                )
                .with_point(
                    "escape site",
                    if stmt_line != 0 { stmt_line } else { value_line(value) },
                )
                .with_point("promote site", self.expr_promoted_line(value)));
            }
        }
        Ok(())
    }

    /// Call gates (escape routes 3, 5, 6): by-value root arguments.
    /// `recv_ty` is the receiver type for method-form calls (args[0]
    /// is the receiver); `None` for plain calls.
    pub fn arena_check_call(
        &self,
        call: &sla_ast::exprs::CallExpr,
        recv_ty: Option<&Type>,
    ) -> CheckResult<()> {
        if !arena_active() {
            return Ok(());
        }
        let is_method = recv_ty.is_some();
        // Route 6: `go` spawn of a root (parser wraps the spawn in a
        // call named `go` — see the go slice; until that slice lands
        // this arm is inert).
        if call.func_name == "go" {
            for a in &call.args {
                // region-p3 58457 (S2): a region-tied result
                // crossing to a goroutine substitutes its tied
                // domain into this route (SLA-REGION-004).
                self.region_check_escape_crossing(
                    a,
                    call.line,
                    "the goroutine boundary",
                )?;
                if self.expr_reaches_current_root(a) {
                    return Err(err(
                        ErrorKind::ArenaGoroutine,
                        "ArenaGoroutine: passing an arena-owned value to a spawned function crosses the goroutine boundary; clone it out first".to_string(),
                    )
                    .with_point("spawn site", call.line)
                    .with_point("arena root site", self.expr_root_line(a)));
                }
                // region-p3 58457 (S3): a promoted value still
                // owned by an arena domain crosses the same
                // boundary.
                if self.expr_reaches_promoted_arena(a) {
                    return Err(err(
                        ErrorKind::ArenaGoroutine,
                        "ArenaGoroutine: passing a promoted value that still belongs to an arena domain to a spawned function crosses the goroutine boundary; promote it to the ordinary domain first".to_string(),
                    )
                    .with_point("spawn site", call.line)
                    .with_point("promote site", self.expr_promoted_line(a)));
                }
            }
            return Ok(());
        }
        // Route 5: channel send of a root.
        if is_method && call.func_name == "send" {
            if let Some(rt) = recv_ty {
                if let Type::UserDefined(ud) = rt {
                    let base = ud.name.rsplit("::").next().unwrap_or(ud.name.as_str());
                    if base == "Chan" || base == "Sender" {
                        for a in call.args.iter().skip(1) {
                            // region-p3 58457 (S2): tied-domain
                            // substitution on the channel route
                            // (SLA-REGION-004).
                            self.region_check_escape_crossing(
                                a,
                                call.line,
                                "a channel",
                            )?;
                            if self.expr_reaches_current_root(a) {
                                return Err(err(
                                    ErrorKind::ArenaGoroutine,
                                    "ArenaGoroutine: sending an arena-owned value on a channel crosses the goroutine boundary; clone it out first".to_string(),
                                )
                                .with_point("send site", call.line)
                                .with_point("arena root site", self.expr_root_line(a)));
                            }
                            // region-p3 58457 (S3): promoted
                            // values still in an arena domain
                            // cross the same boundary.
                            if self.expr_reaches_promoted_arena(a) {
                                return Err(err(
                                    ErrorKind::ArenaGoroutine,
                                    "ArenaGoroutine: sending a promoted value that still belongs to an arena domain on a channel crosses the goroutine boundary; promote it to the ordinary domain first".to_string(),
                                )
                                .with_point("send site", call.line)
                                .with_point("promote site", self.expr_promoted_line(a)));
                            }
                        }
                        return Ok(());
                    }
                }
            }
        }
        // Route 3: by-value root argument to an ordinary callee.
        // Exemptions: borrow arguments (not Identifier nodes),
        // method calls whose receiver is itself a current root
        // (same-domain container traffic: push/insert), and macro
        // calls (their arguments are token material, expanded in
        // place — e.g. `assert_eq!(root, ..)` reads). Plain-call
        // arguments are gated POST-resolution (see
        // `arena_check_plain_call_args`), because the R-6/D-C7
        // capability and consumption discipline must judge first;
        // this pre-pass only judges method-form calls, whose args
        // have not been consumed yet at this point.
        if !is_method {
            return Ok(());
        }
        if self.macros.contains_key(&call.func_name) {
            return Ok(());
        }
        if is_method {
            if let Some(Node::Identifier(recv)) = call.args.first() {
                if self.is_current_root(recv) {
                    return Ok(());
                }
            }
        }
        let start = if is_method { 1 } else { 0 };
        for a in call.args.iter().skip(start) {
            if let Node::Identifier(name) = a {
                if self.is_current_root(name) {
                    return Err(err(
                        ErrorKind::ArenaEscape,
                        format!(
                            "ArenaEscape: passing arena-owned value `{name}` by value to `{}` moves it out of its arena domain; pass a borrow or clone it",
                            call.func_name
                        ),
                    )
                    .with_point("escape site", call.line)
                    .with_point("arena root site", self.root_def_line(name)));
                }
                // region-p3 58457 (S3): a promoted value still
                // owned by an arena domain escapes it the same
                // way.
                if self.promoted_arena_target(name).is_some() {
                    return Err(err(
                        ErrorKind::ArenaEscape,
                        format!(
                            "ArenaEscape: passing promoted value `{name}` by value to `{}` moves it out of the arena domain it still belongs to; pass a borrow or promote it to the ordinary domain",
                            call.func_name
                        ),
                    )
                    .with_point("escape site", call.line)
                    .with_point(
                        "promote site",
                        self.promoted_binding(name).map(|p| p.call_line).unwrap_or(0),
                    ));
                }
            }
        }
        Ok(())
    }
}

/// Substitute struct/enum generic parameters by the use-site
/// arguments (design 2.2: generic substitution is a closure edge).
pub fn substitute_generics(ty: &Type, params: &[String], args: &[Type]) -> Type {
    match ty {
        Type::UserDefined(ud) if ud.generics.is_empty() => {
            if let Some(pos) = params.iter().position(|p| p == &ud.name) {
                if let Some(arg) = args.get(pos) {
                    return arg.clone();
                }
            }
            ty.clone()
        }
        Type::UserDefined(ud) => Type::UserDefined(sla_ast::types::UserDefined {
            name: ud.name.clone(),
            generics: ud
                .generics
                .iter()
                .map(|g| substitute_generics(g, params, args))
                .collect(),
        }),
        Type::Array(at) => Type::Array(sla_ast::types::ArrayType {
            elem: Box::new(substitute_generics(&at.elem, params, args)),
            len: at.len,
        }),
        Type::Tuple(tt) => Type::Tuple(sla_ast::types::TupleType {
            elems: tt
                .elems
                .iter()
                .map(|e| substitute_generics(e, params, args))
                .collect(),
        }),
        Type::Borrow(inner) => {
            Type::Borrow(Box::new(substitute_generics(inner, params, args)))
        }
        Type::Pointer(inner) => {
            Type::Pointer(Box::new(substitute_generics(inner, params, args)))
        }
        _ => ty.clone(),
    }
}

impl Checker {
    /// Route 3 for PLAIN calls, run after the call has been fully
    /// checked (resolution + argument discipline + consumption):
    /// a current-root binding that the call CONSUMED is an escape.
    /// Borrow reads and preserved copies stay Active and pass.
    pub fn arena_check_plain_call_args(&mut self, call: &CallExpr) {
        if !arena_active() || call.associated_target.is_some() {
            return;
        }
        if self.macros.contains_key(&call.func_name) {
            return;
        }
        // Signature-based route 3 (design 3): ANY by-value pass of
        // a current root to a plain user function moves it out of
        // the domain — independent of the checker's consumption
        // ledger (D-C7/C1: ordinary call args are not consumed;
        // Vec/GrowVec args are emitter-cloned). Borrow parameters,
        // borrow/pointer-typed parameters, and Copy arguments are
        // reads, not moves. Overload sets are judged only when the
        // matching candidate is unambiguous by arity.
        let sig_params: Option<Vec<(bool, bool, Type)>> = if let Some(sig) =
            self.funcs.get(&call.func_name).or_else(|| {
                self.imported_funcs.get(&call.func_name)
            }) {
            Some(
                sig.params
                    .iter()
                    .map(|p| (p.is_borrow, p.is_move, p.ty.clone()))
                    .collect(),
            )
        } else if let Some(set) = self.func_overload_sets.get(&call.func_name) {
            let mut by_arity = set
                .iter()
                .filter(|s| s.params.len() == call.args.len());
            match (by_arity.next(), by_arity.next()) {
                (Some(only), None) => Some(
                    only.params
                        .iter()
                        .map(|p| (p.is_borrow, p.is_move, p.ty.clone()))
                        .collect(),
                ),
                _ => None,
            }
        } else {
            None
        };
        let Some(params) = sig_params else {
            return;
        };
        for (idx, a) in call.args.iter().enumerate() {
            if let Node::Identifier(name) = a {
                // region-p3 58457 (S3): promoted values still
                // owned by an arena domain ride the same
                // signature-based route 3.
                let promoted_arena = self.promoted_arena_target(name).is_some();
                if !self.is_current_root(name) && !promoted_arena {
                    continue;
                }
                let Some((is_borrow, _is_move, pty)) = params.get(idx) else {
                    continue;
                };
                if *is_borrow {
                    continue;
                }
                if matches!(pty, Type::Borrow(_) | Type::Pointer(_)) {
                    continue;
                }
                if let Some(t) = self.lookup_ty(name) {
                    if self.type_is_copy(&t) {
                        continue;
                    }
                } else {
                    continue;
                }
                // Recorded for the caller to raise (the call's own
                // result type is already computed).
                self.arena_pending_escape = Some(format!(
                    "ArenaEscape: passing arena-owned value `{name}` by value to `{}` moves it out of its arena domain; pass a borrow or clone it",
                    call.func_name
                ));
                // frozen-p1 58861 (S2, muse 59317): the two
                // points ride along to the raise site.
                self.arena_pending_escape_points = Some((
                    call.line,
                    if promoted_arena {
                        self.promoted_binding(name).map(|p| p.call_line).unwrap_or(0)
                    } else {
                        self.root_def_line(name)
                    },
                    promoted_arena,
                ));
                return;
            }
        }
    }

}
