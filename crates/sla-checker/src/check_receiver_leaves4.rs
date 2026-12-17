//! frozen-p1 58861 (S3 file-lines split): the iterable and
//! remove arms of the receiver-leaf cascade, split out of
//! check_receiver_leaves2.rs to keep every file under the
//! 700-line limit.

use crate::check_leaves::{type_mismatch, ud_inner, ud_name, user_ty};
use crate::check_receiver_leaves::{
    arity, btree_key_supported, iterable_elem, ud2, unwrapped, vec_like_elem,
};
use crate::checker::Checker;
use crate::diag::{CheckResult, Diagnostic, ErrorKind};
use crate::types_util::{
    array_type_of, bool_ty, box_inner_type, i32_ty, is_integer_type,
    is_numeric_type, is_string_like_type, is_string_type, prim,
    rc_inner_type, slice_element_type,
    type_desc, types_equal, u64_ty, vec_element_type, void_ty,
};
use sla_ast::exprs::CallExpr;
use sla_ast::types::{Primitive, Type};

impl Checker {
    pub(crate) fn leaf_iterable(
        &mut self,
        call: &CallExpr,
        recv_ty: &Type,
        frozen: bool,
    ) -> Option<CheckResult<Type>> {
        let name = call.func_name.as_str();
        match name {
            "iter" | "into_iter" => {
                iterable_elem(recv_ty)?;
                Some(arity(call, 1).map(|_| {
                    crate::types_util::frozen_wrap(frozen, recv_ty.clone())
                }))
            }
            // P1 iter adapters (Zig type_checker.zig :10806 /
            // :10813, LINE-FITER-TEXT-PORT): rev / skip / take
            // are stage calls on an iterator receiver; the
            // checked type stays the source collection type
            // (the codegens reduce the chain to a (start, count)
            // window over the source), so chained and held forms
            // compose with sum / count / max and with each other.
            "rev" => {
                iterable_elem(recv_ty)?;
                Some(arity(call, 1).map(|_| {
                    crate::types_util::frozen_wrap(frozen, recv_ty.clone())
                }))
            }
            "skip" | "take" => {
                iterable_elem(recv_ty)?;
                Some((|| {
                    arity(call, 2)?;
                    let count_ty = self.check_expr(&call.args[1])?;
                    if !is_integer_type(&count_ty) {
                        return Err(type_mismatch());
                    }
                    Ok(crate::types_util::frozen_wrap(
                        frozen,
                        recv_ty.clone(),
                    ))
                })())
            }
            "copied" => {
                iterable_elem(recv_ty)?;
                Some(arity(call, 1).map(|_| {
                    crate::types_util::frozen_wrap(frozen, recv_ty.clone())
                }))
            }
            "collect" => {
                let elem = iterable_elem(recv_ty)?;
                Some((|| {
                    if call.args.len() != 1 || call.generics.len() != 1 {
                        return Err(crate::check_leaves::invalid_args());
                    }
                    if !is_string_type(&call.generics[0]) {
                        return Err(type_mismatch());
                    }
                    if !matches!(elem, Type::Primitive(Primitive::U8)) {
                        return Err(type_mismatch());
                    }
                    Ok(user_ty("String", Vec::new()))
                })())
            }
            "join" => {
                let elem = iterable_elem(recv_ty)?;
                Some((|| {
                    arity(call, 2)?;
                    if !is_string_like_type(&elem) && !is_string_type(&elem) {
                        return Err(type_mismatch());
                    }
                    let sep_ty = self.check_expr(&call.args[1])?;
                    if !is_string_like_type(&sep_ty)
                        && !is_string_type(&sep_ty)
                    {
                        return Err(type_mismatch());
                    }
                    Ok(user_ty("String", Vec::new()))
                })())
            }
            "map" | "filter" | "fold" => {
                // Zig derives the element from the array shape or
                // the Vec-like shapes (slices excluded here).
                let (elem, arr_len) = match array_type_of(recv_ty) {
                    Some((e, len)) => (e, Some(len)),
                    None => (vec_like_elem(recv_ty)?, None),
                };
                // frozen-p1 58861 (S2): closure elements of a
                // frozen collection are frozen (design §3.3).
                let elem = crate::types_util::frozen_wrap(frozen, elem);
                Some(match name {
                    "map" => (|| {
                        arity(call, 2)?;
                        let (params, ret) = self
                            .check_closure_arg(&call.args[1], &[elem.clone()])?;
                        Self::closure_gate(&params, 1, Some(&elem))?;
                        Ok(match arr_len {
                            Some(len) => Type::Array(
                                sla_ast::types::ArrayType {
                                    elem: Box::new(ret),
                                    len,
                                },
                            ),
                            None => user_ty("Vec", vec![ret]),
                        })
                    })(),
                    "filter" => (|| {
                        arity(call, 2)?;
                        let (params, ret) = self
                            .check_closure_arg(&call.args[1], &[elem.clone()])?;
                        Self::closure_gate(&params, 1, Some(&elem))?;
                        if !matches!(ret, Type::Primitive(Primitive::Boolean))
                        {
                            return Err(type_mismatch());
                        }
                        Ok(crate::types_util::frozen_wrap(
                            frozen,
                            recv_ty.clone(),
                        ))
                    })(),
                    _ => (|| {
                        arity(call, 3)?;
                        let init_ty = self.check_expr(&call.args[1])?;
                        let (params, ret) = self.check_closure_arg(
                            &call.args[2],
                            &[init_ty.clone(), elem.clone()],
                        )?;
                        if params.len() != 2 {
                            return Err(crate::check_leaves::invalid_args());
                        }
                        if !types_equal(&params[0], &init_ty)
                            || !types_equal(&params[1], &elem)
                            || !types_equal(&ret, &params[0])
                        {
                            return Err(type_mismatch());
                        }
                        Ok(init_ty)
                    })(),
                })
            }
            _ => None,
        }
    }

    // -- remove pair (moved from check_receiver_leaves.rs,
    // which sits at the 700-line cap; DEF-RUST-STRKEY-V2) --
    /// DEF-RUST-STRKEY-V2: `remove` is name-keyed for Vec
    /// receivers, but map/set receivers own receiver-keyed
    /// remove arms in the std cascade (check_std_map_leaf) —
    /// which leaf2's own dispatch consults BEFORE its
    /// name-keyed arms. Mirror that order: a map/set receiver
    /// falls through (None) instead of taking the Vec arm's
    /// bare TypeMismatch ahead of every other stage. Every
    /// other receiver keeps the standing name-keyed verdict.
    pub(crate) fn leaf_remove_unless_map_set(
        &mut self,
        call: &CallExpr,
    ) -> Option<CheckResult<Type>> {
        if call.args.is_empty() {
            return Some(self.leaf_remove(call));
        }
        let recv_ty = match self.check_expr(&call.args[0]) {
            Ok(t) => t,
            Err(e) => return Some(Err(e)),
        };
        if crate::types_util::hash_map_types(&recv_ty).is_some()
            || crate::types_util::btree_map_types(&recv_ty).is_some()
            || crate::types_util::hash_set_element_type(&recv_ty).is_some()
            || crate::types_util::btree_set_element_type(&recv_ty).is_some()
        {
            return None;
        }
        Some(self.leaf_remove(call))
    }

    pub(crate) fn leaf_remove(&mut self, call: &CallExpr) -> CheckResult<Type> {
        arity(call, 2)?;
        let recv_ty = self.check_expr(&call.args[0])?;
        if let Some(d) = self.frozen_leaf_receiver_gate(call, &recv_ty) {
            return Err(d);
        }
        let elem = vec_element_type(&recv_ty).ok_or_else(type_mismatch)?;
        let index_ty = self.check_expr(&call.args[1])?;
        if !is_numeric_type(&index_ty) || matches!(elem, Type::Infer) {
            return Err(type_mismatch());
        }
        Ok(elem)
    }
}
