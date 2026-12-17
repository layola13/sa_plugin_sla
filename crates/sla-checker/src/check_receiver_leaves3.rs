//! frozen-p1 58861 (S3 file-lines split): the closure-argument
//! gate and push/insert argument consumption helpers of the
//! receiver-leaf cascade, split out of check_receiver_leaves.rs
//! to keep every file under the 700-line limit.

use crate::check_leaves::{
    invalid_args, is_copy_value, type_mismatch, ud_inner, ud_name, user_ty,
};
use crate::checker::Checker;
use crate::diag::{CheckResult, Diagnostic, ErrorKind};
use crate::rules::ValueState;
use crate::types_util::{
    array_type_of, bool_ty, box_inner_type, i32_ty, is_borrow_like_type,
    is_numeric_type, node_key_of, option_inner_type, peel_borrow_pointer,
    prim, result_err_type, result_ok_type, root_identifier_deep,
    slice_element_type, type_desc, type_tag_name, types_equal,
    vec_element_type, void_ty,
};
use sla_ast::exprs::CallExpr;
use sla_ast::node::Node;
use sla_ast::types::{ClosureType, Primitive, Type};

impl Checker {
    /// Zig `checkClosureLiteralWithContext` posture: a closure
    /// literal's `infer` parameters take the context types;
    /// annotated parameters keep their annotation. A non-literal
    /// argument must simply type as a closure.
    pub(crate) fn check_closure_arg(
        &mut self,
        arg: &Node,
        context: &[Type],
    ) -> CheckResult<(Vec<Type>, Type)> {
        if let Node::ClosureLiteral(c) = arg {
            self.scopes.push_frame();
            let mut params: Vec<Type> = Vec::new();
            let mut define_err: Option<Diagnostic> = None;
            for (i, p) in c.params.iter().enumerate() {
                let ty = if matches!(*p.ty, Type::Infer) {
                    context.get(i).cloned().unwrap_or(Type::Infer)
                } else {
                    (*p.ty).clone()
                };
                params.push(ty.clone());
                if define_err.is_none() {
                    if let Err(e) = self.define_symbol_with_state(
                        &p.name,
                        ty,
                        true,
                        ValueState::Active,
                        None,
                    ) {
                        define_err = Some(e);
                    }
                }
            }
            let body_result = match define_err {
                Some(e) => Err(e),
                None => self.check_expr(&c.body),
            };
            self.scopes.pop_frame();
            let ret = body_result?;
            self.expr_types.insert(
                node_key_of(arg),
                Type::Closure(ClosureType {
                    params: params.clone(),
                    ret: Box::new(ret.clone()),
                }),
            );
            return Ok((params, ret));
        }
        match self.check_expr(arg)? {
            Type::Closure(cl) => Ok((cl.params, (*cl.ret).clone())),
            _ => Err(type_mismatch()),
        }
    }

    /// After a closure-typed argument is established: parameter
    /// count and (optionally) first-parameter type gates, in
    /// Zig's order (closure-ness, count, type).
    pub(crate) fn closure_gate(
        params: &[Type],
        want_len: usize,
        want_first: Option<&Type>,
    ) -> CheckResult<()> {
        if params.len() != want_len {
            return Err(invalid_args());
        }
        if let Some(want) = want_first {
            if !types_equal(want, &params[0]) {
                return Err(type_mismatch());
            }
        }
        Ok(())
    }

    // -- consumption / concretization -------------------------------

    /// The push / push_back consumption discipline (Zig venue
    /// push arm): a copy-like element stays live (with the
    /// UncloneableCopy loud rejection); a non-copy, non-borrow
    /// element binding moves into the container.
    pub(crate) fn consume_push_style_arg(
        &mut self,
        recv_arg: &Node,
        arg: &Node,
        arg_ty: &Type,
        context: &str,
    ) -> CheckResult<()> {
        let Node::Identifier(arg_name) = arg else {
            return Ok(());
        };
        if matches!(arg_ty, Type::Infer) {
            return Ok(());
        }
        let copy_like =
            is_copy_value(self, arg_ty) || self.is_shallow_copy_call_arg(arg_ty, 0);
        if copy_like {
            if let Some(bad) = self.uncloneable_type_name(arg_ty, 0) {
                return Err(Diagnostic::marked(
                    ErrorKind::UncloneableCopy,
                    "UncloneableCopy",
                    format!(
                        "UncloneableCopy: element of type `{}` pushed here must be copied because the source stays live, but its closure contains {bad}, which has no clone - move an owned value into the container instead, or keep the {bad} outside the copied value",
                        type_desc(arg_ty)
                    ),
                ));
            }
            return Ok(());
        }
        if is_borrow_like_type(arg_ty) {
            return Ok(());
        }
        if let Some(recv_name) = root_identifier_deep(recv_arg) {
            if recv_name == arg_name {
                return Ok(());
            }
        }
        let eligible = matches!(
            self.scopes.lookup(arg_name),
            Some(b) if !b.is_const
                && b.state == ValueState::Active
                && b.borrow_source.is_none()
        );
        if eligible {
            self.consume_binding(arg_name, context)?;
        }
        Ok(())
    }

    /// Zig `consumeInsertArgIfMoved`: insert stores the argument
    /// handle as-is, so owned arguments transfer; copy leaves,
    /// borrow-likes, slice views and Chan handles stay live, as
    /// does a container inserted into itself.
    pub(crate) fn consume_insert_arg(
        &mut self,
        recv_arg: &Node,
        arg: &Node,
        arg_ty: &Type,
    ) -> CheckResult<()> {
        let Node::Identifier(arg_name) = arg else {
            return Ok(());
        };
        if matches!(arg_ty, Type::Infer) {
            return Ok(());
        }
        let copy_leaf = match arg_ty {
            Type::Primitive(p) => {
                !matches!(p, Primitive::RawPtr | Primitive::VoidType)
            }
            Type::FnPtr(_) => true,
            _ => false,
        };
        if copy_leaf || is_borrow_like_type(arg_ty) {
            return Ok(());
        }
        if slice_element_type(arg_ty).is_some()
            || ud_name(arg_ty) == Some("Chan")
        {
            return Ok(());
        }
        if let Some(recv_name) = root_identifier_deep(recv_arg) {
            if recv_name == arg_name {
                return Ok(());
            }
        }
        let eligible = matches!(
            self.scopes.lookup(arg_name),
            Some(b) if !b.is_const
                && b.state == ValueState::Active
                && b.borrow_source.is_none()
        );
        if eligible {
            self.consume_binding(arg_name, "insert argument")?;
        }
        Ok(())
    }

    /// Infer concretization: a receiver binding declared with an
    /// `infer` element type takes the concrete container type
    /// from the first inserting call (Zig writes both the symbol
    /// and the receiver node's recorded type).
    pub(crate) fn concretize_receiver(&mut self, recv_arg: &Node, concrete: Type) {
        if let Some(name) = root_identifier_deep(recv_arg) {
            let name = name.to_string();
            if let Some(b) = self.scopes.lookup_mut(&name) {
                b.ty = concrete.clone();
                self.expr_types.insert(node_key_of(recv_arg), concrete);
            }
        }
    }

    /// Zig `uncloneableTypeName`: the first map/set carrier in a
    /// type's closure (they have no clone), walking Vec/GrowVec/
    /// Box/Array/Tuple and user-defined fields, depth-capped.
    pub(crate) fn uncloneable_type_name(
        &self,
        ty: &Type,
        depth: usize,
    ) -> Option<&'static str> {
        if depth > 8 {
            return None;
        }
        match ud_name(ty) {
            Some("HashMap") => return Some("HashMap"),
            Some("HashSet") => return Some("HashSet"),
            Some("BTreeMap") => return Some("BTreeMap"),
            Some("BTreeSet") => return Some("BTreeSet"),
            _ => {}
        }
        if let Some(e) = vec_element_type(ty) {
            return self.uncloneable_type_name(&e, depth + 1);
        }
        if let Some(e) = ud_inner(ty, "GrowVec") {
            return self.uncloneable_type_name(&e, depth + 1);
        }
        if let Some(e) = box_inner_type(ty) {
            return self.uncloneable_type_name(&e, depth + 1);
        }
        match ty {
            Type::Array(a) => self.uncloneable_type_name(&a.elem, depth + 1),
            Type::Tuple(t) => {
                for e in &t.elems {
                    if let Some(b) = self.uncloneable_type_name(e, depth + 1) {
                        return Some(b);
                    }
                }
                None
            }
            Type::UserDefined(u) => {
                if let Some(variants) = self.enum_variants.get(&u.name) {
                    for v in variants {
                        for (_, fty) in &v.fields {
                            if let Some(b) =
                                self.uncloneable_type_name(fty, depth + 1)
                            {
                                return Some(b);
                            }
                        }
                    }
                    return None;
                }
                let (_, info) = self.struct_decl_for_type(ty)?;
                for (_, fty) in &info.fields {
                    if let Some(b) = self.uncloneable_type_name(fty, depth + 1) {
                        return Some(b);
                    }
                }
                None
            }
            _ => None,
        }
    }
}
