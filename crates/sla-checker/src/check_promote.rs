//! region-p3 58457 (S3): the `region_promote` operator's
//! check surface (design §3, codes SLA-REGION-101..104).
//!
//! `region_promote(x)` deep-copies an owned arena value into
//! the immediately enclosing domain (the parent arena, or the
//! ordinary domain from the outermost arena). The checker
//! side owns four gates:
//!
//! * 101 — no live arena domain: there is no source domain
//!   to promote from.
//! * 103 — the source is not an owned value of a live arena
//!   domain (a borrow, a projection, or an ordinary-domain
//!   binding): promote consumes an owned root or an owned
//!   temporary.
//! * 102 — the source type's closure reaches an ArenaUnsafe
//!   banned class (the same BANNED/SAFE_LEAVES closure as
//!   the root gate, `type_closure_banned`): deep-copy
//!   semantics are undefined for banned classes. Gate order
//!   note: a banned-type ROOT is already rejected at its
//!   defining let by ArenaUnsafe (the root gate runs first),
//!   so 102 is reached through owned temporaries (and any
//!   root the root gate's move form skipped).
//! * 104 — a promoted value moved back into a deeper arena
//!   domain; judged in `check_arena.rs` (let/assign gates),
//!   where the domain stack lives.
//!
//! Consumption (design §3.1, probe P5): promoting a root
//! consumes its binding (move semantics), so reuse is the
//! ordinary UseAfterMove. Copy-typed roots are not consumed
//! (a copy is the deep copy). The result's domain is handed
//! to `arena_on_let` / the return gate through the pending
//! promote channel in `check_arena.rs`.

use std::collections::HashSet;

use sla_ast::exprs::CallExpr;
use sla_ast::node::Node;
use sla_ast::types::Type;

use crate::check_arena::{arena_active, is_region_promote_call, pending_promote_target, push_pending_promote};
use crate::checker::Checker;
use crate::diag::{CheckResult, Diagnostic, ErrorKind};
use crate::types_util::{is_borrow_like_type, type_desc};

/// Where a promote source lives.
enum PromoteSource {
    /// An owned root binding of arena-stack domain `usize`.
    Root(String, usize),
    /// An owned temporary produced in arena-stack domain
    /// `usize` (a nested promote's target domain counts).
    Temporary(usize),
}

impl PromoteSource {
    fn domain(&self) -> usize {
        match self {
            PromoteSource::Root(_, d) => *d,
            PromoteSource::Temporary(d) => *d,
        }
    }
}

impl Checker {
    /// The `region_promote(x)` arm of the name-special call
    /// block. The result type is the source type; the result
    /// DOMAIN is the source domain's parent (recorded for
    /// the enclosing let / return gate).
    pub fn check_region_promote_call(&mut self, call: &CallExpr) -> CheckResult<Type> {
        if call.args.len() != 1 {
            return Err(Diagnostic::new(
                ErrorKind::InvalidArgsCount,
                format!(
                    "InvalidArgsCount: `region_promote` expects 1 arg, got {}",
                    call.args.len()
                ),
            ));
        }
        let arg = &call.args[0];
        let arg_ty = self.check_expr(arg)?;
        // 101: no live arena domain, no source domain.
        if !arena_active() {
            return Err(Diagnostic::marked(
                ErrorKind::RegionPromoteNoDomain,
                "SLA-REGION-101",
                "SLA-REGION-101: region_promote outside an arena domain has no source domain; fix: move the promote inside the arena block that owns the value".to_string(),
            )
            .with_point("call-site", call.line));
        }
        // 103: the source must be an owned root of a live
        // domain or an owned temporary.
        let source = self.classify_promote_source(arg, call)?;
        // 102: the promoted type's closure must stay inside
        // the ArenaUnsafe-safe set (design §3.1: the same
        // gate as ArenaUnsafe, a different exit).
        let mut visiting: HashSet<String> = HashSet::new();
        if let Some((bad, class)) = self.type_closure_banned(&arg_ty, &mut visiting) {
            let mut diag = Diagnostic::marked(
                ErrorKind::RegionPromoteBanned,
                "SLA-REGION-102",
                format!(
                    "SLA-REGION-102: promoted type {} reaches forbidden type {bad} ({class}) in its type closure; fix: promote a value whose type closure stays inside the arena-safe set",
                    type_desc(&arg_ty)
                ),
            )
            .with_point("call-site", call.line);
            if let PromoteSource::Root(name, _) = &source {
                diag = diag.with_point("root-def", self.root_def_line(name));
            }
            return Err(diag);
        }
        // Consumption: promoting a root moves it (probe P5).
        if let PromoteSource::Root(name, _) = &source {
            if !self.type_is_copy(&arg_ty) {
                self.origin_on_move(name);
                self.region_on_move(name);
                self.consume_binding(name, "region_promote")?;
                self.set_consumed_by_call(name, "region_promote");
            }
        }
        let domain = source.domain();
        let target = if domain == 0 { None } else { Some(domain - 1) };
        push_pending_promote(target, call.line);
        Ok(arg_ty)
    }

    fn promote_borrow_source(&self, call: &CallExpr, what: &str) -> Diagnostic {
        Diagnostic::marked(
            ErrorKind::RegionPromoteBorrowSource,
            "SLA-REGION-103",
            format!(
                "SLA-REGION-103: region_promote source is {what}; fix: promote the owned root value of the enclosing arena domain instead"
            ),
        )
        .with_point("call-site", call.line)
    }

    /// Classify the promote source (103 on every non-owned
    /// shape). The argument expression is already checked.
    fn classify_promote_source(
        &mut self,
        arg: &Node,
        call: &CallExpr,
    ) -> CheckResult<PromoteSource> {
        let innermost = self.arena_stack_len() - 1;
        match arg {
            Node::Identifier(name) => {
                if let Some(ty) = self.lookup_ty(name) {
                    if is_borrow_like_type(&ty) || matches!(ty, Type::Borrow(_)) {
                        return Err(self.promote_borrow_source(call, "a borrow"));
                    }
                }
                match self.arena_root_domain(name) {
                    Some(domain) => Ok(PromoteSource::Root(name.clone(), domain)),
                    None => Err(self.promote_borrow_source(
                        call,
                        "not an owned root of a live arena domain",
                    )),
                }
            }
            Node::MoveExpr(m) => self.classify_promote_source(&m.expr, call),
            Node::CastExpr(c) => self.classify_promote_source(&c.expr, call),
            Node::TryExpr(t) => self.classify_promote_source(&t.expr, call),
            Node::BorrowExpr(_) => Err(self.promote_borrow_source(call, "a borrow")),
            Node::FieldExpr(_) | Node::IndexExpr(_) | Node::DerefExpr(_) => Err(
                self.promote_borrow_source(call, "a projection of a value, not an owned value"),
            ),
            Node::ClosureLiteral(_) => {
                Err(self.promote_borrow_source(call, "a closure, not an owned arena value"))
            }
            Node::CallExpr(inner) if is_region_promote_call(inner) => {
                // A nested promote: the source domain is the
                // inner promote's target domain.
                match pending_promote_target() {
                    Some(Some(domain)) => Ok(PromoteSource::Temporary(domain)),
                    Some(None) => Err(self.promote_borrow_source(
                        call,
                        "already in the ordinary domain",
                    )),
                    None => Ok(PromoteSource::Temporary(innermost)),
                }
            }
            // Owned temporaries: call results, literals and
            // aggregates, and value-producing expressions.
            _ => Ok(PromoteSource::Temporary(innermost)),
        }
    }
}
