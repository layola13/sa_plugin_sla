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

// S3 file-lines split: the S2 write gates, receiver-write scan
// and leaf tables live in check_freeze2.rs / check_freeze3.rs;
// the original paths stay valid through these re-exports.
pub use crate::check_freeze2::{
    leaf_method_is_mutating, leaf_method_is_readonly, param_write_facts, MethodWriteFacts,
    RootedCall,
};
pub use crate::check_freeze3::node_stmt_line;
