//! Receiver-shape std leaf cascade (R-1 port): the segment of
//! the Zig checker's `call_expr` arm keyed on args[0]'s peeled
//! type (venue tree 753fd682, type_checker.zig:9512-10390) —
//! Option / Result / Atomic / Cell / sync / File / Metadata /
//! channel-handle leaves, the Rc/Arc clone + count leaves, the
//! DEF-deep-copy `.clone()` surface, `as_ptr`, the container
//! leaves (VecDeque / Array / String / Slice / maps / sets),
//! the name-keyed push / pop / remove arms, and the iterable
//! arms (iter / copied / collect / join / map / filter / fold).
//! Before this port none of it existed in the Rust checker, so
//! ordinary fn bodies calling `v.push(x)`, `m.insert(k, v)`,
//! `r.unwrap_or(d)`, `a.fetch_add(1, ord)` all fell to
//! "Undefined call" (census class R-1). The second half of the
//! segment set lives in check_receiver_leaves2.rs.
//!
//! Placement: check_call.rs runs this stage immediately before
//! the receiver-inferred machinery (check_method.rs), which
//! remains the fallback. In Zig the cascade sits before the
//! extern / macro stages; the stage-order divergence is the
//! standing D-C19 family and is registered in checker.md.
//!
//! Registered residuals (checker.md): the iterable arms fire
//! only on iterable receiver shapes (a non-iterable receiver
//! reports the bottom "Undefined call" instead of Zig's
//! TypeMismatch; Zig's inherent method_match precedes those
//! arms, so user methods named map/filter/... resolve
//! identically); push/pop/remove keep Zig's hard-error
//! posture; the arena move-arg route is not modeled (no arena
//! tables in this checker); `consume_insert_arg` uses the push
//! guard set; the struct `.clone()` arm omits Zig's final
//! shallow-copy gate (the UncloneableClone walk IS ported);
//! `__slice_view` is not part of this port.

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

pub(crate) fn ud2(ty: &Type, name: &str) -> Option<(Type, Type)> {
    match peel_borrow_pointer(ty) {
        Type::UserDefined(u) if u.name == name && u.generics.len() == 2 => {
            Some((u.generics[0].clone(), u.generics[1].clone()))
        }
        _ => None,
    }
}

pub(crate) fn vec_like_elem(ty: &Type) -> Option<Type> {
    vec_element_type(ty).or_else(|| ud_inner(ty, "GrowVec"))
}

pub(crate) fn iterable_elem(ty: &Type) -> Option<Type> {
    if let Some((elem, _)) = array_type_of(ty) {
        return Some(elem);
    }
    slice_element_type(ty).or_else(|| vec_like_elem(ty))
}

fn is_ordering(ty: &Type) -> bool {
    ud_name(ty) == Some("Ordering")
}

pub(crate) fn unwrapped(ty: &Type) -> Type {
    peel_borrow_pointer(ty).clone()
}

pub(crate) fn arity(call: &CallExpr, n: usize) -> CheckResult<()> {
    if call.args.len() != n {
        return Err(invalid_args());
    }
    Ok(())
}

/// Zig `btreeSetKeySupported`: only raw-pointer primitives and
/// slices are supported B-tree keys on this surface.
pub(crate) fn btree_key_supported(ty: &Type) -> bool {
    matches!(ty, Type::Primitive(Primitive::RawPtr))
        || slice_element_type(ty).is_some()
}

impl Checker {
    /// The cascade entry. `Some(..)` is a final verdict;
    /// `None` falls through to receiver-inferred resolution.
    pub fn check_receiver_leaf_call(
        &mut self,
        call: &CallExpr,
    ) -> Option<CheckResult<Type>> {
        let name = call.func_name.as_str();
        // Name-keyed container arms first: in Zig they fire on
        // the name alone, ahead of inherent resolution.
        match name {
            "push" => return Some(self.leaf_push(call)),
            "pop" => return Some(self.leaf_pop(call)),
            "remove" => {
                if let Some(r) = self.leaf_remove_unless_map_set(call) {
                    return Some(r);
                }
            }
            _ => {}
        }
        if call.args.is_empty() {
            return None;
        }
        let recv_ty_raw = match self.check_expr(&call.args[0]) {
            Ok(t) => t,
            Err(e) => return Some(Err(e)),
        };
        // frozen-p1 58861 (S1/S2): read-only receiver matching
        // peels the frozen wrapper; the S2 gate below rejects
        // mutating leaf claims on a frozen receiver
        // (SLA-FROZEN-002) and segments propagate Frozen into
        // projection results.
        let frozen = crate::types_util::type_is_frozen_head(&recv_ty_raw);
        let recv_ty = crate::types_util::peel_frozen(&recv_ty_raw);
        let segments: [fn(&mut Checker, &CallExpr, &Type, bool) -> Option<CheckResult<Type>>; 16] = [
            Self::seg_option,
            Self::seg_result,
            Self::seg_atomic_i32,
            Self::seg_atomic_usize,
            Self::seg_cell,
            Self::seg_refcell,
            Self::seg_mutex,
            Self::seg_rwlock,
            Self::seg_file_meta,
            Self::seg_handle_chan,
            Self::seg_clone_counts_asptr,
            Self::seg_atomic_ptr,
            Self::seg_vecdeque,
            Self::seg_array,
            Self::seg_string_slice_ptr,
            Self::seg_maps_sets,
        ];
        for seg in segments {
            if let Some(r) = seg(self, call, &recv_ty, frozen) {
                if let Some(d) =
                    self.frozen_leaf_receiver_gate(call, &recv_ty_raw)
                {
                    return Some(Err(d));
                }
                return Some(r);
            }
        }
        let r = self.leaf_iterable(call, &recv_ty, frozen);
        if r.is_some() {
            if let Some(d) = self.frozen_leaf_receiver_gate(call, &recv_ty_raw)
            {
                return Some(Err(d));
            }
        }
        r
    }

    // -- closure arguments with context ----------------------------

}

// -- name-keyed container arms --------------------------------------

impl Checker {
    fn leaf_push(&mut self, call: &CallExpr) -> CheckResult<Type> {
        arity(call, 2)?;
        let recv_ty = self.check_expr(&call.args[0])?;
        if let Some(d) = self.frozen_leaf_receiver_gate(call, &recv_ty) {
            return Err(d);
        }
        let elem = vec_like_elem(&recv_ty).ok_or_else(type_mismatch)?;
        let arg_ty = self.check_expr(&call.args[1])?;
        if !types_equal(&elem, &arg_ty) {
            return Err(type_mismatch());
        }
        self.consume_push_style_arg(
            &call.args[0],
            &call.args[1],
            &arg_ty,
            "push element argument",
        )?;
        // frozen-p1 58861 (S1): the container now holds the
        // element's borrow places (audit gap G2).
        if let Some(root) =
            crate::check_field_borrow::place_root_name(&call.args[0])
        {
            let root = root.to_string();
            self.register_borrow_holders(&root, &call.args[1], call.line, true);
        }
        if matches!(elem, Type::Infer) {
            let concrete = if ud_inner(&recv_ty, "GrowVec").is_some() {
                user_ty("GrowVec", vec![arg_ty])
            } else {
                user_ty("Vec", vec![arg_ty])
            };
            self.concretize_receiver(&call.args[0], concrete);
        }
        Ok(void_ty())
    }

    fn leaf_pop(&mut self, call: &CallExpr) -> CheckResult<Type> {
        arity(call, 1)?;
        let recv_ty = self.check_expr(&call.args[0])?;
        if let Some(d) = self.frozen_leaf_receiver_gate(call, &recv_ty) {
            return Err(d);
        }
        let elem = vec_element_type(&recv_ty).ok_or_else(type_mismatch)?;
        if matches!(elem, Type::Infer) {
            return Err(type_mismatch());
        }
        Ok(user_ty("Option", vec![elem]))
    }


    // -- receiver-shape segments (Zig order) -------------------------

    fn seg_option(
        &mut self,
        call: &CallExpr,
        recv_ty: &Type,
        frozen: bool,
    ) -> Option<CheckResult<Type>> {
        let inner = option_inner_type(recv_ty)?;
        let name = call.func_name.as_str();
        Some(match name {
            "is_some" | "is_none" | "is_ok" | "is_err" => {
                arity(call, 1).map(|_| bool_ty())
            }
            "copied" => (|| {
                arity(call, 1)?;
                match &inner {
                    Type::Borrow(b) => {
                        Ok(user_ty(
                            "Option",
                            vec![crate::types_util::frozen_wrap(
                                frozen,
                                (**b).clone(),
                            )],
                        ))
                    }
                    _ => Err(type_mismatch()),
                }
            })(),
            "map" => (|| {
                arity(call, 2)?;
                let inner = crate::types_util::frozen_wrap(frozen, inner.clone());
                let (params, ret) =
                    self.check_closure_arg(&call.args[1], &[inner.clone()])?;
                Self::closure_gate(&params, 1, Some(&inner))?;
                Ok(user_ty("Option", vec![ret]))
            })(),
            "and_then" => (|| {
                arity(call, 2)?;
                let inner = crate::types_util::frozen_wrap(frozen, inner.clone());
                let (params, ret) =
                    self.check_closure_arg(&call.args[1], &[inner.clone()])?;
                Self::closure_gate(&params, 1, Some(&inner))?;
                if option_inner_type(&ret).is_none() {
                    return Err(type_mismatch());
                }
                Ok(ret)
            })(),
            "unwrap" => arity(call, 1)
                .map(|_| crate::types_util::frozen_wrap(frozen, inner.clone())),
            "unwrap_or" => (|| {
                arity(call, 2)?;
                let default_ty = self.check_expr(&call.args[1])?;
                // frozen-p1 58861 (S2): the result aliases the
                // frozen payload or the default; a non-copy
                // default must itself be frozen for the result
                // to stay frozen.
                let default_base = crate::types_util::peel_frozen(&default_ty);
                if !types_equal(&inner, &default_base) {
                    return Err(type_mismatch());
                }
                if frozen && !self.type_is_copy(&inner) {
                    if !crate::types_util::type_is_frozen_head(&default_ty) {
                        return Err(type_mismatch());
                    }
                    return Ok(crate::types_util::frozen_wrap(
                        frozen,
                        inner.clone(),
                    ));
                }
                Ok(inner.clone())
            })(),
            "unwrap_or_else" => (|| {
                arity(call, 2)?;
                let (params, ret) = self.check_closure_arg(&call.args[1], &[])?;
                Self::closure_gate(&params, 0, None)?;
                let ret_base = crate::types_util::peel_frozen(&ret);
                if !types_equal(&inner, &ret_base) {
                    return Err(type_mismatch());
                }
                if frozen && !self.type_is_copy(&inner) {
                    if !crate::types_util::type_is_frozen_head(&ret) {
                        return Err(type_mismatch());
                    }
                    return Ok(crate::types_util::frozen_wrap(
                        frozen,
                        inner.clone(),
                    ));
                }
                Ok(inner.clone())
            })(),
            "unwrap_or_default" => arity(call, 1)
                .map(|_| crate::types_util::frozen_wrap(frozen, inner.clone())),
            _ => return None,
        })
    }

    fn seg_result(
        &mut self,
        call: &CallExpr,
        recv_ty: &Type,
        frozen: bool,
    ) -> Option<CheckResult<Type>> {
        let ok = result_ok_type(recv_ty)?;
        let name = call.func_name.as_str();
        Some(match name {
            "is_ok" | "is_err" => arity(call, 1).map(|_| bool_ty()),
            "map" => (|| {
                arity(call, 2)?;
                let err = result_err_type(recv_ty).ok_or_else(type_mismatch)?;
                let ok = crate::types_util::frozen_wrap(frozen, ok.clone());
                let (params, ret) =
                    self.check_closure_arg(&call.args[1], &[ok.clone()])?;
                Self::closure_gate(&params, 1, Some(&ok))?;
                Ok(user_ty("Result", vec![ret, err]))
            })(),
            "unwrap" => arity(call, 1)
                .map(|_| crate::types_util::frozen_wrap(frozen, ok.clone())),
            "unwrap_or" => (|| {
                arity(call, 2)?;
                let default_ty = self.check_expr(&call.args[1])?;
                let default_base = crate::types_util::peel_frozen(&default_ty);
                if !types_equal(&ok, &default_base) {
                    return Err(type_mismatch());
                }
                if frozen && !self.type_is_copy(&ok) {
                    if !crate::types_util::type_is_frozen_head(&default_ty) {
                        return Err(type_mismatch());
                    }
                    return Ok(crate::types_util::frozen_wrap(frozen, ok.clone()));
                }
                Ok(ok.clone())
            })(),
            _ => return None,
        })
    }

    fn seg_atomic_i32(
        &mut self,
        call: &CallExpr,
        recv_ty: &Type,
        _frozen: bool,
    ) -> Option<CheckResult<Type>> {
        if ud_name(recv_ty) != Some("AtomicI32") {
            return None;
        }
        self.leaf_atomic(call, i32_ty(), true)
    }

    fn seg_atomic_usize(
        &mut self,
        call: &CallExpr,
        recv_ty: &Type,
        _frozen: bool,
    ) -> Option<CheckResult<Type>> {
        if ud_name(recv_ty) != Some("AtomicUsize") {
            return None;
        }
        self.leaf_atomic(call, prim(Primitive::Usize), false)
    }

    pub(crate) fn check_ordering_arg(
        &mut self,
        call: &CallExpr,
        idx: usize,
    ) -> CheckResult<()> {
        let o_ty = self.check_expr(&call.args[idx])?;
        if !is_ordering(&o_ty) {
            return Err(type_mismatch());
        }
        Ok(())
    }

    fn leaf_atomic(
        &mut self,
        call: &CallExpr,
        int_ty: Type,
        with_exchange: bool,
    ) -> Option<CheckResult<Type>> {
        let name = call.func_name.as_str();
        Some(match name {
            "load" => (|| {
                arity(call, 2)?;
                self.check_ordering_arg(call, 1)?;
                Ok(int_ty)
            })(),
            "store" => (|| {
                arity(call, 3)?;
                let v_ty = self.check_expr(&call.args[1])?;
                if !is_numeric_type(&v_ty) {
                    return Err(type_mismatch());
                }
                self.check_ordering_arg(call, 2)?;
                Ok(void_ty())
            })(),
            "fetch_add" => (|| {
                arity(call, 3)?;
                let v_ty = self.check_expr(&call.args[1])?;
                if !is_numeric_type(&v_ty) {
                    return Err(type_mismatch());
                }
                self.check_ordering_arg(call, 2)?;
                Ok(int_ty)
            })(),
            "compare_exchange" if with_exchange => (|| {
                arity(call, 5)?;
                for idx in [1usize, 2] {
                    let t = self.check_expr(&call.args[idx])?;
                    if !is_numeric_type(&t) {
                        return Err(type_mismatch());
                    }
                }
                self.check_ordering_arg(call, 3)?;
                self.check_ordering_arg(call, 4)?;
                Ok(user_ty("Result", vec![i32_ty(), i32_ty()]))
            })(),
            _ => return None,
        })
    }

    fn seg_cell(
        &mut self,
        call: &CallExpr,
        recv_ty: &Type,
        _frozen: bool,
    ) -> Option<CheckResult<Type>> {
        let inner = ud_inner(recv_ty, "Cell")?;
        Some(match call.func_name.as_str() {
            "get" => arity(call, 1).map(|_| inner.clone()),
            "set" => (|| {
                arity(call, 2)?;
                let value_ty = self.check_expr(&call.args[1])?;
                if !types_equal(&inner, &value_ty) {
                    return Err(Diagnostic::new(
                        ErrorKind::TypeMismatch,
                        format!(
                            "Cell::set type mismatch: cell tag={}, value tag={}",
                            type_tag_name(&inner),
                            type_tag_name(&value_ty)
                        ),
                    ));
                }
                Ok(void_ty())
            })(),
            _ => return None,
        })
    }

    fn seg_refcell(
        &mut self,
        call: &CallExpr,
        recv_ty: &Type,
        frozen: bool,
    ) -> Option<CheckResult<Type>> {
        let inner = ud_inner(recv_ty, "RefCell")?;
        match call.func_name.as_str() {
            "borrow" | "borrow_mut" => Some(
                arity(call, 1).map(|_| {
                    Type::Borrow(Box::new(crate::types_util::frozen_wrap(
                        frozen, inner,
                    )))
                }),
            ),
            _ => None,
        }
    }

    fn seg_mutex(
        &mut self,
        call: &CallExpr,
        recv_ty: &Type,
        _frozen: bool,
    ) -> Option<CheckResult<Type>> {
        let inner = ud_inner(recv_ty, "Mutex")?;
        match call.func_name.as_str() {
            "lock" => Some(
                arity(call, 1).map(|_| {
                    user_ty(
                        "Result",
                        vec![user_ty("MutexGuard", vec![inner]), i32_ty()],
                    )
                }),
            ),
            _ => None,
        }
    }

    fn seg_rwlock(
        &mut self,
        call: &CallExpr,
        recv_ty: &Type,
        _frozen: bool,
    ) -> Option<CheckResult<Type>> {
        let inner = ud_inner(recv_ty, "RwLock")?;
        let guard = match call.func_name.as_str() {
            "read" => "RwLockReadGuard",
            "write" => "RwLockWriteGuard",
            _ => return None,
        };
        Some(
            arity(call, 1).map(|_| {
                user_ty("Result", vec![user_ty(guard, vec![inner]), i32_ty()])
            }),
        )
    }
}
