//! region-p3 58457 (S1): `@region(...)` clause legality
//! (design §2.1/§2.3). The clause ties a function's returned
//! borrow to named parameters; this gate judges the clause
//! itself at declaration level, before the body:
//!
//! - SLA-REGION-001: `@region` on a function whose return
//!   carries no borrow (the clause is meaningless there);
//! - SLA-REGION-002: an item names an undeclared parameter,
//!   or a by-value parameter (a value cannot anchor a
//!   borrow's domain);
//! - SLA-REGION-005: an item references a parameter past the
//!   first 15, repeats a tie, or writes `name.*` on a
//!   parameter that is not a pointer/borrow carrier.
//!
//! Definition-point source verification (003/006) and
//! call-site escape substitution (004) are S2. Functions
//! without a clause return immediately (zero cost, zero
//! tightening — design §2.1 cand-only=0 basis).

use crate::checker::Checker;
use crate::diag::{CheckResult, Diagnostic, ErrorKind};
use crate::types_util::{is_borrow_like_type, slice_element_type, type_desc};
use sla_ast::decls::{FuncDecl, Param, RegionClause};

/// Design §2.1: only the first 15 parameters may be tied
/// (Gig's cap, aligned with the `ExternSig` parameter order).
/// A parameter at index >= 15 is SLA-REGION-005.
const REGION_PARAM_LIMIT: usize = 15;

/// A parameter that can anchor a returned borrow: written as
/// a borrow (`&name: T`), or typed as a borrow surface
/// (`&T`, `*T`, `[T]` slice, raw pointer). A by-value
/// parameter — including a by-value aggregate — cannot be
/// tied (002); widening to borrow-carrying aggregates is an
/// S2 question, not silently assumed here.
fn param_is_tieable(param: &Param) -> bool {
    param.is_borrow
        || matches!(&*param.ty, sla_ast::types::Type::Pointer(_))
        || is_borrow_like_type(&param.ty)
        || slice_element_type(&param.ty).is_some()
}

/// A parameter `name.*` may dereference through: the same
/// carrier set as tieable in S1 (a borrow, pointer, slice,
/// or raw pointer whose pointee data the tie can follow).
fn param_is_carrier(param: &Param) -> bool {
    param_is_tieable(param)
}

fn region_diag(
    kind: ErrorKind,
    code: &'static str,
    clause: &RegionClause,
    msg: String,
    hint: &str,
) -> Diagnostic {
    Diagnostic::marked(
        kind,
        code,
        format!(
            "{code}: @region clause at line {}: {}; fix: {}",
            clause.line, msg, hint
        ),
    )
    .with_point("contract", clause.line)
}

impl Checker {
    /// region-p3 58457 (S1): declaration-level legality gate
    /// for a function's `@region(...)` clause (001/002/005).
    /// Runs beside `check_contracts`, before the body, so an
    /// illegal clause is rejected at its attribute line even
    /// when the body itself would check. Functions without a
    /// clause return immediately.
    pub fn check_region_clause(&mut self, func: &FuncDecl) -> CheckResult<()> {
        let Some(clause) = &func.region else {
            return Ok(());
        };
        // 001: the clause constrains a returned borrow; a
        // return carrying no borrow makes it meaningless.
        // Borrow-carrying reuses check_go's predicate (the
        // design's same-source implementation) plus the slice
        // surface, which the go predicate sees as a plain
        // generic carrier.
        let ret_carries_borrow = self.go_type_has_borrow(&func.ret_ty, 0)
            || slice_element_type(&func.ret_ty).is_some();
        if !ret_carries_borrow {
            return Err(region_diag(
                ErrorKind::RegionNonBorrowReturn,
                "SLA-REGION-001",
                clause,
                format!(
                    "`{}` returns {}, which carries no borrow for @region to tie",
                    func.name,
                    type_desc(&func.ret_ty)
                ),
                "drop @region, or return a borrow tied to a parameter",
            ));
        }
        let mut seen: Vec<(&str, bool)> = Vec::new();
        for item in &clause.items {
            let Some((idx, param)) = func
                .params
                .iter()
                .enumerate()
                .find(|(_, p)| p.name == item.param)
            else {
                return Err(region_diag(
                    ErrorKind::RegionItemUntieable,
                    "SLA-REGION-002",
                    clause,
                    format!(
                        "item `{}` names no parameter of `{}`",
                        item.param, func.name
                    ),
                    "name a parameter of this function",
                ));
            };
            if idx >= REGION_PARAM_LIMIT {
                return Err(region_diag(
                    ErrorKind::RegionClauseMalformed,
                    "SLA-REGION-005",
                    clause,
                    format!(
                        "item `{}` references parameter {} of `{}`, past the first {}",
                        item.param,
                        idx + 1,
                        func.name,
                        REGION_PARAM_LIMIT
                    ),
                    "only the first 15 parameters can be tied; reorder parameters or drop the item",
                ));
            }
            if seen.contains(&(item.param.as_str(), item.deref)) {
                return Err(region_diag(
                    ErrorKind::RegionClauseMalformed,
                    "SLA-REGION-005",
                    clause,
                    format!(
                        "item `{}{}` repeats a tie already in the clause",
                        item.param,
                        if item.deref { ".*" } else { "" }
                    ),
                    "list each parameter tie once",
                ));
            }
            seen.push((item.param.as_str(), item.deref));
            if item.deref && !param_is_carrier(param) {
                return Err(region_diag(
                    ErrorKind::RegionClauseMalformed,
                    "SLA-REGION-005",
                    clause,
                    format!(
                        "item `{}.*` dereferences `{}`, which is not a pointer/borrow carrier",
                        item.param, item.param
                    ),
                    "use the plain tie for a borrow parameter, or take the parameter as a pointer/borrow carrier",
                ));
            }
            if !param_is_tieable(param) {
                return Err(region_diag(
                    ErrorKind::RegionItemUntieable,
                    "SLA-REGION-002",
                    clause,
                    format!(
                        "item `{}` ties to by-value parameter `{}` ({}), which cannot anchor a borrow",
                        item.param,
                        item.param,
                        type_desc(&param.ty)
                    ),
                    "take the parameter by borrow (&T or [T]) or drop it from @region",
                ));
            }
        }
        Ok(())
    }
}
