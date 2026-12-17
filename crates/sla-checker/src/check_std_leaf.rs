//! Std receiver-shape leaf cascade — the receiver-keyed arms
//! of the Zig call arm (type_checker.zig, venue :9512-10350)
//! plus its name-keyed container arms (`push` / `pop` /
//! `remove` / iterator combinators, venue :10161-10460).
//!
//! Until this port (phase-6 census root class R-2/R-1), the Rust
//! checker had NO arm for these: `v.push(x)`, `m.insert(k, v)`,
//! `opt.unwrap()` and kin all fell through to
//! `Undefined call: <name>` in whichever function bodies the
//! frontend actually parsed. The cascade is wired as the LAST
//! stage of `check_receiver_call` (after inherent / trait / dyn
//! / `using` resolution misses), so it can only turn previously
//! undefined calls into typed ones; user-defined methods keep
//! precedence, exactly the fallback character the arms have in
//! Zig (they fire on std-shaped receivers).
//!
//! Deliberately NOT in this batch (registered in
//! docs/divergences/checker.md): the `UncloneableClone` /
//! `UncloneableCopy` closure diagnostics on the clone/push
//! arms, `checkArenaMoveArg` escape validation, and the
//! enum-payload Copy exemption inside insert-argument
//! consumption (the checker's enum table carries variant names
//! only, so payload Copy-ness cannot be evaluated here). The
//! shallow-copy half of the push discipline
//! (`type_is_shallow_copy_call_arg_value`) IS ported, in
//! check_std_ctor.rs.

use crate::check_std_ctor::{option_ty, result_ty, user_ty};
use crate::checker::{make_borrow_type, Checker};
use crate::diag::{CheckResult, Diagnostic, ErrorKind};
use crate::rules::ValueState;
use crate::types_util::{
    arc_inner_type, array_type_of, atomic_ptr_inner_type, bool_ty,
    box_inner_type, cell_inner_type, grow_vec_element_type, i32_ty,
    i64_ty, is_file_type, is_metadata_type, is_numeric_type,
    is_ordering_type, is_string_like_type, is_string_type,
    join_handle_inner_type, mutex_inner_type, node_key_of,
    option_inner_type, peel_borrow_pointer, receiver_inner_type,
    ref_cell_inner_type, result_err_type, result_ok_type, rc_inner_type,
    rw_lock_inner_type, sender_inner_type, slice_element_type,
    type_desc, types_equal, u64_ty, vec_element_type, void_ty,
};
use sla_ast::exprs::CallExpr;
use sla_ast::node::Node;
use sla_ast::types::{Primitive, Type};

fn arity(name: &str, want: usize, got: usize) -> Diagnostic {
    Diagnostic::new(
        ErrorKind::InvalidArgsCount,
        format!("InvalidArgsCount: `{name}` expects {want} arguments, got {got}"),
    )
}

pub(crate) fn mismatch(msg: String) -> Diagnostic {
    Diagnostic::new(ErrorKind::TypeMismatch, msg)
}

/// Zig `btreeSetKeySupported`: only raw pointers and slices are
/// supported BTree keys in this snapshot.
fn btree_key_supported(ty: &Type) -> bool {
    if matches!(ty, Type::Primitive(Primitive::RawPtr)) {
        return true;
    }
    slice_element_type(ty).is_some()
}

impl Checker {

    /// The std receiver leaf cascade. `recv_ty` is the already
    /// checked type of `call.args[0]`. Returns `None` when no
    /// leaf matches, leaving the caller's fallback to fire.
    pub fn check_std_receiver_leaf(
        &mut self,
        call: &CallExpr,
        recv_ty: &Type,
        // frozen-p1 58861 (S2): receiver was frozen-headed
        // (projection results stay frozen).
        frozen: bool,
    ) -> Option<CheckResult<Type>> {
        let name = call.func_name.as_str();
        let argc = call.args.len();
        let recv = &call.args[0];

        // -- Option<T> ------------------------------------------
        if let Some(inner) = option_inner_type(recv_ty) {
            match name {
                "is_some" | "is_none" => {
                    return Some((|| {
                        if argc != 1 {
                            return Err(arity(name, 1, argc));
                        }
                        Ok(bool_ty())
                    })());
                }
                "copied" => {
                    return Some((|| {
                        if argc != 1 {
                            return Err(arity(name, 1, argc));
                        }
                        match inner {
                            Type::Borrow(b) => Ok(option_ty(
                                crate::types_util::frozen_wrap(
                                    frozen,
                                    (*b).clone(),
                                ),
                            )),
                            other => Err(mismatch(format!(
                                "TypeMismatch: copied expects an Option of a borrow, actual Option<{}>",
                                type_desc(&other)
                            ))),
                        }
                    })());
                }
                "map" => {
                    return Some((|| {
                        if argc != 2 {
                            return Err(arity(name, 2, argc));
                        }
                        let (params, ret) = self.check_std_closure_arg(&call.args[1])?;
                        if params.len() != 1 {
                            return Err(arity(name, 1, params.len()));
                        }
                        if !types_equal(
                            &params[0],
                            &crate::types_util::frozen_wrap(
                                frozen,
                                inner.clone(),
                            ),
                        ) && !types_equal(&params[0], &inner)
                        {
                            return Err(mismatch(format!(
                                "TypeMismatch: Option::map closure parameter expects {}, actual {}",
                                type_desc(&inner),
                                type_desc(&params[0])
                            )));
                        }
                        Ok(option_ty(ret))
                    })());
                }
                "and_then" => {
                    return Some((|| {
                        if argc != 2 {
                            return Err(arity(name, 2, argc));
                        }
                        let (params, ret) = self.check_std_closure_arg(&call.args[1])?;
                        if params.len() != 1 {
                            return Err(arity(name, 1, params.len()));
                        }
                        if !types_equal(
                            &params[0],
                            &crate::types_util::frozen_wrap(
                                frozen,
                                inner.clone(),
                            ),
                        ) && !types_equal(&params[0], &inner)
                        {
                            return Err(mismatch(format!(
                                "TypeMismatch: Option::and_then closure parameter expects {}, actual {}",
                                type_desc(&inner),
                                type_desc(&params[0])
                            )));
                        }
                        if option_inner_type(&ret).is_none() {
                            return Err(mismatch(format!(
                                "TypeMismatch: Option::and_then closure must return an Option, actual {}",
                                type_desc(&ret)
                            )));
                        }
                        Ok(ret)
                    })());
                }
                "unwrap" | "unwrap_or_default" => {
                    return Some((|| {
                        if argc != 1 {
                            return Err(arity(name, 1, argc));
                        }
                        Ok(crate::types_util::frozen_wrap(frozen, inner))
                    })());
                }
                "unwrap_or" => {
                    return Some((|| {
                        if argc != 2 {
                            return Err(arity(name, 2, argc));
                        }
                        let default_ty = self.check_expr(&call.args[1])?;
                        let default_base =
                            crate::types_util::peel_frozen(&default_ty);
                        if !types_equal(&inner, &default_base) {
                            return Err(mismatch(format!(
                                "TypeMismatch: unwrap_or default expects {}, actual {}",
                                type_desc(&inner),
                                type_desc(&default_ty)
                            )));
                        }
                        if frozen && !self.type_is_copy(&inner) {
                            if !crate::types_util::type_is_frozen_head(
                                &default_ty,
                            ) {
                                return Err(mismatch(format!(
                                    "TypeMismatch: unwrap_or default expects {}, actual {}",
                                    type_desc(&inner),
                                    type_desc(&default_ty)
                                )));
                            }
                            return Ok(crate::types_util::frozen_wrap(
                                frozen, inner,
                            ));
                        }
                        Ok(inner)
                    })());
                }
                "unwrap_or_else" => {
                    return Some((|| {
                        if argc != 2 {
                            return Err(arity(name, 2, argc));
                        }
                        let (params, ret) = self.check_std_closure_arg(&call.args[1])?;
                        if !params.is_empty() {
                            return Err(arity(name, 0, params.len()));
                        }
                        let ret_base = crate::types_util::peel_frozen(&ret);
                        if !types_equal(&inner, &ret_base) {
                            return Err(mismatch(format!(
                                "TypeMismatch: unwrap_or_else closure returns {}, expected {}",
                                type_desc(&ret),
                                type_desc(&inner)
                            )));
                        }
                        if frozen && !self.type_is_copy(&inner) {
                            if !crate::types_util::type_is_frozen_head(&ret) {
                                return Err(mismatch(format!(
                                    "TypeMismatch: unwrap_or_else closure returns {}, expected {}",
                                    type_desc(&ret),
                                    type_desc(&inner)
                                )));
                            }
                            return Ok(crate::types_util::frozen_wrap(
                                frozen, inner,
                            ));
                        }
                        Ok(inner)
                    })());
                }
                _ => {}
            }
        }

        // -- Result<T, E> ----------------------------------------
        if let Some(ok) = result_ok_type(recv_ty) {
            match name {
                "is_ok" | "is_err" => {
                    return Some((|| {
                        if argc != 1 {
                            return Err(arity(name, 1, argc));
                        }
                        Ok(bool_ty())
                    })());
                }
                "map" => {
                    return Some((|| {
                        if argc != 2 {
                            return Err(arity(name, 2, argc));
                        }
                        let err = result_err_type(recv_ty).ok_or_else(|| {
                            mismatch("TypeMismatch: Result has no error type".into())
                        })?;
                        let (params, ret) = self.check_std_closure_arg(&call.args[1])?;
                        if params.len() != 1 {
                            return Err(arity(name, 1, params.len()));
                        }
                        if !types_equal(
                            &params[0],
                            &crate::types_util::frozen_wrap(frozen, ok.clone()),
                        ) && !types_equal(&params[0], &ok)
                        {
                            return Err(mismatch(format!(
                                "TypeMismatch: Result::map closure parameter expects {}, actual {}",
                                type_desc(&ok),
                                type_desc(&params[0])
                            )));
                        }
                        Ok(result_ty(ret, err))
                    })());
                }
                "unwrap" => {
                    return Some((|| {
                        if argc != 1 {
                            return Err(arity(name, 1, argc));
                        }
                        Ok(crate::types_util::frozen_wrap(frozen, ok))
                    })());
                }
                "unwrap_or" => {
                    return Some((|| {
                        if argc != 2 {
                            return Err(arity(name, 2, argc));
                        }
                        let default_ty = self.check_expr(&call.args[1])?;
                        let default_base =
                            crate::types_util::peel_frozen(&default_ty);
                        if !types_equal(&ok, &default_base) {
                            return Err(mismatch(format!(
                                "TypeMismatch: unwrap_or default expects {}, actual {}",
                                type_desc(&ok),
                                type_desc(&default_ty)
                            )));
                        }
                        if frozen && !self.type_is_copy(&ok) {
                            if !crate::types_util::type_is_frozen_head(
                                &default_ty,
                            ) {
                                return Err(mismatch(format!(
                                    "TypeMismatch: unwrap_or default expects {}, actual {}",
                                    type_desc(&ok),
                                    type_desc(&default_ty)
                                )));
                            }
                            return Ok(crate::types_util::frozen_wrap(
                                frozen, ok,
                            ));
                        }
                        Ok(ok)
                    })());
                }
                _ => {}
            }
        }

        // -- Cell / RefCell / Mutex / RwLock ----------------------
        if let Some(inner) = cell_inner_type(recv_ty) {
            match name {
                "get" => {
                    return Some((|| {
                        if argc != 1 {
                            return Err(arity(name, 1, argc));
                        }
                        Ok(inner)
                    })());
                }
                "set" => {
                    return Some((|| {
                        if argc != 2 {
                            return Err(arity(name, 2, argc));
                        }
                        let value_ty = self.check_expr(&call.args[1])?;
                        if !types_equal(&inner, &value_ty) {
                            return Err(mismatch(format!(
                                "Cell::set type mismatch: cell tag={}, value tag={}",
                                type_desc(&inner),
                                type_desc(&value_ty)
                            )));
                        }
                        Ok(void_ty())
                    })());
                }
                _ => {}
            }
        }
        if let Some(inner) = ref_cell_inner_type(recv_ty) {
            if name == "borrow" || name == "borrow_mut" {
                return Some((|| {
                    if argc != 1 {
                        return Err(arity(name, 1, argc));
                    }
                    Ok(make_borrow_type(&crate::types_util::frozen_wrap(
                        frozen,
                        inner.clone(),
                    )))
                })());
            }
        }
        if let Some(inner) = mutex_inner_type(recv_ty) {
            if name == "lock" {
                return Some((|| {
                    if argc != 1 {
                        return Err(arity(name, 1, argc));
                    }
                    Ok(result_ty(user_ty("MutexGuard", vec![inner]), i32_ty()))
                })());
            }
        }
        if let Some(inner) = rw_lock_inner_type(recv_ty) {
            match name {
                "read" => {
                    return Some((|| {
                        if argc != 1 {
                            return Err(arity(name, 1, argc));
                        }
                        Ok(result_ty(
                            user_ty("RwLockReadGuard", vec![inner]),
                            i32_ty(),
                        ))
                    })());
                }
                "write" => {
                    return Some((|| {
                        if argc != 1 {
                            return Err(arity(name, 1, argc));
                        }
                        Ok(result_ty(
                            user_ty("RwLockWriteGuard", vec![inner]),
                            i32_ty(),
                        ))
                    })());
                }
                _ => {}
            }
        }

        // -- File / Metadata ---------------------------------------
        if is_file_type(recv_ty) && name == "as_raw_fd" {
            return Some((|| {
                if argc != 1 {
                    return Err(arity(name, 1, argc));
                }
                Ok(i32_ty())
            })());
        }
        if is_metadata_type(recv_ty) {
            match name {
                "is_file" | "is_dir" | "is_symlink" => {
                    return Some((|| {
                        if argc != 1 {
                            return Err(arity(name, 1, argc));
                        }
                        Ok(bool_ty())
                    })());
                }
                "modified_ms" | "created_ms" => {
                    return Some((|| {
                        if argc != 1 {
                            return Err(arity(name, 1, argc));
                        }
                        Ok(i64_ty())
                    })());
                }
                _ => {}
            }
        }
        if name == "metadata" && is_string_like_type(recv_ty) {
            return Some((|| {
                if argc != 1 {
                    return Err(arity(name, 1, argc));
                }
                Ok(result_ty(user_ty("Metadata", vec![]), i32_ty()))
            })());
        }

        // -- JoinHandle / Sender / Receiver ------------------------
        if let Some(inner) = join_handle_inner_type(recv_ty) {
            if name == "join" {
                return Some((|| {
                    if argc != 1 {
                        return Err(arity(name, 1, argc));
                    }
                    Ok(result_ty(inner, i32_ty()))
                })());
            }
        }
        if let Some(inner) = sender_inner_type(recv_ty) {
            match name {
                "clone" => {
                    return Some((|| {
                        if argc != 1 {
                            return Err(arity(name, 1, argc));
                        }
                        Ok(recv_ty.clone())
                    })());
                }
                "send" => {
                    return Some((|| {
                        if argc != 2 {
                            return Err(arity(name, 2, argc));
                        }
                        let value_ty = self.check_expr(&call.args[1])?;
                        if !types_equal(&inner, &value_ty) {
                            return Err(mismatch(format!(
                                "TypeMismatch: send expects {}, actual {}",
                                type_desc(&inner),
                                type_desc(&value_ty)
                            )));
                        }
                        Ok(result_ty(void_ty(), i32_ty()))
                    })());
                }
                _ => {}
            }
        }
        if let Some(inner) = receiver_inner_type(recv_ty) {
            if name == "recv" {
                return Some((|| {
                    if argc != 1 {
                        return Err(arity(name, 1, argc));
                    }
                    Ok(result_ty(inner, i32_ty()))
                })());
            }
        }

        // -- clone (Rc / Arc / String / Vec / GrowVec / struct) ----
        // A user-defined `clone` method already won in
        // check_receiver_call, matching Zig's method-first gate.
        if name == "clone" {
            let is_clone_shape = rc_inner_type(recv_ty).is_some()
                || arc_inner_type(recv_ty).is_some()
                || is_string_type(recv_ty)
                || vec_element_type(recv_ty).is_some()
                || grow_vec_element_type(recv_ty).is_some()
                || self.struct_decl_for_type(recv_ty).is_some();
            if is_clone_shape {
                return Some((|| {
                    if argc != 1 {
                        return Err(arity(name, 1, argc));
                    }
                    Ok((*peel_borrow_pointer(recv_ty)).clone())
                })());
            }
        }

        // -- Rc / Arc reference counts ------------------------------
        if (rc_inner_type(recv_ty).is_some() || arc_inner_type(recv_ty).is_some())
            && (name == "strong_count" || name == "weak_count")
        {
            return Some((|| {
                if argc != 1 {
                    return Err(arity(name, 1, argc));
                }
                Ok(u64_ty())
            })());
        }

        // -- as_ptr / AtomicPtr::load / pointer add ------------------
        if name == "as_ptr" {
            let ptr_to = box_inner_type(recv_ty)
                .or_else(|| rc_inner_type(recv_ty))
                .or_else(|| arc_inner_type(recv_ty))
                .or_else(|| array_type_of(recv_ty).map(|(elem, _)| elem))
                .or_else(|| {
                    if is_string_like_type(recv_ty) {
                        Some(Type::Primitive(Primitive::U8))
                    } else {
                        None
                    }
                })
                .or_else(|| slice_element_type(recv_ty));
            if let Some(inner) = ptr_to {
                return Some((|| {
                    if argc != 1 {
                        return Err(arity(name, 1, argc));
                    }
                    Ok(Type::Pointer(Box::new(inner)))
                })());
            }
        }
        if let Some(inner) = atomic_ptr_inner_type(recv_ty) {
            if name == "load" {
                return Some((|| {
                    if argc != 2 {
                        return Err(arity(name, 2, argc));
                    }
                    let ordering_ty = self.check_expr(&call.args[1])?;
                    if !is_ordering_type(&ordering_ty) {
                        return Err(mismatch(
                            "TypeMismatch: AtomicPtr load expects an Ordering".into(),
                        ));
                    }
                    Ok(Type::Pointer(Box::new(inner)))
                })());
            }
        }
        if matches!(recv_ty, Type::Pointer(_)) && (name == "add" || name == "sub") {
            return Some((|| {
                if argc != 2 {
                    return Err(arity(name, 2, argc));
                }
                let index_ty = self.check_expr(&call.args[1])?;
                if !crate::types_util::is_integer_type(&index_ty) {
                    return Err(mismatch(format!(
                        "TypeMismatch: pointer {name} expects an integer index"
                    )));
                }
                Ok(recv_ty.clone())
            })());
        }
        if let Some((elem, _)) = array_type_of(recv_ty) {
            if name == "fill" {
                return Some((|| {
                    if argc != 2 {
                        return Err(arity(name, 2, argc));
                    }
                    let value_ty = self.check_expr(&call.args[1])?;
                    if !types_equal(&elem, &value_ty) {
                        return Err(mismatch(format!(
                            "TypeMismatch: fill expects {}, actual {}",
                            type_desc(&elem),
                            type_desc(&value_ty)
                        )));
                    }
                    Ok(void_ty())
                })());
            }
        }

        None
    }
}
