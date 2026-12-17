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

use crate::check_borrow_origin::place_root_strict;
use crate::check_field_borrow::{place_desc, place_of_expr, FieldPlace};
use crate::checker::Checker;
use crate::diag::{CheckResult, Diagnostic, ErrorKind};
use crate::types_util::{is_borrow_like_type, slice_element_type, type_desc};
use sla_ast::decls::{FuncDecl, Param, RegionClause};
use sla_ast::exprs::{CallExpr, Literal};
use sla_ast::node::Node;
use sla_ast::types::Type;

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

// ---------------------------------------------------------------------------
// region-p3 58457 (S2): definition-point source verification
// (003/006) and call-site domain tying with escape
// substitution (004), design §2.2/§2.3.
//
// Borrow-carrier table (S2 step-1, S2-CARRIER-58573.md): the
// return side reuses S1's predicate — `go_type_has_borrow`
// (check_go.rs: Borrow, Pointer recursion, Array, Tuple,
// registered struct fields, else generics — `Option<&T>`
// rides the generics arm) plus the slice surface
// (`slice_element_type`). Tieable parameters stay S1's set
// (borrow / pointer / borrow-like / slice); by-value
// aggregates stay untieable (002), no expansion.
//
// Projection tiers (design §2.2, probes R3/R4): a plain item
// `a` covers the direct borrow and index projections of the
// borrowed container (`&a[0]`); crossing a field segment or
// an explicit deref (`&b.s`, `&(*p)`) reaches data behind
// the carrier and needs the `a.*` item. A deref item covers
// both tiers (returning the carrier itself is tied to the
// pointee's domain as well).
//
// Literal-lifetime caliber (design §8, probe R6): SLA has
// no explicit static predicate; a string-literal node is
// static data, a borrow of a local String is not. A static
// source is legal only under `@region()` (design §2.2: a
// non-empty clause ties the return to its items, and static
// data is not an item).
// ---------------------------------------------------------------------------

/// One caller root a region-tied borrow depends on. `root`
/// is `None` for a temporary argument (its domain ends with
/// the full expression, so any escape route violates).
#[derive(Debug, Clone)]
pub struct RegionRootTie {
    pub root: Option<String>,
    /// Producing clause line (the contract point of 004).
    pub contract_line: u32,
    pub callee: String,
}

/// A live region-tied view binding (function-local ledger,
/// mirroring the borrow-origin views).
#[derive(Debug, Clone)]
pub struct RegionView {
    pub binding: String,
    pub roots: Vec<RegionRootTie>,
    /// Registration (binding) line — the view point for
    /// SLA-FROZEN-001 (frozen-p1 S1).
    pub line: u32,
}

/// Projection tier of a returned place (design §2.2).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum RegionTier {
    /// Direct borrow or index projection of the container.
    Plain,
    /// Field/deref crossing into data behind the carrier.
    Deref,
}

fn tier_of_place(place: &FieldPlace) -> RegionTier {
    let crosses = place.segs.iter().any(|s| {
        s == "@" || (s != "*" && !s.bytes().all(|b| b.is_ascii_digit()))
    });
    if crosses {
        RegionTier::Deref
    } else {
        RegionTier::Plain
    }
}

/// The borrow source of a return value at a definition point.
enum RegionSource {
    Static,
    Roots(Vec<(Option<String>, RegionTier)>),
    Temporary,
}

fn region_diag2(
    kind: ErrorKind,
    code: &'static str,
    clause: &RegionClause,
    exit_role: &'static str,
    exit_line: u32,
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
    .with_point(exit_role, exit_line)
}

impl Checker {
    /// Reset the function-local region-view ledger.
    pub fn region_reset(&mut self) {
        self.region_views.clear();
    }

    fn region_view_of(&self, name: &str) -> Option<&RegionView> {
        self.region_views.iter().rev().find(|v| v.binding == name)
    }

    /// The `@region` clause governing a call target, with the
    /// callee's parameter names in order. Function and
    /// imported signatures ride `region_clauses`; extern
    /// contracts ride `ExternSig.region` (an overload set
    /// ties only when every member carries identical items).
    fn region_clause_of(
        &self,
        name: &str,
    ) -> Option<(RegionClause, Vec<String>)> {
        if let Some(clause) = self.region_clauses.get(name) {
            let params = self
                .funcs
                .get(name)
                .or_else(|| self.imported_funcs.get(name))
                .map(|s| s.params.iter().map(|p| p.name.clone()).collect())
                .unwrap_or_default();
            return Some((clause.clone(), params));
        }
        if let Some(ext) = self.extern_funcs.get(name) {
            if let Some(clause) = &ext.region {
                let params =
                    ext.params.iter().map(|p| p.name.clone()).collect();
                return Some((clause.clone(), params));
            }
            return None;
        }
        if let Some(set) = self.extern_overload_sets.get(name) {
            let first = set.first()?.region.clone()?;
            let same = set.iter().all(|s| {
                s.region.as_ref().map(|c| &c.items) == Some(&first.items)
            });
            if same {
                let params = set[0]
                    .params
                    .iter()
                    .map(|p| p.name.clone())
                    .collect();
                return Some((first, params));
            }
        }
        None
    }

    /// Roots one argument expression ties a result to: a
    /// place root (expanded through a live region view), a
    /// nested call's ties, or a temporary.
    fn region_arg_roots(
        &self,
        arg: &Node,
        contract_line: u32,
        callee: &str,
    ) -> Vec<RegionRootTie> {
        match arg {
            Node::CallExpr(call) => self.region_call_roots(call),
            _ => match place_root_strict(arg) {
                Some(root) => match self.region_view_of(&root) {
                    Some(view) => view.roots.clone(),
                    None => vec![RegionRootTie {
                        root: Some(root),
                        contract_line,
                        callee: callee.to_string(),
                    }],
                },
                None => vec![RegionRootTie {
                    root: None,
                    contract_line,
                    callee: callee.to_string(),
                }],
            },
        }
    }

    /// The caller roots a call result is tied to (design
    /// §2.2 call-site tying): the intersection over contract
    /// items of the tied arguments' domains — represented as
    /// the root set, so escape from any one root's domain is
    /// an escape (multi-item shortest, probe R8). An empty
    /// clause ties to static data (no roots, never escapes).
    /// A callee without a clause keeps the pre-P3 conservative
    /// model (design §2.1): tied to every borrow argument.
    /// A `ret_borrow_origin` callee ties to its origin
    /// argument, as the origin ledger already models.
    pub fn region_call_roots(&self, call: &CallExpr) -> Vec<RegionRootTie> {
        if let Some((clause, params)) = self.region_clause_of(&call.func_name)
        {
            let mut roots = Vec::new();
            for item in &clause.items {
                if let Some(idx) = params.iter().position(|p| p == &item.param)
                {
                    if let Some(arg) = call.args.get(idx) {
                        roots.extend(self.region_arg_roots(
                            arg,
                            clause.line,
                            &call.func_name,
                        ));
                    }
                }
            }
            return roots;
        }
        let sig = self
            .funcs
            .get(&call.func_name)
            .or_else(|| self.imported_funcs.get(&call.func_name));
        if let Some(sig) = sig {
            if let Some(origin) = &sig.ret_borrow_origin {
                if let Some(idx) =
                    sig.params.iter().position(|p| &p.name == origin)
                {
                    if let Some(arg) = call.args.get(idx) {
                        return self.region_arg_roots(arg, 0, &call.func_name);
                    }
                }
                return Vec::new();
            }
            // Conservative no-clause model: every borrow
            // argument's root, but only when the result can
            // carry a borrow at all.
            if !(self.go_type_has_borrow(&sig.ret_ty, 0)
                || slice_element_type(&sig.ret_ty).is_some())
            {
                return Vec::new();
            }
            let mut roots = Vec::new();
            for (i, param) in sig.params.iter().enumerate() {
                let borrow_param = param.is_borrow
                    || matches!(param.ty, Type::Borrow(_) | Type::Pointer(_))
                    || is_borrow_like_type(&param.ty)
                    || slice_element_type(&param.ty).is_some();
                if borrow_param {
                    if let Some(arg) = call.args.get(i) {
                        roots.extend(
                            self.region_arg_roots(arg, 0, &call.func_name),
                        );
                    }
                }
            }
            return roots;
        }
        Vec::new()
    }

    /// Whether a call result carries a region tie at all
    /// (its callee declares a clause). Only tied values are
    /// subject to 004; untied borrows keep the pre-P3 gates.
    fn region_call_is_tied(&self, call: &CallExpr) -> bool {
        self.region_clause_of(&call.func_name).is_some()
    }

    /// Region ties carried by a value expression (004's
    /// input): tied calls, view bindings and places rooted
    /// at them, aggregates and branch tails containing them.
    pub fn region_value_roots(&self, value: &Node) -> Vec<RegionRootTie> {
        match value {
            Node::CallExpr(call) => {
                if self.region_call_is_tied(call) {
                    self.region_call_roots(call)
                } else {
                    Vec::new()
                }
            }
            Node::Identifier(name) => self
                .region_view_of(name)
                .map(|v| v.roots.clone())
                .unwrap_or_default(),
            Node::BorrowExpr(b) => self.region_value_roots(&b.expr),
            Node::MoveExpr(m) => self.region_value_roots(&m.expr),
            Node::CastExpr(c) => self.region_value_roots(&c.expr),
            Node::TryExpr(t) => self.region_value_roots(&t.expr),
            Node::DerefExpr(d) => self.region_value_roots(&d.expr),
            Node::FieldExpr(_) | Node::IndexExpr(_) => {
                match place_of_expr(value) {
                    Some(place) => self
                        .region_view_of(&place.root)
                        .map(|v| v.roots.clone())
                        .unwrap_or_default(),
                    None => Vec::new(),
                }
            }
            Node::StructLiteral(lit) => lit
                .fields
                .iter()
                .flat_map(|f| self.region_value_roots(&f.value))
                .collect(),
            Node::EnumLiteral(lit) => lit
                .fields
                .iter()
                .flat_map(|f| self.region_value_roots(&f.value))
                .collect(),
            Node::TupleLiteral(lit) => lit
                .elements
                .iter()
                .flat_map(|e| self.region_value_roots(e))
                .collect(),
            Node::ArrayLiteral(lit) => lit
                .elements
                .iter()
                .flat_map(|e| self.region_value_roots(e))
                .collect(),
            Node::IfExpr(i) => {
                let mut roots = Vec::new();
                if let Some(tail) = branch_tail(&i.then_block) {
                    roots.extend(self.region_value_roots(tail));
                }
                if let Some(else_block) = &i.else_block {
                    if let Some(tail) = branch_tail(else_block) {
                        roots.extend(self.region_value_roots(tail));
                    }
                }
                roots
            }
            _ => Vec::new(),
        }
    }

    fn region_register(&mut self, name: &str, roots: Vec<RegionRootTie>, line: u32) {
        if roots.is_empty() {
            return;
        }
        if let Some(slot) =
            self.region_views.iter_mut().find(|v| v.binding == name)
        {
            // Rebinding unions the ties: the domain
            // intersection only ever shrinks (conservative
            // under branch joins, mirroring the origin
            // ledger's merge caution without a merge gate).
            for r in roots {
                if !slot.roots.iter().any(|x| x.root == r.root) {
                    slot.roots.push(r);
                }
            }
            slot.line = line;
        } else {
            self.region_views.push(RegionView {
                binding: name.to_string(),
                roots,
                line,
            });
        }
    }

    /// Let-site registration (beside `origin_on_bind`).
    pub fn region_on_bind(&mut self, name: &str, value: &Node, line: u32) {
        let roots = self.region_value_roots(value);
        self.region_register(name, roots, line);
    }

    /// Assign-site registration (beside `origin_on_assign`).
    pub fn region_on_assign(&mut self, name: &str, value: &Node, line: u32) {
        let roots = self.region_value_roots(value);
        self.region_register(name, roots, line);
    }

    /// frozen-p1 58861 (S1): a live region-tied view of `root`
    /// (tie root still named, view binding still active), with
    /// its registration line — the freeze gate's region probe.
    pub fn region_live_view_of(&self, root: &str) -> Option<(String, u32)> {
        self.region_views
            .iter()
            .rev()
            .find(|v| {
                v.roots.iter().any(|t| t.root.as_deref() == Some(root))
                    && self
                        .scopes
                        .lookup(&v.binding)
                        .map(|b| b.state == crate::rules::ValueState::Active)
                        .unwrap_or(false)
            })
            .map(|v| (v.binding.clone(), v.line))
    }

    /// Moving a tied root invalidates its views (beside
    /// `origin_on_move`); the roots are dropped from the
    /// view so later escapes judge the temporary form.
    pub fn region_on_move(&mut self, root: &str) {
        for view in &mut self.region_views {
            for tie in &mut view.roots {
                if tie.root.as_deref() == Some(root) {
                    tie.root = None;
                }
            }
        }
    }

    /// The borrow source of a return value (definition
    /// point). See the carrier/literal notes above.
    fn region_source(&self, value: &Node) -> RegionSource {
        match value {
            Node::Literal(Literal::StringVal(_)) => RegionSource::Static,
            Node::BorrowExpr(b) => match &*b.expr {
                Node::Literal(Literal::StringVal(_)) => RegionSource::Static,
                inner => match place_of_expr(inner) {
                    Some(place) => {
                        // A global-scope root is static data
                        // (top-level consts live in frame 0).
                        if self.scopes.frame_of(&place.root) == Some(0) {
                            RegionSource::Static
                        } else {
                            RegionSource::Roots(vec![(
                                Some(place.root.clone()),
                                tier_of_place(&place),
                            )])
                        }
                    }
                    None => RegionSource::Temporary,
                },
            },
            Node::Identifier(name) => {
                if let Some(view) = self.region_view_of(name) {
                    return RegionSource::Roots(
                        view.roots
                            .iter()
                            .map(|r| (r.root.clone(), RegionTier::Plain))
                            .collect(),
                    );
                }
                if let Some(owner) = self.origin_owner_of(name) {
                    return RegionSource::Roots(vec![(
                        Some(owner),
                        RegionTier::Plain,
                    )]);
                }
                match self.borrow_place_of_value(value) {
                    Some(place) => RegionSource::Roots(vec![(
                        Some(place.root.clone()),
                        tier_of_place(&place),
                    )]),
                    None => RegionSource::Roots(vec![(
                        Some(name.clone()),
                        RegionTier::Plain,
                    )]),
                }
            }
            Node::FieldExpr(_) | Node::IndexExpr(_) | Node::DerefExpr(_) => {
                match place_of_expr(value) {
                    Some(place) => {
                        if let Some(view) = self.region_view_of(&place.root) {
                            return RegionSource::Roots(
                                view.roots
                                    .iter()
                                    .map(|r| (r.root.clone(), RegionTier::Plain))
                                    .collect(),
                            );
                        }
                        RegionSource::Roots(vec![(
                            Some(place.root.clone()),
                            tier_of_place(&place),
                        )])
                    }
                    None => RegionSource::Temporary,
                }
            }
            Node::MoveExpr(m) => self.region_source(&m.expr),
            Node::CastExpr(c) => self.region_source(&c.expr),
            Node::TryExpr(t) => self.region_source(&t.expr),
            Node::CallExpr(call) => {
                if let Some((clause, _)) =
                    self.region_clause_of(&call.func_name)
                {
                    if clause.items.is_empty() {
                        return RegionSource::Static;
                    }
                }
                let roots = self.region_call_roots(call);
                if roots.is_empty() {
                    // No tie resolved: an unannotated borrow
                    // return cannot prove its source.
                    RegionSource::Temporary
                } else {
                    RegionSource::Roots(
                        roots
                            .into_iter()
                            .map(|r| (r.root, RegionTier::Plain))
                            .collect(),
                    )
                }
            }
            Node::StructLiteral(lit) => {
                self.region_source_of_parts(
                    lit.fields.iter().map(|f| f.value.as_ref()).collect(),
                )
            }
            Node::EnumLiteral(lit) => {
                self.region_source_of_parts(
                    lit.fields.iter().map(|f| f.value.as_ref()).collect(),
                )
            }
            Node::TupleLiteral(lit) => {
                self.region_source_of_parts(lit.elements.iter().collect())
            }
            Node::ArrayLiteral(lit) => {
                self.region_source_of_parts(lit.elements.iter().collect())
            }
            Node::IfExpr(i) => {
                let mut parts: Vec<&Node> = Vec::new();
                if let Some(tail) = branch_tail(&i.then_block) {
                    parts.push(tail);
                }
                match &i.else_block {
                    Some(else_block) => {
                        if let Some(tail) = branch_tail(else_block) {
                            parts.push(tail);
                        }
                    }
                    None => return RegionSource::Temporary,
                }
                if parts.is_empty() {
                    return RegionSource::Temporary;
                }
                self.region_source_of_parts(parts)
            }
            _ => RegionSource::Temporary,
        }
    }

    fn region_source_of_parts(&self, parts: Vec<&Node>) -> RegionSource {
        let mut roots: Vec<(Option<String>, RegionTier)> = Vec::new();
        let mut all_static = true;
        for part in parts {
            match self.region_source(part) {
                RegionSource::Static => {}
                RegionSource::Temporary => {
                    all_static = false;
                    roots.push((None, RegionTier::Plain));
                }
                RegionSource::Roots(rs) => {
                    all_static = false;
                    roots.extend(rs);
                }
            }
        }
        if all_static {
            RegionSource::Static
        } else {
            RegionSource::Roots(roots)
        }
    }

    /// Definition-point gate (003/006): every return of a
    /// `@region` function must draw its borrow from the
    /// clause's items (or from static data under the empty
    /// clause). Runs on the return path beside the origin
    /// gate; clause-less functions return immediately.
    pub fn region_check_return(
        &self,
        func: &FuncDecl,
        value: Option<&Node>,
        val_ty: &Type,
        exit_line: u32,
    ) -> CheckResult<()> {
        let Some(clause) = &func.region else {
            return Ok(());
        };
        let Some(v) = value else { return Ok(()) };
        let carries = self.go_type_has_borrow(val_ty, 0)
            || slice_element_type(val_ty).is_some();
        if !carries {
            return Ok(());
        }
        let empty = clause.items.is_empty();
        let violation = |why: String, hint: &str| -> Diagnostic {
            if empty {
                region_diag2(
                    ErrorKind::RegionStaticTie,
                    "SLA-REGION-006",
                    clause,
                    "exit",
                    exit_line,
                    format!(
                        "`{}` declares @region() (static only) but {why}",
                        func.name
                    ),
                    hint,
                )
            } else {
                region_diag2(
                    ErrorKind::RegionReturnTie,
                    "SLA-REGION-003",
                    clause,
                    "exit",
                    exit_line,
                    format!("`{}` {why}", func.name),
                    hint,
                )
            }
        };
        match self.region_source(v) {
            RegionSource::Static => {
                if empty {
                    Ok(())
                } else {
                    Err(violation(
                        "returns a static borrow, which no @region item ties"
                            .to_string(),
                        "declare @region() for a static-only return, or return a borrow tied to an item",
                    ))
                }
            }
            RegionSource::Temporary => Err(violation(
                "returns a borrow of a temporary value".to_string(),
                "bind the value to a tied parameter's data, or return a clone",
            )),
            RegionSource::Roots(roots) => {
                for (root, tier) in &roots {
                    let Some(root) = root else {
                        return Err(violation(
                            "returns a borrow tied to a temporary argument"
                                .to_string(),
                            "pass a binding for the tied parameter, or return a clone",
                        ));
                    };
                    let Some(param) =
                        func.params.iter().find(|p| &p.name == root)
                    else {
                        if self.scopes.frame_of(root) == Some(0)
                            || self.scopes.lookup(root).is_none()
                        {
                            // A global-scope root: static data.
                            if empty {
                                continue;
                            }
                            return Err(violation(
                                format!(
                                    "returns a borrow of global `{root}`, which no @region item ties"
                                ),
                                "declare @region() for a static-only return, or return a borrow tied to an item",
                            ));
                        }
                        return Err(violation(
                            format!(
                                "returns a borrow tied to local `{root}`, which is not a @region item"
                            ),
                            "add the parameter it borrows from to @region(...), or return a clone",
                        ));
                    };
                    let plain_item = clause
                        .items
                        .iter()
                        .any(|i| &i.param == root && !i.deref);
                    let deref_item = clause
                        .items
                        .iter()
                        .any(|i| &i.param == root && i.deref);
                    if deref_item {
                        continue;
                    }
                    if plain_item {
                        if *tier == RegionTier::Deref {
                            return Err(violation(
                                format!(
                                    "returns data behind parameter `{root}` ({}), but @region ties only `{root}` itself",
                                    place_desc(&FieldPlace {
                                        root: root.clone(),
                                        segs: Vec::new(),
                                    })
                                ),
                                "tie the pointee data instead: write the item as `name.*`",
                            ));
                        }
                        continue;
                    }
                    let _ = param;
                    return Err(violation(
                        format!(
                            "returns a borrow tied to parameter `{root}`, which @region does not list"
                        ),
                        "add the parameter to @region(...), or return a clone",
                    ));
                }
                Ok(())
            }
        }
    }

    /// Whether `root` names a parameter of the current
    /// function (caller-owned domain: returns and stores
    /// into locals stay inside it).
    fn region_root_is_param(&self, root: &str) -> bool {
        self.current_func
            .as_ref()
            .map(|f| f.params.iter().any(|p| p.name == root))
            .unwrap_or(false)
    }

    fn region_escape_diag(
        &self,
        tie: &RegionRootTie,
        escape_role: &'static str,
        escape_line: u32,
        why: String,
    ) -> Diagnostic {
        Diagnostic::marked(
            ErrorKind::RegionCallEscape,
            "SLA-REGION-004",
            format!(
                "SLA-REGION-004: result of `{}` is tied by its @region clause at line {} but {why}; fix: keep the result inside its tied domain, or clone it out",
                tie.callee, tie.contract_line
            ),
        )
        .with_point("contract", tie.contract_line)
        .with_point(escape_role, escape_line)
    }

    /// Call-site escape gate (004), return route: a tied
    /// result returned from this function escapes when any
    /// tied root's domain ends at or before this exit —
    /// an arena root, a function-local binding, or a
    /// temporary. Parameter roots are caller-owned and
    /// pass (the definition-point gate judges their tie
    /// items when this function declares a clause).
    pub fn region_check_escape_return(
        &self,
        value: Option<&Node>,
        exit_line: u32,
    ) -> CheckResult<()> {
        let Some(v) = value else { return Ok(()) };
        for tie in self.region_value_roots(v) {
            match &tie.root {
                None => {
                    return Err(self.region_escape_diag(
                        &tie,
                        "exit",
                        exit_line,
                        "it is tied to a temporary argument and is returned"
                            .to_string(),
                    ));
                }
                Some(root) => {
                    if self.arena_root_domain(root).is_some() {
                        return Err(self.region_escape_diag(
                            &tie,
                            "exit",
                            exit_line,
                            format!(
                                "it is tied to arena root `{root}` and is returned out of its domain"
                            ),
                        ));
                    }
                    if !self.region_root_is_param(root)
                        && self.scopes.frame_of(root).map(|f| f != 0).unwrap_or(false)
                    {
                        return Err(self.region_escape_diag(
                            &tie,
                            "exit",
                            exit_line,
                            format!(
                                "it is tied to local `{root}` and is returned past its lifetime"
                            ),
                        ));
                    }
                }
            }
        }
        Ok(())
    }

    /// Call-site escape gate (004), store route: assigning a
    /// tied result into a place whose domain outlives a tied
    /// root's domain. Mirrors `arena_check_assign`: the
    /// target place's root domain is compared with each tied
    /// root's (arena domain first, then scope frame).
    pub fn region_check_escape_assign(
        &self,
        target: &Node,
        value: &Node,
    ) -> CheckResult<()> {
        let roots = self.region_value_roots(value);
        if roots.is_empty() {
            return Ok(());
        }
        let Some(place) = place_of_expr(target) else {
            return Ok(());
        };
        let target_domain = self.arena_root_domain(&place.root);
        let target_frame = self.scopes.frame_of(&place.root);
        for tie in &roots {
            match &tie.root {
                None => {
                    return Err(self.region_escape_diag(
                        tie,
                        "call-site",
                        0,
                        format!(
                            "it is tied to a temporary argument and is stored into `{}`",
                            place.root
                        ),
                    ));
                }
                Some(root) => {
                    if let Some(domain) = self.arena_root_domain(root) {
                        if target_domain != Some(domain) {
                            return Err(self.region_escape_diag(
                                tie,
                                "call-site",
                                0,
                                format!(
                                    "it is tied to arena root `{root}` and is stored into outer-domain place `{}`",
                                    place.root
                                ),
                            ));
                        }
                        continue;
                    }
                    if self.region_root_is_param(root) {
                        continue;
                    }
                    if let (Some(root_frame), Some(t_frame)) =
                        (self.scopes.frame_of(root), target_frame)
                    {
                        if t_frame < root_frame {
                            return Err(self.region_escape_diag(
                                tie,
                                "call-site",
                                0,
                                format!(
                                    "it is tied to local `{root}` and is stored into outer place `{}`",
                                    place.root
                                ),
                            ));
                        }
                    }
                }
            }
        }
        Ok(())
    }

    /// Call-site escape gate (004), goroutine/channel route:
    /// substituting the tied domain into the existing
    /// ArenaGoroutine rules — a tied result crossing to a
    /// goroutine or channel escapes when a tied root lives
    /// in an arena domain (or is a temporary). Called from
    /// `arena_check_call`'s go/send arms.
    pub fn region_check_escape_crossing(
        &self,
        value: &Node,
        call_line: u32,
        route: &str,
    ) -> CheckResult<()> {
        for tie in self.region_value_roots(value) {
            match &tie.root {
                None => {
                    return Err(self.region_escape_diag(
                        &tie,
                        "call-site",
                        call_line,
                        format!(
                            "it is tied to a temporary argument and crosses {route}"
                        ),
                    ));
                }
                Some(root) => {
                    if self.arena_root_domain(root).is_some() {
                        return Err(self.region_escape_diag(
                            &tie,
                            "call-site",
                            call_line,
                            format!(
                                "it is tied to arena root `{root}` and crosses {route}"
                            ),
                        ));
                    }
                }
            }
        }
        Ok(())
    }
}

/// The tail expression of a block (its last statement when
/// it is an expression statement).
fn branch_tail(block: &[Node]) -> Option<&Node> {
    match block.last() {
        Some(Node::ExprStmt(inner)) => Some(inner),
        _ => None,
    }
}
