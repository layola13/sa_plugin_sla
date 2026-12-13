//! Pre-monomorphize desugar for `defer` (goroutine syntax batch P3).
//!
//! Runs in runSlaFrontend after import expansion and before
//! monomorphization, so the checker and both codegens never see a
//! defer_stmt (any survivor is a loud error in syntax_lowering).
//!
//! Semantics (DESIGN section 5): a defer registers its call for the
//! enclosing BLOCK. Arguments (including a method receiver) are
//! snapshotted into synthetic lets at the defer statement — Go's
//! evaluate-at-defer rule — and copies of the call run, last-in
//! first-out, at every block exit the desugar can see: block
//! fallthrough, `return`, and `break`/`continue` crossing the block.
//! Defers do NOT run on `?`-propagation exits or on panic/trap: the
//! goroutine boundary rescue discards the stack without unwinding,
//! and cleanup after a trap belongs to supervision, not to defer.
//!
//! Macro bodies are transformed as independent root scopes (a
//! documented approximation: a defer inside a macro body binds to
//! the macro body's own blocks, not the expansion site's).

const std = @import("std");
const ast = @import("ast.zig");

pub const DesugarError = error{ DesugarFailed, OutOfMemory };

pub const Desugarer = struct {
    allocator: std.mem.Allocator,
    counter: usize = 0,
    // Set by the ordinary text check and build entry points only.
    text_exits: bool = false,
    err_buf: [512]u8 = undefined,
    err_len: usize = 0,

    pub fn init(allocator: std.mem.Allocator) Desugarer {
        return .{ .allocator = allocator };
    }

    pub fn errorMessage(self: *const Desugarer) []const u8 {
        return self.err_buf[0..self.err_len];
    }

    fn fail(self: *Desugarer, comptime fmt: []const u8, args: anytype) DesugarError {
        const msg = std.fmt.bufPrint(&self.err_buf, fmt, args) catch "defer desugar failed";
        self.err_len = msg.len;
        return error.DesugarFailed;
    }

    fn newNode(self: *Desugarer, value: ast.Node) !*ast.Node {
        const node = try self.allocator.create(ast.Node);
        node.* = value;
        return node;
    }

    fn freshName(self: *Desugarer, prefix: []const u8) ![]const u8 {
        self.counter += 1;
        return try std.fmt.allocPrint(self.allocator, "{s}{d}", .{ prefix, self.counter });
    }

    pub fn desugarProgram(self: *Desugarer, program: *ast.Node) DesugarError!void {
        for (program.program.decls) |decl| {
            switch (decl.*) {
                .func_decl => decl.func_decl.body = try self.processBlock(decl.func_decl.body, self.functionScope(&decl.func_decl)),
                .test_decl => decl.test_decl.body = try self.processBlock(decl.test_decl.body, .{}),
                .impl_decl => {
                    for (decl.impl_decl.methods) |method| {
                        if (method.* == .func_decl) {
                            method.func_decl.body = try self.processBlock(method.func_decl.body, self.functionScope(&method.func_decl));
                        }
                    }
                },
                .macro_decl => decl.macro_decl.body = try self.processBlock(decl.macro_decl.body, .{}),
                else => {},
            }
        }
    }

    /// One block's registered defer calls (snapshot form), in
    /// registration order.
    const DeferList = std.array_list.Managed(*ast.Node);

    /// A return exits the whole function. Loop control exits only
    /// the suffix starting with the nearest enclosing loop body.
    const ExitChain = struct {
        blocks: []const DeferList = &.{},
        loop_start: usize = 0,
        // An explicitly typed local can have a scalar initializer even
        // in a function with no result. Neither context is inferred.
        scalar_slots: enum { none, locals, locals_and_result } = .none,
        // Only the immediate branches of a value-producing if expression
        // produce its value. Ordinary statement blocks never do.
        value_branch: bool = false,
    };

    fn functionScope(self: *const Desugarer, func: *const ast.FuncDecl) ExitChain {
        if (!self.text_exits or func.is_async or func.is_arena or func.ret_ty.* != .primitive) return .{};
        if (isScalar(func.ret_ty)) return .{ .scalar_slots = .locals_and_result };
        if (func.ret_ty.primitive == .void_type) return .{ .scalar_slots = .locals };
        return .{};
    }

    fn isScalar(ty: *const ast.Type) bool {
        if (ty.* != .primitive) return false;
        return switch (ty.primitive) {
            .i8, .i16, .i32, .i64, .isize, .u8, .u16, .u32, .u64, .usize, .f32, .f64, .integer, .float, .boolean => true,
            else => false,
        };
    }

    fn hasTail(block: []const *ast.Node) bool {
        return block.len != 0 and block[block.len - 1].* == .expr_stmt;
    }

    fn ordinaryIf(value: *const ast.Node) bool {
        if (value.* != .if_expr or value.if_expr.let_chain != null) return false;
        const other = value.if_expr.else_block orelse return false;
        // A deferred call must never supply a missing branch value.
        return hasTail(value.if_expr.then_block) and hasTail(other);
    }

    fn enteringLoop(self: *const Desugarer, parent: ExitChain) ExitChain {
        if (!self.text_exits) return .{};
        return .{ .blocks = parent.blocks, .loop_start = parent.blocks.len, .scalar_slots = parent.scalar_slots };
    }

    fn processBlock(self: *Desugarer, stmts: []const *ast.Node, outer: ExitChain) DesugarError![]const *ast.Node {
        var out = std.array_list.Managed(*ast.Node).init(self.allocator);
        errdefer out.deinit();
        var defers = DeferList.init(self.allocator);
        defer defers.deinit();
        var chain = std.array_list.Managed(DeferList).init(self.allocator);
        defer chain.deinit();
        try chain.appendSlice(outer.blocks);
        try chain.append(defers);

        const nested: ExitChain = .{ .blocks = chain.items, .loop_start = outer.loop_start, .scalar_slots = outer.scalar_slots };
        var saved_tail: ?*ast.Node = null;
        var last_was_exit = false;
        for (stmts, 0..) |stmt, index| {
            last_was_exit = false;
            switch (stmt.*) {
                .defer_stmt => |defer_stmt| {
                    const snapshot = try self.snapshotCall(defer_stmt.call, &out);
                    try defers.append(snapshot);
                    // chain holds a COPY of the list header from
                    // before this append; refresh the tail entry.
                    chain.items[chain.items.len - 1] = defers;
                },
                .return_stmt => |ret| {
                    // Return statements are handled here, not by
                    // processStmtChildren. Expand value branches before
                    // taking any enclosing return snapshot.
                    if (outer.scalar_slots == .locals_and_result) {
                        if (ret.value) |value| {
                            if (ordinaryIf(value)) try self.processIf(value, nested, true);
                        }
                    }
                    // Go semantics: the return value is evaluated
                    // BEFORE deferred calls run. Snapshot it first
                    // when this exit path has any defers to run.
                    var has_defers = false;
                    for (chain.items) |list| {
                        if (list.items.len > 0) has_defers = true;
                    }
                    if (has_defers) {
                        if (ret.value) |value| {
                            if (value.* != .identifier and value.* != .literal) {
                                const name = try self.freshName("__dfret_");
                                try out.append(try self.newNode(.{ .let_stmt = .{ .name = name, .ty = null, .value = value } }));
                                const ident = try self.newNode(.{ .identifier = name });
                                const ret_copy = try self.newNode(.{ .return_stmt = .{ .value = ident } });
                                try self.emitDefers(&out, chain.items);
                                try out.append(ret_copy);
                                last_was_exit = true;
                                continue;
                            }
                        }
                    }
                    try self.emitDefers(&out, chain.items);
                    try out.append(stmt);
                    last_was_exit = true;
                },
                .break_stmt, .continue_stmt => {
                    try self.emitDefers(&out, chain.items[outer.loop_start..]);
                    try out.append(stmt);
                    last_was_exit = true;
                },
                else => {
                    const tail = outer.value_branch and index + 1 == stmts.len and stmt.* == .expr_stmt;
                    if (tail and ordinaryIf(stmt.expr_stmt)) {
                        // Includes an else-if, represented as an expression
                        // statement in a one-element else block.
                        try self.processIf(stmt.expr_stmt, nested, true);
                    } else {
                        try self.processStmtChildren(stmt, nested);
                    }
                    if (tail and defers.items.len != 0) {
                        // Preserve the branch type and evaluate its value once,
                        // before its own LIFO cleanup, not after it.
                        const name = try self.freshName("__dfret_");
                        try out.append(try self.newNode(.{ .let_stmt = .{ .name = name, .ty = null, .value = stmt.expr_stmt } }));
                        saved_tail = try self.newNode(.{ .expr_stmt = try self.newNode(.{ .identifier = name }) });
                    } else {
                        try out.append(stmt);
                    }
                },
            }
        }
        // Block fallthrough: this block's own defers run (enclosing
        // blocks run at their own exits). Skipped when the last
        // statement already exited the block.
        if (!last_was_exit) {
            var own = std.array_list.Managed(DeferList).init(self.allocator);
            defer own.deinit();
            try own.append(defers);
            try self.emitDefers(&out, own.items);
            if (saved_tail) |tail| try out.append(tail);
        }
        return try out.toOwnedSlice();
    }

    /// Emit copies of every defer in the chain, innermost block
    /// first, LIFO within each block.
    fn emitDefers(self: *Desugarer, out: *std.array_list.Managed(*ast.Node), chain: []const DeferList) DesugarError!void {
        var ci: usize = chain.len;
        while (ci > 0) {
            ci -= 1;
            const list = chain[ci];
            var di: usize = list.items.len;
            while (di > 0) {
                di -= 1;
                const copy = try self.cloneExpr(list.items[di]);
                try out.append(try self.newNode(.{ .expr_stmt = copy }));
            }
        }
    }

    /// Snapshot a defer call's arguments at the defer statement:
    /// each argument becomes a synthetic let, and the registered
    /// call is rebuilt over the snapshot identifiers.
    fn snapshotCall(self: *Desugarer, call_node: *ast.Node, out: *std.array_list.Managed(*ast.Node)) DesugarError!*ast.Node {
        if (call_node.* != .call_expr) return self.fail("defer operand is not a call expression", .{});
        const call = call_node.call_expr;
        const new_args = try self.allocator.alloc(*ast.Node, call.args.len);
        for (call.args, 0..) |arg, i| {
            const name = try self.freshName("__dfa_");
            try out.append(try self.newNode(.{ .let_stmt = .{ .name = name, .ty = null, .value = arg } }));
            new_args[i] = try self.newNode(.{ .identifier = name });
        }
        var callee_copy: ?*ast.Node = null;
        if (call.callee) |callee| callee_copy = try self.cloneExpr(callee);
        return try self.newNode(.{ .call_expr = .{
            .func_name = call.func_name,
            .associated_target = call.associated_target,
            .generics = call.generics,
            .args = new_args,
            .callee = callee_copy,
        } });
    }

    /// Recurse into a statement's nested blocks and expressions.
    /// A loop adds a control boundary, not a new function scope.
    fn processStmtChildren(self: *Desugarer, stmt: *ast.Node, chain: ExitChain) DesugarError!void {
        switch (stmt.*) {
            .block_stmt => stmt.block_stmt.body = try self.processBlock(stmt.block_stmt.body, chain),
            .while_stmt => {
                try self.processExpr(stmt.while_stmt.cond, chain);
                stmt.while_stmt.body = try self.processBlock(stmt.while_stmt.body, self.enteringLoop(chain));
            },
            .for_stmt => {
                try self.processExpr(stmt.for_stmt.start, chain);
                if (stmt.for_stmt.end) |end| try self.processExpr(end, chain);
                stmt.for_stmt.body = try self.processBlock(stmt.for_stmt.body, self.enteringLoop(chain));
            },
            .let_stmt => |binding| {
                // Do not append a cleanup as the branch's new value. A
                // typed scalar initializer uses the same snapshots as a
                // scalar result, before the binding itself comes in scope.
                if (chain.scalar_slots != .none and binding.ty != null and isScalar(binding.ty.?) and ordinaryIf(binding.value)) {
                    try self.processIf(binding.value, chain, true);
                } else {
                    try self.processExpr(binding.value, chain);
                }
            },
            .let_else_stmt => {
                try self.processExpr(stmt.let_else_stmt.value, chain);
                stmt.let_else_stmt.else_block = try self.processBlock(stmt.let_else_stmt.else_block, chain);
            },
            .let_destructure_stmt => try self.processExpr(stmt.let_destructure_stmt.value, chain),
            .const_stmt => try self.processExpr(stmt.const_stmt.value, chain),
            .assign_stmt => {
                try self.processExpr(stmt.assign_stmt.target, chain);
                try self.processExpr(stmt.assign_stmt.value, chain);
            },
            .return_stmt => if (stmt.return_stmt.value) |value| try self.processExpr(value, chain),
            .expr_stmt => try self.processExpr(stmt.expr_stmt, chain),
            else => {},
        }
    }

    fn processIf(self: *Desugarer, expr: *ast.Node, chain: ExitChain, value_branch: bool) DesugarError!void {
        try self.processExpr(expr.if_expr.cond, chain);
        var branch = chain;
        branch.value_branch = value_branch;
        expr.if_expr.then_block = try self.processBlock(expr.if_expr.then_block, branch);
        if (expr.if_expr.else_block) |else_block| {
            expr.if_expr.else_block = try self.processBlock(else_block, branch);
        }
    }

    /// Process statement lists nested inside an expression (if/match
    /// bodies and friends). Defers registered there bind to those
    /// blocks; returns and breaks inside them cross the expression
    /// block first, so the chain passes through.
    fn processExpr(self: *Desugarer, expr: *ast.Node, chain: ExitChain) DesugarError!void {
        switch (expr.*) {
            .if_expr => try self.processIf(expr, chain, false),
            .switch_expr => {
                try self.processExpr(expr.switch_expr.val, chain);
                const cases = try self.allocator.alloc(ast.Case, expr.switch_expr.cases.len);
                for (expr.switch_expr.cases, 0..) |case, i| {
                    cases[i] = case;
                    cases[i].body = try self.processBlock(case.body, chain);
                }
                expr.switch_expr.cases = cases;
            },
            .match_expr => {
                try self.processExpr(expr.match_expr.val, chain);
                const cases = try self.allocator.alloc(ast.MatchCase, expr.match_expr.cases.len);
                for (expr.match_expr.cases, 0..) |case, i| {
                    cases[i] = case;
                    if (case.guard) |guard| try self.processExpr(guard, chain);
                    cases[i].body = try self.processBlock(case.body, chain);
                }
                expr.match_expr.cases = cases;
            },
            .unsafe_expr => expr.unsafe_expr.body = try self.processBlock(expr.unsafe_expr.body, chain),
            .closure_literal => {
                // A defer inside a closure body binds to the closure's
                // own scope chain, not the enclosing function's.
                expr.closure_literal.body = try self.processClosureBody(expr.closure_literal.body);
            },
            .call_expr => {
                if (expr.call_expr.callee) |callee| try self.processExpr(callee, chain);
                for (expr.call_expr.args) |arg| try self.processExpr(arg, chain);
            },
            .binary_expr => {
                try self.processExpr(expr.binary_expr.left, chain);
                try self.processExpr(expr.binary_expr.right, chain);
            },
            .await_expr => try self.processExpr(expr.await_expr.expr, chain),
            .try_expr => try self.processExpr(expr.try_expr.expr, chain),
            .borrow_expr => try self.processExpr(expr.borrow_expr.expr, chain),
            .move_expr => try self.processExpr(expr.move_expr.expr, chain),
            .deref_expr => try self.processExpr(expr.deref_expr.expr, chain),
            .cast_expr => try self.processExpr(expr.cast_expr.expr, chain),
            .field_expr => try self.processExpr(expr.field_expr.expr, chain),
            .struct_literal => {
                for (expr.struct_literal.fields) |field| try self.processExpr(field.value, chain);
                if (expr.struct_literal.update_expr) |update| try self.processExpr(update, chain);
            },
            .enum_literal => for (expr.enum_literal.fields) |field| try self.processExpr(field.value, chain),
            .tuple_literal => for (expr.tuple_literal.elements) |elem| try self.processExpr(elem, chain),
            .array_literal => for (expr.array_literal.elements) |elem| try self.processExpr(elem, chain),
            .repeat_array_literal => try self.processExpr(expr.repeat_array_literal.value, chain),
            .index_expr => {
                try self.processExpr(expr.index_expr.target, chain);
                try self.processExpr(expr.index_expr.index, chain);
            },
            .slice_expr => {
                try self.processExpr(expr.slice_expr.target, chain);
                try self.processExpr(expr.slice_expr.start, chain);
                try self.processExpr(expr.slice_expr.end, chain);
            },
            else => {},
        }
    }

    fn processClosureBody(self: *Desugarer, body: *ast.Node) DesugarError!*ast.Node {
        // Closure bodies are single expressions; a defer can only
        // hide inside a nested block expression, which processBlock
        // handles with a fresh chain via processExpr's unsafe/if
        // arms. The body itself is processed with an empty chain.
        try self.processExpr(body, .{});
        return body;
    }

    /// Deep-copy an expression node (defer call templates are
    /// emitted once per exit path). Types are shared (immutable);
    /// nodes are always fresh.
    fn cloneExpr(self: *Desugarer, node: *ast.Node) DesugarError!*ast.Node {
        const copy = try self.allocator.create(ast.Node);
        switch (node.*) {
            .literal, .identifier, .generic_func_ref => copy.* = node.*,
            .call_expr => |call| {
                const args = try self.allocator.alloc(*ast.Node, call.args.len);
                for (call.args, 0..) |arg, i| args[i] = try self.cloneExpr(arg);
                copy.* = .{ .call_expr = .{
                    .func_name = call.func_name,
                    .associated_target = call.associated_target,
                    .generics = call.generics,
                    .args = args,
                    .callee = if (call.callee) |callee| try self.cloneExpr(callee) else null,
                } };
            },
            .binary_expr => |bin| copy.* = .{ .binary_expr = .{ .op = bin.op, .left = try self.cloneExpr(bin.left), .right = try self.cloneExpr(bin.right), .from_unary_neg = bin.from_unary_neg, .op_loc = bin.op_loc } },
            .borrow_expr => |b| copy.* = .{ .borrow_expr = .{ .expr = try self.cloneExpr(b.expr) } },
            .move_expr => |m| copy.* = .{ .move_expr = .{ .expr = try self.cloneExpr(m.expr) } },
            .deref_expr => |d| copy.* = .{ .deref_expr = .{ .expr = try self.cloneExpr(d.expr) } },
            .cast_expr => |c| copy.* = .{ .cast_expr = .{ .expr = try self.cloneExpr(c.expr), .ty = c.ty } },
            .field_expr => |f| copy.* = .{ .field_expr = .{ .expr = try self.cloneExpr(f.expr), .field_name = f.field_name } },
            .index_expr => |ix| copy.* = .{ .index_expr = .{ .target = try self.cloneExpr(ix.target), .index = try self.cloneExpr(ix.index) } },
            .slice_expr => |s| copy.* = .{ .slice_expr = .{ .target = try self.cloneExpr(s.target), .start = try self.cloneExpr(s.start), .end = try self.cloneExpr(s.end) } },
            .tuple_literal => |t| {
                const elems = try self.allocator.alloc(*ast.Node, t.elements.len);
                for (t.elements, 0..) |elem, i| elems[i] = try self.cloneExpr(elem);
                copy.* = .{ .tuple_literal = .{ .elements = elems } };
            },
            .array_literal => |a| {
                const elems = try self.allocator.alloc(*ast.Node, a.elements.len);
                for (a.elements, 0..) |elem, i| elems[i] = try self.cloneExpr(elem);
                copy.* = .{ .array_literal = .{ .elements = elems } };
            },
            .repeat_array_literal => |r| copy.* = .{ .repeat_array_literal = .{ .value = try self.cloneExpr(r.value), .len = r.len } },
            .struct_literal => |s| {
                const fields = try self.allocator.alloc(ast.StructLiteralField, s.fields.len);
                for (s.fields, 0..) |field, i| {
                    fields[i] = .{ .name = field.name, .value = try self.cloneExpr(field.value) };
                }
                copy.* = .{ .struct_literal = .{ .ty = s.ty, .fields = fields, .update_expr = if (s.update_expr) |u| try self.cloneExpr(u) else null } };
            },
            .enum_literal => |e| {
                const fields = try self.allocator.alloc(ast.EnumLiteralField, e.fields.len);
                for (e.fields, 0..) |field, i| {
                    fields[i] = .{ .name = field.name, .value = try self.cloneExpr(field.value) };
                }
                copy.* = .{ .enum_literal = .{ .enum_name = e.enum_name, .variant_name = e.variant_name, .fields = fields } };
            },
            .try_expr => |t| copy.* = .{ .try_expr = .{ .expr = try self.cloneExpr(t.expr) } },
            .await_expr => |a| copy.* = .{ .await_expr = .{ .expr = try self.cloneExpr(a.expr) } },
            else => return self.fail("defer: argument expression of this shape cannot be deferred in this batch", .{}),
        }
        return copy;
    }
};

test "text defer exits: a nested return leaves the function, not just the loop" {
    const expect = std.testing.expect;
    const Check = struct {
        fn calls(stmts: []const *ast.Node, names: []const []const u8) !void {
            try std.testing.expectEqual(names.len, stmts.len);
            for (stmts, names) |stmt, name| {
                try std.testing.expect(stmt.* == .expr_stmt and stmt.expr_stmt.* == .call_expr);
                try std.testing.expectEqualStrings(name, stmt.expr_stmt.call_expr.func_name);
            }
        }
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var parser = @import("parser.zig").Parser.init(a,
        \\fn quote(open: bool, ready: bool, skip: bool, total: i32) -> i32 {
        \\    defer finish_day();
        \\    defer finish_book();
        \\    while open {
        \\        defer finish_batch();
        \\        for row in 0..2 {
        \\            defer finish_row();
        \\            if ready {
        \\                defer finish_branch();
        \\                return compute(total);
        \\            };
        \\            if skip { continue; };
        \\            break;
        \\        }
        \\        break;
        \\    }
        \\    return total;
        \\}
        \\fn finish_day() {}
        \\fn finish_book() {}
        \\fn finish_batch() {}
        \\fn finish_row() {}
        \\fn finish_branch() {}
        \\fn compute(value: i32) -> i32 { return value + 4; }
    );
    const program = try parser.parseProgram();
    var pass = Desugarer.init(a);
    pass.text_exits = true;
    try pass.desugarProgram(program);

    const body = program.program.decls[0].func_decl.body;
    try expect(body.len == 4 and body[0].* == .while_stmt and body[3].* == .return_stmt);
    try Check.calls(body[1..3], &.{ "finish_book", "finish_day" });
    const batch = body[0].while_stmt.body;
    try expect(batch.len == 3 and batch[0].* == .for_stmt and batch[2].* == .break_stmt);
    try Check.calls(batch[1..2], &.{"finish_batch"});
    const row = batch[0].for_stmt.body;
    try expect(row.len == 4 and row[3].* == .break_stmt);
    try Check.calls(row[2..3], &.{"finish_row"});
    const skip = row[1].expr_stmt.if_expr.then_block;
    try expect(skip.len == 2 and skip[1].* == .continue_stmt);
    try Check.calls(skip[0..1], &.{"finish_row"});
    const early = row[0].expr_stmt.if_expr.then_block;
    try expect(early.len == 7 and early[0].* == .let_stmt and early[6].* == .return_stmt);
    try std.testing.expectEqualStrings("compute", early[0].let_stmt.value.call_expr.func_name);
    try Check.calls(early[1..6], &.{ "finish_branch", "finish_row", "finish_batch", "finish_book", "finish_day" });
    try std.testing.expectEqualStrings(early[0].let_stmt.name, early[6].return_stmt.value.?.identifier);
}

test "text defer exits: the selected scalar branch keeps its tail across cleanup" {
    const expect = std.testing.expect;
    const equal = std.testing.expectEqualStrings;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var parser = @import("parser.zig").Parser.init(a,
        \\fn quote(standard: bool, total: i32) -> i32 {
        \\    defer finish_quote();
        \\    return if standard {
        \\        defer finish_standard();
        \\        base(total)
        \\    } else {
        \\        defer finish_discount();
        \\        defer finish_tax();
        \\        sale(total)
        \\    };
        \\}
        \\fn finish_quote() {}
        \\fn finish_standard() {}
        \\fn finish_discount() {}
        \\fn finish_tax() {}
        \\fn base(total: i32) -> i32 { return total + 4; }
        \\fn sale(total: i32) -> i32 { return total + 2; }
    );
    const program = try parser.parseProgram();
    var pass = Desugarer.init(a);
    pass.text_exits = true;
    try pass.desugarProgram(program);

    const body = program.program.decls[0].func_decl.body;
    try expect(body.len == 3 and body[0].* == .let_stmt and body[2].* == .return_stmt);
    const choice = body[0].let_stmt.value.if_expr;
    const yes = choice.then_block;
    const no = choice.else_block.?;
    try expect(yes.len == 3 and no.len == 4);
    try equal("base", yes[0].let_stmt.value.call_expr.func_name);
    try equal("finish_standard", yes[1].expr_stmt.call_expr.func_name);
    try equal(yes[0].let_stmt.name, yes[2].expr_stmt.identifier);
    try equal("sale", no[0].let_stmt.value.call_expr.func_name);
    try equal("finish_tax", no[1].expr_stmt.call_expr.func_name);
    try equal("finish_discount", no[2].expr_stmt.call_expr.func_name);
    try equal(no[0].let_stmt.name, no[3].expr_stmt.identifier);
    try equal("finish_quote", body[1].expr_stmt.call_expr.func_name);
    try equal(body[0].let_stmt.name, body[2].return_stmt.value.?.identifier);
}

test "text defer exits: an explicit scalar local receives the selected value before outer cleanup" {
    const expect = std.testing.expect;
    const equal = std.testing.expectEqualStrings;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var parser = @import("parser.zig").Parser.init(a,
        \\fn show(standard: bool, total: i32) {
        \\    defer finish_quote();
        \\    let amount: i32 = if standard {
        \\        defer finish_standard();
        \\        base(total)
        \\    } else {
        \\        total
        \\    };
        \\    publish(amount);
        \\}
        \\fn finish_quote() {}
        \\fn finish_standard() {}
        \\fn base(total: i32) -> i32 { return total + 4; }
        \\fn publish(amount: i32) {}
    );
    const program = try parser.parseProgram();
    var pass = Desugarer.init(a);
    pass.text_exits = true;
    try pass.desugarProgram(program);

    const body = program.program.decls[0].func_decl.body;
    try expect(body.len == 3 and body[0].* == .let_stmt);
    const binding = body[0].let_stmt;
    try equal("amount", binding.name);
    try expect(binding.ty.?.primitive == .i32);
    const yes = binding.value.if_expr.then_block;
    try expect(yes.len == 3 and yes[0].* == .let_stmt);
    try equal("base", yes[0].let_stmt.value.call_expr.func_name);
    try equal("finish_standard", yes[1].expr_stmt.call_expr.func_name);
    try equal(yes[0].let_stmt.name, yes[2].expr_stmt.identifier);
    const no = binding.value.if_expr.else_block.?;
    try expect(no.len == 1);
    try equal("total", no[0].expr_stmt.identifier);
    try equal("publish", body[1].expr_stmt.call_expr.func_name);
    try equal(binding.name, body[1].expr_stmt.call_expr.args[0].identifier);
    try equal("finish_quote", body[2].expr_stmt.call_expr.func_name);
}
