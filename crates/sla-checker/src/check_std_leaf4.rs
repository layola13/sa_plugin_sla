//! frozen-p1 58861 (S3 file-lines split): the receiver-binding
//! refinement and push/insert argument consumption helpers,
//! split out of check_std_leaf.rs to keep every file under
//! the 700-line limit.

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
use crate::check_std_leaf::mismatch;

impl Checker {
    /// Refine a receiver binding whose shape was `Infer` to the
    /// concrete container type (Zig: `sym.ty = concrete_ty` plus
    /// the `expr_types` rewrite of the receiver node).
    pub(crate) fn refine_receiver_binding(&mut self, recv: &Node, ty: &Type) {
        if let Node::Identifier(name) = recv {
            if let Some(b) = self.scopes.lookup_mut(name) {
                b.ty = ty.clone();
            }
            self.expr_types.insert(node_key_of(recv), ty.clone());
        }
    }

    /// Zig `consumeInsertArgIfMoved` (type_checker.zig:5031),
    /// minus the arena-move validation and the enum-payload Copy
    /// exemption (see the file header). Consumes a moved
    /// identifier argument of a map/set insert.
    pub(crate) fn consume_std_insert_arg(
        &mut self,
        recv: &Node,
        arg: &Node,
        arg_ty: &Type,
    ) -> CheckResult<()> {
        let Node::Identifier(name) = arg else {
            return Ok(());
        };
        if matches!(arg_ty, Type::Infer) {
            return Ok(());
        }
        // Zig's transfer fact (insertArgTransfersOwnership over
        // typeIsCopyValueLeaf): only scalar copy leaves, pointers
        // and borrow-like handles stay live — insert has NO copy
        // materialization, so even Copy-derive structs transfer.
        let copy_leaf = match arg_ty {
            Type::Primitive(p) => {
                !matches!(p, Primitive::RawPtr | Primitive::VoidType)
            }
            Type::FnPtr(_) => true,
            _ => false,
        };
        if copy_leaf
            || matches!(arg_ty, Type::Pointer(_))
            || crate::types_util::is_borrow_like_type(arg_ty)
        {
            return Ok(());
        }
        if slice_element_type(arg_ty).is_some() {
            return Ok(());
        }
        if matches!(arg_ty, Type::UserDefined(u) if u.name == "Chan") {
            return Ok(());
        }
        if let Node::Identifier(recv_name) = recv {
            if recv_name == name {
                return Ok(());
            }
        }
        let (is_const, state) = match self.scopes.lookup(name) {
            Some(b) => (b.is_const, b.state),
            None => return Ok(()),
        };
        if is_const {
            return Ok(());
        }
        if state == ValueState::Consumed {
            return Err(Diagnostic::new(
                ErrorKind::UseAfterMove,
                format!(
                    "UseAfterMove: identifier `{name}` was already consumed"
                ),
            ));
        }
        self.consume_binding(name, "insert argument")
    }

    /// The push consumption discipline of the Zig `push` /
    /// `push_back` arms: a non-Copy identifier element is
    /// consumed (moved into the container); a Copy element stays
    /// live. Self-push and const/borrowed bindings are exempt.
    pub(crate) fn consume_push_arg(
        &mut self,
        recv: &Node,
        arg: &Node,
        arg_ty: &Type,
        operation: &str,
    ) -> CheckResult<()> {
        let Node::Identifier(name) = arg else {
            return Ok(());
        };
        if matches!(arg_ty, Type::Infer) {
            return Ok(());
        }
        // Copy-like elements (Copy derive OR the DEF-5
        // shallow-copy classification) stay live: the emitters
        // materialize a copy into the container. Everything else
        // transfers (vecElementPushTransfersOwnership: not
        // copy-like and not borrow-like).
        let copy_like = self.type_is_copy(arg_ty)
            || self.type_is_shallow_copy_call_arg_value(arg_ty, 0);
        if copy_like || crate::types_util::is_borrow_like_type(arg_ty) {
            return Ok(());
        }
        if let Node::Identifier(recv_name) = recv {
            if recv_name == name {
                return Ok(());
            }
        }
        let eligible = match self.scopes.lookup(name) {
            Some(b) => {
                !b.is_const
                    && b.state == ValueState::Active
                    && b.borrow_source.is_none()
            }
            None => false,
        };
        if eligible {
            self.consume_binding(name, operation)?;
        }
        Ok(())
    }

    /// Check a closure argument and return its closure type
    /// (Zig checks the literal with context; SLA source
    /// annotates closure parameters, so the plain check plus the
    /// parameter comparisons in each arm are equivalent).
    pub(crate) fn check_std_closure_arg(&mut self, arg: &Node) -> CheckResult<(Vec<Type>, Type)> {
        let ty = self.check_expr(arg)?;
        match ty {
            Type::Closure(c) => Ok((c.params.clone(), (*c.ret).clone())),
            other => Err(mismatch(format!(
                "TypeMismatch: expected a closure, actual {}",
                type_desc(&other)
            ))),
        }
    }
}
