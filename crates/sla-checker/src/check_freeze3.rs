//! frozen-p1 58861 (S3 file-lines split): the SLA-FROZEN-002
//! write gates and mutating-determination fixpoint, split out
//! of check_freeze.rs to keep every file under the 700-line
//! limit. `node_stmt_line` is re-exported from check_freeze.rs.

use crate::check_freeze2::{freeze_place_root, leaf_method_is_mutating, RootedCall};
use crate::checker::Checker;
use crate::diag::{CheckResult, Diagnostic, ErrorKind};
use crate::types_util::{is_borrow_like_type, node_key_of, type_desc};
use sla_ast::exprs::CallExpr;
use sla_ast::node::Node;
use sla_ast::types::Type;

impl Checker {
    /// SLA-FROZEN-002 diagnostic: write site + freeze site.
    pub fn frozen_write_diag(
        &self,
        line: u32,
        root: Option<&str>,
        what: &str,
    ) -> Diagnostic {
        Diagnostic::marked(
            ErrorKind::FrozenWrite,
            "SLA-FROZEN-002",
            format!(
                "FrozenWrite: {what}; fix: clone a mutable copy (e.g. `.clone()`) or region_promote instead of writing through frozen"
            ),
        )
        .with_point("write site", line)
        .with_point(
            "freeze site",
            root.map(|r| self.frozen_line_of(r)).unwrap_or(0),
        )
    }

    /// The freeze-production line recorded for a frozen
    /// binding (0 when unknown; the diagnostic drops it).
    pub fn frozen_line_of(&self, name: &str) -> u32 {
        let recorded = self
            .frozen_lines
            .iter()
            .rev()
            .find(|(n, _)| n == name)
            .map(|(_, l)| *l)
            .unwrap_or(0);
        if recorded > 0 {
            recorded
        } else {
            self.root_def_line(name)
        }
    }

    pub fn record_frozen_line(&mut self, name: &str, line: u32) {
        if line > 0 {
            self.frozen_lines.push((name.to_string(), line));
        }
    }

    /// The freeze line a new frozen binding inherits from its
    /// value: a `freeze` call's line, else the value root's
    /// recorded line, else the statement line.
    pub fn frozen_line_for_value(&self, value: &Node, stmt_line: u32) -> u32 {
        if let Node::CallExpr(call) = value {
            if call.func_name == "freeze" && call.associated_target.is_none() {
                return call.line;
            }
        }
        if let Some(root) = freeze_place_root(value) {
            let line = self.frozen_line_of(root);
            if line > 0 {
                return line;
            }
        }
        stmt_line
    }

    /// Leaf/std receiver gate (S2 table B3): a mutating leaf
    /// method on a frozen-head receiver is SLA-FROZEN-002.
    pub fn frozen_leaf_receiver_gate(
        &self,
        call: &CallExpr,
        recv_ty_raw: &Type,
    ) -> Option<Diagnostic> {
        if !crate::types_util::type_is_frozen_head(recv_ty_raw) {
            return None;
        }
        if !leaf_method_is_mutating(&call.func_name) {
            return None;
        }
        let root = call
            .args
            .first()
            .and_then(|a| freeze_place_root(a));
        Some(self.frozen_write_diag(
            call.line,
            root,
            &format!(
                "cannot call mutating method `{}` on a frozen value",
                call.func_name
            ),
        ))
    }

    /// Whether parameter `idx` of callable `symbol` may be
    /// written through (fixpoint over the registration-time
    /// facts; unknown callables are may-write).
    pub fn param_is_mutating(&mut self, symbol: &str, idx: usize) -> bool {
        if self.mutating_params.is_none() {
            let mut set: std::collections::HashSet<(String, usize)> =
                std::collections::HashSet::new();
            loop {
                let mut changed = false;
                let symbols: Vec<String> =
                    self.param_write_facts.keys().cloned().collect();
                for sym in symbols {
                    let count = self.param_write_facts[&sym].len();
                    for i in 0..count {
                        if set.contains(&(sym.clone(), i)) {
                            continue;
                        }
                        let facts = self.param_write_facts[&sym][i].clone();
                        let mut writes =
                            facts.direct_write || facts.unknown_write;
                        if !writes {
                            for call in &facts.calls {
                                if self.rooted_call_writes(call, &set) {
                                    writes = true;
                                    break;
                                }
                            }
                        }
                        if writes {
                            set.insert((sym.clone(), i));
                            changed = true;
                        }
                    }
                }
                if !changed {
                    break;
                }
            }
            self.mutating_params = Some(set);
        }
        self.mutating_params
            .as_ref()
            .map(|s| s.contains(&(symbol.to_string(), idx)))
            .unwrap_or(true)
    }

    /// Whether the callable `symbol` may write through its
    /// receiver (parameter 0).
    pub fn method_is_mutating(&mut self, symbol: &str) -> bool {
        self.param_is_mutating(symbol, 0)
    }

    fn rooted_call_writes(
        &self,
        call: &RootedCall,
        mutating: &std::collections::HashSet<(String, usize)>,
    ) -> bool {
        // Plain functions resolve before receiver methods in
        // the call dispatch, so a plain-name hit wins. The
        // per-parameter scan verdict is finer than the coarse
        // `param_may_write` flags (read-only leaf calls on a
        // rooted receiver do not count as writes).
        if self.param_write_facts.contains_key(&call.name) {
            return mutating.contains(&(call.name.clone(), call.arg_index));
        }
        if let Some(sig) = self
            .funcs
            .get(&call.name)
            .or_else(|| self.imported_funcs.get(&call.name))
        {
            return sig
                .param_may_write
                .get(call.arg_index)
                .copied()
                .unwrap_or(true);
        }
        if let Some(key) = &call.method_key {
            if self.param_write_facts.contains_key(key) {
                return mutating.contains(&(key.clone(), 0));
            }
            if let Some(sig) = self
                .funcs
                .get(key)
                .or_else(|| self.imported_funcs.get(key))
            {
                return sig
                    .param_may_write
                    .get(call.arg_index)
                    .copied()
                    .unwrap_or(true);
            }
        }
        // Unresolvable callee: conservative may-write.
        true
    }

    /// Call-site gate (S2 table A5): a frozen-head argument
    /// may not flow into a parameter that may write through
    /// it, unless the parameter itself is frozen-typed (the
    /// callee body is then gated by A2/A4).
    pub fn frozen_arg_gate(
        &mut self,
        callee: Option<&str>,
        param_index: usize,
        param: &crate::checker::ParamSig,
        may_write_fallback: bool,
        arg: &Node,
        arg_ty: &Type,
        line: u32,
    ) -> CheckResult<()> {
        if !crate::types_util::type_is_frozen_head(arg_ty) {
            return Ok(());
        }
        if crate::types_util::type_is_frozen_head(&param.ty) {
            return Ok(());
        }
        // Only judge arguments that could otherwise match the
        // parameter (peeled comparison): an unrelated frozen
        // argument keeps its ordinary TypeMismatch downstream
        // instead of a misleading FrozenWrite.
        let arg_base = crate::types_util::peel_frozen(arg_ty);
        let param_base = crate::types_util::peel_frozen(&param.ty);
        let peel_inner = |t: &Type| match t {
            Type::Borrow(inner) => {
                Some(crate::types_util::peel_frozen(inner))
            }
            _ => None,
        };
        let compatible = crate::types_util::types_equal(&param_base, &arg_base)
            || peel_inner(&arg_base)
                .map(|i| crate::types_util::types_equal(&param_base, &i))
                .unwrap_or(false)
            || match &param_base {
                Type::Borrow(pi) => {
                    crate::types_util::types_equal(pi, &arg_base)
                        || peel_inner(&arg_base)
                            .map(|i| crate::types_util::types_equal(pi, &i))
                            .unwrap_or(false)
                }
                Type::Pointer(pi) => peel_inner(&arg_base)
                    .map(|i| crate::types_util::types_equal(pi, &i))
                    .unwrap_or(false),
                _ => false,
            }
            || crate::types_util::dyn_trait_name(&param_base).is_some();
        if !compatible {
            return Ok(());
        }
        let may_write = match callee {
            Some(sym) if self.param_write_facts.contains_key(sym) => {
                self.param_is_mutating(sym, param_index)
            }
            _ => may_write_fallback,
        };
        if param.is_var || may_write {
            let root = freeze_place_root(arg);
            return Err(self.frozen_write_diag(
                line,
                root,
                &format!(
                    "cannot pass a frozen value to parameter `{}` which may write through it",
                    param.name
                ),
            ));
        }
        Ok(())
    }
}

/// Best-effort statement line for second-point fallbacks
/// (parameter definition vicinity).
pub fn node_stmt_line(node: &Node) -> u32 {
    match node {
        Node::LetStmt(l) => l.line,
        Node::AssignStmt(a) => a.line,
        Node::ReturnStmt(r) => r.line,
        Node::CallExpr(c) => c.line,
        Node::ExprStmt(e) => node_stmt_line(e),
        _ => crate::check_arena::value_line(node),
    }
}
