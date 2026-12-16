//! contract-attr 55859 (S2): predicate legality + typing for
//! `@requires` / `@ensures` (requirement §3-§5, 1A closed loop).
//! A predicate is a restricted pure proposition: integer linear
//! arithmetic, comparisons, `&&` / `!` (disjunction `||` is
//! outside 1A and rejected 003), `len(x)`, field access, and in
//! `@ensures` only `result` / `old(expr)`. Illegal forms are
//! rejected loudly at the attribute line: SLA-CONTRACT-003
//! (predicate illegal) / 004 (result/old placement), each with
//! an executable fix. 1A width rule: one integer width per
//! function's contracts; literals must be representable in it.
//! `len(x)` -> usize, `.len` -> u64 (mirroring the checker).
//! Proof obligations (001/002/005) are later stages. Functions
//! without contracts return immediately (zero cost).

use crate::checker::Checker;
use crate::diag::{CheckResult, Diagnostic, ErrorKind};
use crate::types_util::{
    array_type_of, is_integer_primitive, is_string_like_type, peel_borrow_pointer,
    slice_element_type, type_desc, vec_like_element_type,
};
use sla_ast::decls::{ContractAttr, ContractKind, FuncDecl};
use sla_ast::exprs::{BinaryExpr, BinaryOp, CallExpr, FieldExpr, Literal};
use sla_ast::node::Node;
use sla_ast::types::{Primitive, Type};

/// The type of a predicate subexpression in the 1A subset.
#[derive(Debug, Clone, PartialEq)]
enum PredTy {
    /// Integer; degree 0 = literal constant (konst folded), 1 = linear.
    Int { degree: u8, konst: Option<i128> },
    Bool,
    /// Aggregate place: only a field-access base or len(...) argument.
    Place(Type),
}

impl PredTy {
    fn desc(&self) -> &'static str {
        match self {
            PredTy::Int { .. } => "an integer",
            PredTy::Bool => "a boolean",
            PredTy::Place(_) => "an aggregate value",
        }
    }

    fn as_int(&self) -> Option<(u8, Option<i128>)> {
        match self {
            PredTy::Int { degree, konst } => Some((*degree, *konst)),
            _ => None,
        }
    }
}

fn kind_name(kind: ContractKind) -> &'static str {
    match kind {
        ContractKind::Requires => "requires",
        ContractKind::Ensures => "ensures",
    }
}

fn prim_name(p: Primitive) -> &'static str {
    match p {
        Primitive::I8 => "i8",
        Primitive::I16 => "i16",
        Primitive::I32 => "i32",
        Primitive::I64 => "i64",
        Primitive::Isize => "isize",
        Primitive::U8 => "u8",
        Primitive::U16 => "u16",
        Primitive::U32 => "u32",
        Primitive::U64 => "u64",
        Primitive::Usize => "usize",
        Primitive::Integer => "integer",
        _ => "non-integer",
    }
}

/// Representable range of an integer width (1A literal gate).
fn int_range(p: Primitive) -> (i128, i128) {
    match p {
        Primitive::I8 => (i8::MIN as i128, i8::MAX as i128),
        Primitive::I16 => (i16::MIN as i128, i16::MAX as i128),
        Primitive::I32 => (i32::MIN as i128, i32::MAX as i128),
        Primitive::U8 => (0, u8::MAX as i128),
        Primitive::U16 => (0, u16::MAX as i128),
        Primitive::U32 => (0, u32::MAX as i128),
        Primitive::U64 | Primitive::Usize => (0, u64::MAX as i128),
        _ => (i64::MIN as i128, i64::MAX as i128),
    }
}

fn node_label(node: &Node) -> &'static str {
    match node {
        Node::IfExpr(_) => "an if expression",
        Node::SwitchExpr(_) => "a switch expression",
        Node::MatchExpr(_) => "a match expression",
        Node::UnsafeExpr(_) => "an unsafe block",
        Node::AwaitExpr(_) => "an await expression",
        Node::InlineAsmExpr(_) => "inline assembly",
        Node::ClosureLiteral(_) => "a closure literal",
        Node::StructLiteral(_) => "a struct literal",
        Node::EnumLiteral(_) => "an enum literal",
        Node::TupleLiteral(_) => "a tuple literal",
        Node::ArrayLiteral(_) | Node::RepeatArrayLiteral(_) => "an array literal",
        Node::SliceExpr(_) => "a slice expression",
        Node::GenericFuncRef(_) => "a generic function reference",
        _ => "this expression form",
    }
}

/// Per-function predicate walker state: the single 1A integer
/// width (shared across the stacked, conjoined attributes) and
/// every literal constant seen, range-checked once the width
/// is known.
struct ContractCheck<'a> {
    checker: &'a Checker,
    func: &'a FuncDecl,
    width: Option<Primitive>,
    consts: Vec<(usize, i128)>,
}

impl<'a> ContractCheck<'a> {
    fn illegal(&self, attr: &ContractAttr, msg: String, hint: &str) -> Diagnostic {
        Diagnostic::marked(
            ErrorKind::ContractPredicateIllegal,
            "SLA-CONTRACT-003",
            format!(
                "SLA-CONTRACT-003: @{} predicate at line {}: {}; fix: {}",
                kind_name(attr.kind),
                attr.line,
                msg,
                hint
            ),
        )
        .with_point("contract", attr.line)
    }

    fn placement(&self, attr: &ContractAttr, msg: String, hint: &str) -> Diagnostic {
        Diagnostic::marked(
            ErrorKind::ContractResultOldMisplaced,
            "SLA-CONTRACT-004",
            format!(
                "SLA-CONTRACT-004: @{} predicate at line {}: {}; fix: {}",
                kind_name(attr.kind),
                attr.line,
                msg,
                hint
            ),
        )
        .with_point("contract", attr.line)
    }

    fn note_width(&mut self, attr: &ContractAttr, p: Primitive) -> CheckResult<()> {
        if p == Primitive::Integer {
            return Ok(());
        }
        match self.width {
            None => {
                self.width = Some(p);
                Ok(())
            }
            Some(w) if w == p => Ok(()),
            Some(w) => Err(self.illegal(
                attr,
                format!(
                    "mixed integer widths {} and {} in one function's contracts (1A is single-width)",
                    prim_name(w),
                    prim_name(p)
                ),
                "state the predicate in one integer width",
            )),
        }
    }

    /// Classify a declared type (parameter, `result`, field)
    /// as a predicate value.
    fn classify(&mut self, attr: &ContractAttr, ty: &Type) -> CheckResult<PredTy> {
        let peeled = peel_borrow_pointer(ty);
        match peeled {
            Type::Primitive(p) if is_integer_primitive(*p) => {
                self.note_width(attr, *p)?;
                Ok(PredTy::Int {
                    degree: 1,
                    konst: None,
                })
            }
            Type::Primitive(Primitive::Boolean) => Ok(PredTy::Bool),
            Type::Primitive(Primitive::F32 | Primitive::F64 | Primitive::Float) => Err(self
                .illegal(
                    attr,
                    "a float-typed value appears in the predicate (floats are excluded in phase 1)"
                        .to_string(),
                    "state the contract over integer parameters",
                )),
            Type::Primitive(Primitive::VoidType) => Err(self.illegal(
                attr,
                "a void value appears in the predicate".to_string(),
                "state the contract over the parameters and result value",
            )),
            Type::UserDefined(u) if self.func.generics.iter().any(|g| g == &u.name) => Err(self
                .illegal(
                    attr,
                    format!(
                        "parameter type `{}` is generic; generic-typed values are outside the 1A predicate subset",
                        u.name
                    ),
                    "state the contract on a concrete integer/boolean parameter",
                )),
            _ => Ok(PredTy::Place(ty.clone())),
        }
    }

    fn param_ty(&self, name: &str) -> Option<Type> {
        self.func
            .params
            .iter()
            .find(|p| p.name == name)
            .map(|p| (*p.ty).clone())
    }

    /// `result` placement gate shared by value and place uses.
    fn result_ty(&mut self, attr: &ContractAttr, in_old: bool) -> CheckResult<Type> {
        if attr.kind == ContractKind::Requires {
            return Err(self.placement(
                attr,
                "`result` appears in @requires, where no result exists yet".to_string(),
                "move the proposition to @ensures, or state it over the parameters",
            ));
        }
        if in_old {
            return Err(self.placement(
                attr,
                "`result` appears inside old(...), which snapshots entry values".to_string(),
                "use `result` directly for the exit value",
            ));
        }
        let ret = (*self.func.ret_ty).clone();
        if matches!(ret, Type::Primitive(Primitive::VoidType)) {
            return Err(self.illegal(
                attr,
                "`result` is used but the function returns void".to_string(),
                "state the contract over the parameters, or give the function a result",
            ));
        }
        Ok(ret)
    }

    /// A place: a parameter, `result`, a field chain over one,
    /// or `old(place)`. Returns the place's declared type.
    fn place(&mut self, node: &Node, attr: &ContractAttr, in_old: bool) -> CheckResult<Type> {
        match node {
            Node::Identifier(name) => {
                if name == "result" {
                    return self.result_ty(attr, in_old);
                }
                match self.param_ty(name) {
                    Some(ty) => Ok(ty),
                    None => Err(self.illegal(
                        attr,
                        format!("undeclared name `{name}` in the predicate"),
                        "only the function's parameters (and `result` in @ensures) are in scope",
                    )),
                }
            }
            Node::FieldExpr(f) => {
                let base_ty = self.place(&f.expr, attr, in_old)?;
                self.field_ty_of(attr, &base_ty, &f.field_name)
            }
            Node::CallExpr(c) if c.func_name == "old" && c.callee.is_none() => {
                self.old_gate(attr, in_old)?;
                let arg = self.single_arg(attr, c, "old")?;
                self.place(arg, attr, true)
            }
            _ => Err(self.illegal(
                attr,
                "expected a parameter, `result`, or a field chain over one".to_string(),
                "field access and len(...) apply to parameters and `result` only",
            )),
        }
    }

    fn field_ty_of(
        &mut self,
        attr: &ContractAttr,
        base_ty: &Type,
        field: &str,
    ) -> CheckResult<Type> {
        // `.len` on string-like values mirrors `check_field`
        // (u64); the len(x) call form yields usize instead.
        if field == "len" {
            let string_like = matches!(base_ty, Type::Primitive(Primitive::RawPtr))
                || matches!(peel_borrow_pointer(base_ty), Type::UserDefined(u) if u.name == "String" || u.name == "str");
            if string_like {
                return Ok(Type::Primitive(Primitive::U64));
            }
        }
        let peeled = peel_borrow_pointer(base_ty);
        match peeled {
            Type::UserDefined(u) => match self.checker.structs.get(&u.name) {
                Some(info) => {
                    let raw = info.field_ty(field).cloned().ok_or_else(|| {
                        self.illegal(
                            attr,
                            format!("struct `{}` has no field `{field}`", u.name),
                            "name a declared field of the parameter's struct type",
                        )
                    })?;
                    if info.generics.is_empty() {
                        Ok(raw)
                    } else {
                        Ok(crate::check_arena::substitute_generics(
                            &raw,
                            &info.generics,
                            &u.generics,
                        ))
                    }
                }
                None => Err(self.illegal(
                    attr,
                    format!("field access on non-struct type {}", type_desc(base_ty)),
                    "field access applies to struct-typed parameters and `result`",
                )),
            },
            _ => Err(self.illegal(
                attr,
                format!("field access on non-struct type {}", type_desc(base_ty)),
                "field access applies to struct-typed parameters and `result`",
            )),
        }
    }

    fn len_able(&self, ty: &Type) -> bool {
        let peeled = peel_borrow_pointer(ty);
        array_type_of(peeled).is_some()
            || slice_element_type(peeled).is_some()
            || vec_like_element_type(peeled).is_some()
            || is_string_like_type(peeled)
            || matches!(peeled, Type::Primitive(Primitive::RawPtr))
            || matches!(peeled, Type::UserDefined(u) if u.name == "str")
    }

    fn old_gate(&self, attr: &ContractAttr, in_old: bool) -> CheckResult<()> {
        if attr.kind == ContractKind::Requires {
            return Err(self.placement(
                attr,
                "old(...) appears in @requires, where entry values are already the parameters"
                    .to_string(),
                "use the parameter directly in @requires; old(...) belongs to @ensures",
            ));
        }
        if in_old {
            return Err(self.illegal(
                attr,
                "old(...) is nested inside old(...)".to_string(),
                "snapshot the entry value once",
            ));
        }
        Ok(())
    }

    fn single_arg<'n>(
        &self,
        attr: &ContractAttr,
        c: &'n CallExpr,
        what: &str,
    ) -> CheckResult<&'n Node> {
        if c.args.len() != 1 {
            return Err(self.illegal(
                attr,
                format!("{what}(...) takes exactly one argument, got {}", c.args.len()),
                "pass the single value the form applies to",
            ));
        }
        Ok(&c.args[0])
    }

    fn call(&mut self, c: &CallExpr, attr: &ContractAttr, in_old: bool) -> CheckResult<PredTy> {
        if c.callee.is_some() || c.associated_target.is_some() || !c.generics.is_empty() {
            return Err(self.illegal(
                attr,
                "only the plain len(...) and old(...) forms may be called in a predicate"
                    .to_string(),
                "replace the call with a proposition over the parameters",
            ));
        }
        match c.func_name.as_str() {
            "len" => {
                let arg = self.single_arg(attr, c, "len")?;
                let ty = self.place(arg, attr, in_old)?;
                if !self.len_able(&ty) {
                    return Err(self.illegal(
                        attr,
                        format!("len(...) applies to a slice, array, Vec, or string, not {}", type_desc(&ty)),
                        "take len of a sized parameter, or compare the value directly",
                    ));
                }
                self.note_width(attr, Primitive::Usize)?;
                Ok(PredTy::Int {
                    degree: 1,
                    konst: None,
                })
            }
            "old" => {
                self.old_gate(attr, in_old)?;
                let arg = self.single_arg(attr, c, "old")?;
                self.value(arg, attr, true)
            }
            other => Err(self.illegal(
                attr,
                format!("call to `{other}` in the predicate (arbitrary calls are forbidden: predicates are pure)"),
                "only len(...) and old(...) may be called; state the rest over the parameters",
            )),
        }
    }

    fn binary(&mut self, b: &BinaryExpr, attr: &ContractAttr, in_old: bool) -> CheckResult<PredTy> {
        match b.op {
            BinaryOp::LogicalOr => Err(self.illegal(
                attr,
                "disjunction `||` is outside the 1A predicate subset".to_string(),
                "1A proves conjunctions only: restate with && / stacked attributes, or wait for a later tier",
            )),
            BinaryOp::LogicalAnd => {
                let l = self.value(&b.left, attr, in_old)?;
                let r = self.value(&b.right, attr, in_old)?;
                if l == PredTy::Bool && r == PredTy::Bool {
                    Ok(PredTy::Bool)
                } else {
                    Err(self.illegal(
                        attr,
                        format!(
                            "logical operator needs boolean operands, got {} and {}",
                            l.desc(),
                            r.desc()
                        ),
                        "combine comparisons or boolean parameters with &&",
                    ))
                }
            }
            BinaryOp::Eq | BinaryOp::Ne => {
                let l = self.value(&b.left, attr, in_old)?;
                let r = self.value(&b.right, attr, in_old)?;
                if (l.as_int().is_some() && r.as_int().is_some())
                    || (l == PredTy::Bool && r == PredTy::Bool)
                {
                    Ok(PredTy::Bool)
                } else {
                    Err(self.illegal(
                        attr,
                        format!(
                            "equality needs two integers or two booleans, got {} and {}",
                            l.desc(),
                            r.desc()
                        ),
                        "compare values of the same kind",
                    ))
                }
            }
            BinaryOp::Lt | BinaryOp::Le | BinaryOp::Gt | BinaryOp::Ge => {
                let l = self.value(&b.left, attr, in_old)?;
                let r = self.value(&b.right, attr, in_old)?;
                if l.as_int().is_some() && r.as_int().is_some() {
                    Ok(PredTy::Bool)
                } else {
                    Err(self.illegal(
                        attr,
                        format!(
                            "ordering comparison needs integer operands, got {} and {}",
                            l.desc(),
                            r.desc()
                        ),
                        "compare integer parameters, fields, or len(...) values",
                    ))
                }
            }
            BinaryOp::Add | BinaryOp::Sub | BinaryOp::Mul | BinaryOp::Div | BinaryOp::Mod => {
                let l = self.value(&b.left, attr, in_old)?;
                let r = self.value(&b.right, attr, in_old)?;
                let (Some((ld, lk)), Some((rd, rk))) = (l.as_int(), r.as_int()) else {
                    return Err(self.illegal(
                        attr,
                        format!(
                            "arithmetic needs integer operands, got {} and {}",
                            l.desc(),
                            r.desc()
                        ),
                        "do arithmetic over integer parameters, fields, or len(...) values",
                    ));
                };
                let (degree, konst) = match b.op {
                    BinaryOp::Add => (ld.max(rd), fold2(lk, rk, i128::checked_add)),
                    BinaryOp::Sub => (ld.max(rd), fold2(lk, rk, i128::checked_sub)),
                    BinaryOp::Mul => {
                        if ld + rd > 1 {
                            return Err(self.illegal(
                                attr,
                                "non-linear multiplication (both factors vary with the parameters)"
                                    .to_string(),
                                "multiply by a literal constant, or restate the bound linearly",
                            ));
                        }
                        (ld + rd, fold2(lk, rk, i128::checked_mul))
                    }
                    BinaryOp::Div | BinaryOp::Mod => {
                        let Some(c) = rk else {
                            return Err(self.illegal(
                                attr,
                                "division/modulo by a non-constant divisor is outside the linear subset"
                                    .to_string(),
                                "divide by a nonzero literal constant",
                            ));
                        };
                        if c == 0 {
                            return Err(self.illegal(
                                attr,
                                "division/modulo by zero in the predicate".to_string(),
                                "use a nonzero literal divisor",
                            ));
                        }
                        let konst = match (lk, b.op) {
                            (Some(v), BinaryOp::Div) => v.checked_div(c),
                            (Some(v), _) => v.checked_rem(c),
                            _ => None,
                        };
                        (ld, konst)
                    }
                    _ => unreachable!(),
                };
                if let Some(v) = konst {
                    let idx = self.attr_index(attr);
                    self.consts.push((idx, v));
                }
                Ok(PredTy::Int { degree, konst })
            }
            BinaryOp::BitAnd
            | BinaryOp::BitOr
            | BinaryOp::BitXor
            | BinaryOp::Shl
            | BinaryOp::Shr
            | BinaryOp::Spaceship => Err(self.illegal(
                attr,
                "bitwise/shift/spaceship operators are outside the 1A predicate subset"
                    .to_string(),
                "state the bound with comparisons and linear arithmetic",
            )),
        }
    }

    fn attr_index(&self, attr: &ContractAttr) -> usize {
        self.func
            .contracts
            .iter()
            .position(|a| std::ptr::eq(a, attr))
            .unwrap_or(0)
    }

    fn field_value(
        &mut self,
        f: &FieldExpr,
        attr: &ContractAttr,
        in_old: bool,
    ) -> CheckResult<PredTy> {
        let base_ty = self.place(&f.expr, attr, in_old)?;
        let fty = self.field_ty_of(attr, &base_ty, &f.field_name)?;
        self.classify(attr, &fty)
    }

    fn value(&mut self, node: &Node, attr: &ContractAttr, in_old: bool) -> CheckResult<PredTy> {
        match node {
            Node::Literal(Literal::IntVal(v)) => {
                let idx = self.attr_index(attr);
                self.consts.push((idx, *v as i128));
                Ok(PredTy::Int {
                    degree: 0,
                    konst: Some(*v as i128),
                })
            }
            Node::Literal(Literal::BoolVal(_)) => Ok(PredTy::Bool),
            Node::Literal(Literal::FloatVal(_)) => Err(self.illegal(
                attr,
                "a float literal appears in the predicate (floats are excluded in phase 1)"
                    .to_string(),
                "state the bound with an integer literal",
            )),
            Node::Literal(Literal::StringVal(_)) => Err(self.illegal(
                attr,
                "a string literal appears in the predicate".to_string(),
                "compare lengths or integer fields instead",
            )),
            Node::Identifier(name) => {
                if name == "result" {
                    let ret = self.result_ty(attr, in_old)?;
                    return self.classify(attr, &ret);
                }
                match self.param_ty(name) {
                    Some(ty) => self.classify(attr, &ty),
                    None => Err(self.illegal(
                        attr,
                        format!("undeclared name `{name}` in the predicate"),
                        "only the function's parameters (and `result` in @ensures) are in scope",
                    )),
                }
            }
            Node::BinaryExpr(b) => self.binary(b, attr, in_old),
            Node::CallExpr(c) => self.call(c, attr, in_old),
            Node::FieldExpr(f) => self.field_value(f, attr, in_old),
            Node::CastExpr(_) => Err(self.illegal(
                attr,
                "a cast appears in the predicate (casts are outside the single-width 1A subset)"
                    .to_string(),
                "state the predicate in the parameter's own width",
            )),
            Node::IndexExpr(_) => Err(self.illegal(
                attr,
                "indexing appears in the predicate (element reads are outside the 1A subset)"
                    .to_string(),
                "state the bound over len(...) and scalar parameters",
            )),
            Node::BorrowExpr(_) | Node::MoveExpr(_) | Node::DerefExpr(_) => Err(self.illegal(
                attr,
                "a borrow/move/deref form appears in the predicate (predicates are pure values)"
                    .to_string(),
                "name the parameter directly",
            )),
            Node::TryExpr(_) | Node::AwaitExpr(_) => Err(self.illegal(
                attr,
                "a try/await form appears in the predicate (predicates cannot fail or suspend)"
                    .to_string(),
                "state a plain proposition over the parameters",
            )),
            other => Err(self.illegal(
                attr,
                format!("{} is outside the 1A predicate subset", node_label(other)),
                "state a proposition with comparisons, linear arithmetic, len(...), and field access",
            )),
        }
    }
}

fn fold2(a: Option<i128>, b: Option<i128>, f: fn(i128, i128) -> Option<i128>) -> Option<i128> {
    match (a, b) {
        (Some(x), Some(y)) => f(x, y),
        _ => None,
    }
}

impl Checker {
    /// contract-attr 55859 (S2): legality + typing gate for a
    /// function's `@requires` / `@ensures` attributes. Runs at
    /// declaration level (before the body), so an illegal
    /// predicate is rejected at its attribute line even when
    /// the body itself would check. Functions without
    /// contracts return immediately.
    pub fn check_contracts(&mut self, func: &FuncDecl) -> CheckResult<()> {
        if func.contracts.is_empty() {
            return Ok(());
        }
        let mut walk = ContractCheck {
            checker: self,
            func,
            width: None,
            consts: Vec::new(),
        };
        for attr in &func.contracts {
            if attr.is_runtime {
                return Err(walk.illegal(
                    attr,
                    "the runtime tier is 1B and not open in 1A; the attribute is rejected, never downgraded to a static contract"
                        .to_string(),
                    "drop `runtime,` to state a static contract, or wait for the 1B gate",
                ));
            }
            let ty = walk.value(&attr.predicate, attr, false)?;
            if ty != PredTy::Bool {
                return Err(walk.illegal(
                    attr,
                    format!("the predicate is {}, not a boolean proposition", ty.desc()),
                    "state a comparison or a boolean combination",
                ));
            }
        }
        // Literal representability in the single 1A width
        // (i64 when the predicate mentions no typed leaf).
        let width = walk.width.unwrap_or(Primitive::I64);
        let (lo, hi) = int_range(width);
        for (idx, v) in &walk.consts {
            if *v < lo || *v > hi {
                let attr = &func.contracts[*idx];
                return Err(walk.illegal(
                    attr,
                    format!(
                        "integer constant {v} is not representable in {} (the contracts' single width)",
                        prim_name(width)
                    ),
                    "use a literal inside the width's range",
                ));
            }
        }
        Ok(())
    }
}
