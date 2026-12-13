const std = @import("std");
const sio = @import("sio");
const ast = @import("ast.zig");
const parser_mod = @import("parser.zig");
const monomorphizer_mod = @import("monomorphizer.zig");
const syntax_lowering = @import("syntax_lowering.zig");
const coop_lowering = @import("coop_lowering.zig");
const defer_desugar = @import("defer_desugar.zig");
const type_checker_mod = @import("type_checker.zig");
const sab_audit = @import("sab_audit.zig");
const codegen_mod = @import("codegen.zig");
const sab_codegen_mod = @import("sab_codegen.zig");
const source_expand = @import("source_expand.zig");
const decl_materialize = @import("decl_materialize.zig");
const sla_workspace = @import("workspace.zig");
const lowering_rules = @import("lowering_rules.zig");

const plugin_cli = @import("plugin_cli.zig");
const plugin_sab_paths = @import("plugin_sab_paths.zig");
const plugin_imports = @import("plugin_imports.zig");
const plugin_import_expand = @import("plugin_import_expand.zig");
const plugin_module_table = @import("plugin_module_table.zig");
const plugin_reachability = @import("plugin_reachability.zig");
const plugin_project_shortcuts = @import("plugin_project_shortcuts.zig");
const plugin_output_paths = @import("plugin_output_paths.zig");
const plugin_compile_options = @import("plugin_compile_options.zig");
const plugin_emit_reachability = @import("plugin_emit_reachability.zig");
const plugin_freshness = @import("plugin_freshness.zig");

const ResolvedImport = plugin_imports.ResolvedImport;
const SlaCliOptions = plugin_cli.SlaCliOptions;
const saTestFilterFromArgs = plugin_cli.saTestFilterFromArgs;
const defaultOutputPath = plugin_sab_paths.defaultOutputPath;
const managedSabTestPath = plugin_sab_paths.managedSabTestPath;
const writeSabFile = plugin_sab_paths.writeSabFile;
const SlaModuleTable = plugin_module_table.SlaModuleTable;
const SlaResolvedImportGroup = plugin_module_table.SlaResolvedImportGroup;
const ReachabilityAnalysis = plugin_reachability.ReachabilityAnalysis;
const SlaCallableIndex = plugin_reachability.SlaCallableIndex;
const collectSyntacticReachableBlock = plugin_reachability.collectSyntacticReachableBlock;
const collectSyntacticReachableExpr = plugin_reachability.collectSyntacticReachableExpr;
const pruneKnownFalseBranchesInReachableDecls = plugin_reachability.pruneKnownFalseBranchesInReachableDecls;
const recordReferencedType = plugin_reachability.recordReferencedType;
const scanReferencedSymbolRoots = plugin_reachability.scanReferencedSymbolRoots;
const testMatchesFilter = plugin_reachability.testMatchesFilter;
const expandSlaImports = plugin_import_expand.expandSlaImports;
const expandSlaImportsWithModuleTable = plugin_import_expand.expandSlaImportsWithModuleTable;
const expandSlaImportsWithModuleTableUsingContractTypeChecker = plugin_import_expand.expandSlaImportsWithModuleTableUsingContractTypeChecker;
const loadImportedContractsFromResolvedImportsForTarget = plugin_import_expand.loadImportedContractsFromResolvedImportsForTarget;
const registerImportedFunctionAliasesFromResolvedImports = plugin_import_expand.registerImportedFunctionAliasesFromResolvedImports;
const isProjectShortcutRetainedHelperName = plugin_project_shortcuts.isProjectShortcutRetainedHelperName;
const rewriteProjectSnapshotTestShortcuts = plugin_project_shortcuts.rewriteProjectSnapshotTestShortcuts;
const rewriteProgramImportsForOutput = plugin_output_paths.rewriteProgramImportsForOutput;
const SlaCompileOptions = plugin_compile_options.SlaCompileOptions;
const defaultSlaCompileOptions = plugin_compile_options.defaultSlaCompileOptions;
const slaProfileEnabled = plugin_compile_options.slaProfileEnabled;
const slaProfileStage = plugin_compile_options.slaProfileStage;
const collectNeededTraitImplsBlock = plugin_emit_reachability.collectNeededTraitImplsBlock;
const collectNeededTraitImplsExpr = plugin_emit_reachability.collectNeededTraitImplsExpr;
const collectReachableBlock = plugin_emit_reachability.collectReachableBlock;
const collectReachableExpr = plugin_emit_reachability.collectReachableExpr;

pub fn pruneTestsByFilter(allocator: std.mem.Allocator, program: *ast.Node, filter: ?[]const u8) !void {
    if (filter == null or filter.?.len == 0) return;
    if (program.* != .program) return error.InvalidProgram;

    var filtered_decls = std.array_list.Managed(*ast.Node).init(allocator);
    try filtered_decls.ensureTotalCapacity(program.program.decls.len);
    for (program.program.decls) |decl| {
        if (decl.* == .test_decl and !testMatchesFilter(&decl.test_decl, filter)) continue;
        try filtered_decls.append(decl);
    }
    program.program.decls = try filtered_decls.toOwnedSlice();
}

pub fn testFilterSelectsNoTests(
    allocator: std.mem.Allocator,
    file: []const u8,
    filter: ?[]const u8,
    stderr: *std.Io.Writer,
) !?bool {
    const pattern = filter orelse return null;
    if (pattern.len == 0) return null;

    const raw_content = sio.cwd().readFileAlloc(allocator, file, 16 * 1024 * 1024) catch |err| {
        try stderr.print("Error: failed to read file {s}: {}\n", .{ file, err });
        return null;
    };
    // Test filtering runs on the native materialization, matching the
    // native-only `sla test` pipeline it serves.
    const content = decl_materialize.materialize(allocator, raw_content, .native) catch |err| {
        try stderr.print("Target Declaration Error: failed to materialize target-conditional declarations in {s}: {}\n", .{ file, err });
        return null;
    };
    const expanded_content = source_expand.expandForModulePath(allocator, file, content) catch |err| {
        try stderr.print("Macro Expansion Error: failed to expand tuple templates in {s}: {}\n", .{ file, err });
        return null;
    };

    const sla_base_dir = std.fs.path.dirname(file) orelse ".";
    var p = parser_mod.Parser.initWithDirAndOptions(allocator, expanded_content, sla_base_dir, .{
        .parse_test_bodies = true,
    });
    const prog = p.parseProgram() catch |err| {
        if (p.prescan_import_failure) |failed_import| {
            try stderr.print("Import Error: failed to resolve @import modules: FileNotFound: {s}\n", .{failed_import});
            return null;
        }
        try p.printDiagnostic(stderr, file, err);
        return null;
    };

    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const expanded_prog = expandSlaImports(allocator, prog, file, &primary_decls, .{}) catch |err| {
        if (p.prescan_import_failure) |failed_import| {
            try stderr.print("Import Error: failed to resolve @import modules: FileNotFound: {s}\n", .{failed_import});
            return null;
        }
        try stderr.print("Import Error: failed to expand @import SLA sources: {}\n", .{err});
        return null;
    };

    for (expanded_prog.program.decls) |decl| {
        if (decl.* == .test_decl and testMatchesFilter(&decl.test_decl, pattern)) return false;
    }
    return true;
}

/// Overload sets: after type checking, member declarations carry member
/// keys (`<plain>__ov_<tag>`) while syntactic reachability marks the plain
/// name. When a plain name is reachable, mark every member key reachable
/// and scan each member body so transitive callees survive the filter.
/// Returns true when at least one member was newly expanded.
fn expandReachableOverloadMembers(
    allocator: std.mem.Allocator,
    callable_index: *SlaCallableIndex,
    imported_macros: ?*const std.StringHashMap(type_checker_mod.ImportedMacro),
    analysis: *ReachabilityAnalysis,
    program: *ast.Node,
    reachable: *std.StringHashMap(void),
    referenced_types: *std.StringHashMap(void),
    worklist: *std.array_list.Managed([]const u8),
) !bool {
    _ = allocator;
    var added = false;
    for (program.program.decls) |decl| {
        if (decl.* != .func_decl) continue;
        const fd = &decl.func_decl;
        const marker = std.mem.indexOf(u8, fd.name, "__ov_") orelse continue;
        if (marker == 0) continue;
        if (!reachable.contains(fd.name[0..marker])) continue;
        if (reachable.contains(fd.name)) continue;
        try reachable.put(fd.name, {});
        const prev_facts = analysis.current_facts;
        if (analysis.function_facts.get(fd.name)) |entry| {
            analysis.current_facts = &entry.facts;
        } else {
            analysis.current_facts = null;
        }
        try collectSyntacticReachableBlock(callable_index, null, imported_macros, analysis, fd.name, reachable, referenced_types, worklist, fd.body);
        analysis.current_facts = prev_facts;
        added = true;
    }
    return added;
}

pub fn pruneUnreachableTestFunctionDeclsBeforeTypeCheck(
    allocator: std.mem.Allocator,
    program: *ast.Node,
    imported_macros: ?*const std.StringHashMap(type_checker_mod.ImportedMacro),
    primary_decls: ?*std.AutoHashMap(*const ast.Node, void),
    prune_known_branches: bool,
    rewrite_project_shortcuts: bool,
) !void {
    if (program.* != .program) return error.InvalidProgram;

    if (rewrite_project_shortcuts) try rewriteProjectSnapshotTestShortcuts(allocator, program);

    var callable_index = SlaCallableIndex.init(allocator);
    defer callable_index.deinit();
    try callable_index.addDecls(program.program.decls);
    if (callable_index.names.count() == 0) return;

    var reachable = std.StringHashMap(void).init(allocator);
    defer reachable.deinit();
    var referenced_types = std.StringHashMap(void).init(allocator);
    defer referenced_types.deinit();
    var worklist = std.array_list.Managed([]const u8).init(allocator);
    defer worklist.deinit();
    var scanned_symbol_roots = std.StringHashMap(void).init(allocator);
    defer scanned_symbol_roots.deinit();
    try reachable.ensureTotalCapacity(@intCast(program.program.decls.len));
    try referenced_types.ensureTotalCapacity(@intCast(program.program.decls.len));
    try worklist.ensureTotalCapacity(program.program.decls.len);
    try scanned_symbol_roots.ensureTotalCapacity(@intCast(program.program.decls.len));
    var analysis = ReachabilityAnalysis.init(allocator, prune_known_branches);
    defer analysis.deinit();

    var saw_test = false;
    for (program.program.decls) |decl| {
        switch (decl.*) {
            .test_decl => |test_decl| {
                saw_test = true;
                try collectSyntacticReachableBlock(&callable_index, null, imported_macros, &analysis, null, &reachable, &referenced_types, &worklist, test_decl.body);
            },
            .const_stmt => |const_stmt| {
                if (const_stmt.ty) |ty| try recordReferencedType(&referenced_types, ty);
                try collectSyntacticReachableExpr(&callable_index, null, imported_macros, &analysis, null, &reachable, &referenced_types, &worklist, const_stmt.value);
            },
            .impl_decl => |impl_decl| {
                try recordReferencedType(&referenced_types, impl_decl.target_ty);
                if (impl_decl.trait_name) |tn| try referenced_types.put(tn, {});
                if (impl_decl.trait_name != null) {
                    for (impl_decl.methods) |method| {
                        if (method.* == .func_decl) {
                            const type_name = lowering_rules.concreteTypeName(impl_decl.target_ty) orelse continue;
                            const symbol = try lowering_rules.mangleTraitMethodName(allocator, type_name, impl_decl.trait_name.?, method.func_decl.name);
                            defer allocator.free(symbol);
                            try collectSyntacticReachableBlock(&callable_index, null, imported_macros, &analysis, symbol, &reachable, &referenced_types, &worklist, method.func_decl.body);
                        }
                    }
                }
            },
            .overload_decl => |overload_decl| {
                try recordReferencedType(&referenced_types, overload_decl.target_ty);
                for (overload_decl.methods) |method| {
                    if (method.* == .func_decl) {
                        const type_name = lowering_rules.concreteTypeName(overload_decl.target_ty) orelse continue;
                        const symbol = try lowering_rules.mangleMethodName(allocator, type_name, method.func_decl.name);
                        defer allocator.free(symbol);
                        try collectSyntacticReachableBlock(&callable_index, null, imported_macros, &analysis, symbol, &reachable, &referenced_types, &worklist, method.func_decl.body);
                    }
                }
            },
            else => {},
        }
    }
    if (!saw_test) return;

    var index: usize = 0;
    while (true) {
        while (index < worklist.items.len) : (index += 1) {
            const name = worklist.items[index];
            const fd = callable_index.decls.get(name) orelse continue;
            for (fd.params) |param| {
                try recordReferencedType(&referenced_types, param.ty);
            }
            try recordReferencedType(&referenced_types, fd.ret_ty);
            const prev_facts = analysis.current_facts;
            if (analysis.function_facts.get(name)) |entry| {
                analysis.current_facts = &entry.facts;
            } else {
                analysis.current_facts = null;
            }
            try collectSyntacticReachableBlock(&callable_index, null, imported_macros, &analysis, name, &reachable, &referenced_types, &worklist, fd.body);
            analysis.current_facts = prev_facts;
        }
        const expanded = try expandReachableOverloadMembers(allocator, &callable_index, imported_macros, &analysis, program, &reachable, &referenced_types, &worklist);
        const scanned = try scanReferencedSymbolRoots(&callable_index, null, imported_macros, &analysis, &reachable, &referenced_types, &scanned_symbol_roots, &worklist);
        if (!expanded and !scanned) break;
    }

    if (prune_known_branches) {
        try pruneKnownFalseBranchesInReachableDecls(allocator, program, &analysis, &reachable, &callable_index, null);
    }

    var filtered_decls = std.array_list.Managed(*ast.Node).init(allocator);
    try filtered_decls.ensureTotalCapacity(program.program.decls.len);
    for (program.program.decls) |decl| {
        switch (decl.*) {
            .func_decl => |func_decl| {
                if (func_decl.is_decl_only or reachable.contains(func_decl.name) or isProjectShortcutRetainedHelperName(func_decl.name)) {
                    try filtered_decls.append(decl);
                    if (primary_decls) |decls| try decls.put(decl, {});
                }
            },
            .impl_decl => |impl_decl| {
                if (impl_decl.trait_name != null) {
                    try filtered_decls.append(decl);
                    continue;
                }
                const type_name = lowering_rules.concreteTypeName(impl_decl.target_ty) orelse {
                    try filtered_decls.append(decl);
                    continue;
                };
                var methods = std.array_list.Managed(*ast.Node).init(allocator);
                for (impl_decl.methods) |method| {
                    if (method.* != .func_decl) {
                        try methods.append(method);
                        continue;
                    }
                    const symbol = if (impl_decl.trait_name) |trait_name|
                        try lowering_rules.mangleTraitMethodName(allocator, type_name, trait_name, method.func_decl.name)
                    else
                        try lowering_rules.mangleMethodName(allocator, type_name, method.func_decl.name);
                    if (method.func_decl.is_decl_only or reachable.contains(symbol)) try methods.append(method);
                }
                if (methods.items.len == impl_decl.methods.len) {
                    try filtered_decls.append(decl);
                } else if (methods.items.len > 0) {
                    const pruned = try allocator.create(ast.Node);
                    pruned.* = .{ .impl_decl = .{
                        .trait_name = impl_decl.trait_name,
                        .target_ty = impl_decl.target_ty,
                        .methods = try methods.toOwnedSlice(),
                    } };
                    try filtered_decls.append(pruned);
                }
            },
            .overload_decl => |overload_decl| {
                const type_name = lowering_rules.concreteTypeName(overload_decl.target_ty) orelse {
                    try filtered_decls.append(decl);
                    continue;
                };
                var methods = std.array_list.Managed(*ast.Node).init(allocator);
                for (overload_decl.methods) |method| {
                    if (method.* != .func_decl) {
                        try methods.append(method);
                        continue;
                    }
                    const symbol = try lowering_rules.mangleMethodName(allocator, type_name, method.func_decl.name);
                    if (method.func_decl.is_decl_only or reachable.contains(symbol)) try methods.append(method);
                }
                if (methods.items.len == overload_decl.methods.len) {
                    try filtered_decls.append(decl);
                } else if (methods.items.len > 0) {
                    const pruned = try allocator.create(ast.Node);
                    pruned.* = .{ .overload_decl = .{
                        .target_ty = overload_decl.target_ty,
                        .methods = try methods.toOwnedSlice(),
                    } };
                    try filtered_decls.append(pruned);
                }
            },
            .macro_decl => |macro_decl| {
                if (referenced_types.contains(macro_decl.name)) try filtered_decls.append(decl);
            },
            else => try filtered_decls.append(decl),
        }
    }
    program.program.decls = try filtered_decls.toOwnedSlice();
}

fn pruneUnreachableFilteredTestDecls(
    allocator: std.mem.Allocator,
    program: *ast.Node,
    tc: *const type_checker_mod.TypeChecker,
    test_filter: ?[]const u8,
    force: bool,
) !void {
    if (!force and (test_filter == null or test_filter.?.len == 0)) return;
    if (program.* != .program) return error.InvalidProgram;

    var reachable = std.StringHashMap(void).init(allocator);
    var worklist = std.array_list.Managed([]const u8).init(allocator);
    try reachable.ensureTotalCapacity(@intCast(program.program.decls.len));
    try worklist.ensureTotalCapacity(program.program.decls.len);

    for (program.program.decls) |decl| {
        switch (decl.*) {
            .test_decl => |test_decl| try collectReachableBlock(tc, &reachable, &worklist, test_decl.body),
            .const_stmt => |const_stmt| try collectReachableExpr(tc, &reachable, &worklist, const_stmt.value),
            else => {},
        }
    }

    var index: usize = 0;
    while (index < worklist.items.len) : (index += 1) {
        const name = worklist.items[index];
        const func = tc.funcs.get(name) orelse continue;
        try collectReachableBlock(tc, &reachable, &worklist, func.body);
    }

    var needed_trait_impls = std.StringHashMap(void).init(allocator);
    try needed_trait_impls.ensureTotalCapacity(@intCast(program.program.decls.len));
    for (program.program.decls) |decl| {
        switch (decl.*) {
            .test_decl => |test_decl| try collectNeededTraitImplsBlock(allocator, tc, &needed_trait_impls, test_decl.body),
            .const_stmt => |const_stmt| try collectNeededTraitImplsExpr(allocator, tc, &needed_trait_impls, const_stmt.value),
            .func_decl => |func_decl| {
                if (reachable.contains(func_decl.name)) try collectNeededTraitImplsBlock(allocator, tc, &needed_trait_impls, func_decl.body);
            },
            .impl_decl => |impl_decl| {
                const type_name = lowering_rules.concreteTypeName(impl_decl.target_ty) orelse continue;
                for (impl_decl.methods) |method| {
                    if (method.* != .func_decl) continue;
                    const symbol = if (impl_decl.trait_name) |trait_name|
                        try lowering_rules.mangleTraitMethodName(allocator, type_name, trait_name, method.func_decl.name)
                    else
                        try lowering_rules.mangleMethodName(allocator, type_name, method.func_decl.name);
                    if (reachable.contains(symbol)) try collectNeededTraitImplsBlock(allocator, tc, &needed_trait_impls, method.func_decl.body);
                }
            },
            .overload_decl => |overload_decl| {
                const type_name = lowering_rules.concreteTypeName(overload_decl.target_ty) orelse continue;
                for (overload_decl.methods) |method| {
                    if (method.* != .func_decl) continue;
                    const symbol = try lowering_rules.mangleMethodName(allocator, type_name, method.func_decl.name);
                    if (reachable.contains(symbol)) try collectNeededTraitImplsBlock(allocator, tc, &needed_trait_impls, method.func_decl.body);
                }
            },
            else => {},
        }
    }

    var filtered_decls = std.array_list.Managed(*ast.Node).init(allocator);
    try filtered_decls.ensureTotalCapacity(program.program.decls.len);
    for (program.program.decls) |decl| {
        switch (decl.*) {
            .func_decl => |func_decl| {
                if (func_decl.is_decl_only or reachable.contains(func_decl.name)) try filtered_decls.append(decl);
            },
            .impl_decl => |impl_decl| {
                if (impl_decl.trait_name != null) {
                    const type_name = lowering_rules.concreteTypeName(impl_decl.target_ty) orelse {
                        try filtered_decls.append(decl);
                        continue;
                    };
                    const key = try std.fmt.allocPrint(allocator, "{s}|{s}", .{ impl_decl.trait_name.?, type_name });
                    var keep_impl = needed_trait_impls.contains(key);
                    if (!keep_impl) {
                        for (impl_decl.methods) |method| {
                            if (method.* != .func_decl) continue;
                            const symbol = try lowering_rules.mangleTraitMethodName(allocator, type_name, impl_decl.trait_name.?, method.func_decl.name);
                            if (reachable.contains(symbol)) {
                                keep_impl = true;
                                break;
                            }
                        }
                    }
                    if (keep_impl) try filtered_decls.append(decl);
                    continue;
                }
                const type_name = lowering_rules.concreteTypeName(impl_decl.target_ty) orelse {
                    try filtered_decls.append(decl);
                    continue;
                };

                var methods = std.array_list.Managed(*ast.Node).init(allocator);
                for (impl_decl.methods) |method| {
                    if (method.* != .func_decl) {
                        try methods.append(method);
                        continue;
                    }
                    const symbol = try lowering_rules.mangleMethodName(allocator, type_name, method.func_decl.name);
                    if (method.func_decl.is_decl_only or reachable.contains(symbol)) try methods.append(method);
                }
                if (methods.items.len == impl_decl.methods.len) {
                    try filtered_decls.append(decl);
                } else if (methods.items.len > 0) {
                    const pruned = try allocator.create(ast.Node);
                    pruned.* = .{ .impl_decl = .{
                        .trait_name = null,
                        .target_ty = impl_decl.target_ty,
                        .methods = try methods.toOwnedSlice(),
                    } };
                    try filtered_decls.append(pruned);
                }
            },
            .overload_decl => |overload_decl| {
                const type_name = lowering_rules.concreteTypeName(overload_decl.target_ty) orelse {
                    try filtered_decls.append(decl);
                    continue;
                };
                var methods = std.array_list.Managed(*ast.Node).init(allocator);
                for (overload_decl.methods) |method| {
                    if (method.* != .func_decl) {
                        try methods.append(method);
                        continue;
                    }
                    const symbol = try lowering_rules.mangleMethodName(allocator, type_name, method.func_decl.name);
                    if (method.func_decl.is_decl_only or reachable.contains(symbol)) try methods.append(method);
                }
                if (methods.items.len == overload_decl.methods.len) {
                    try filtered_decls.append(decl);
                } else if (methods.items.len > 0) {
                    const pruned = try allocator.create(ast.Node);
                    pruned.* = .{ .overload_decl = .{
                        .target_ty = overload_decl.target_ty,
                        .methods = try methods.toOwnedSlice(),
                    } };
                    try filtered_decls.append(pruned);
                }
            },
            else => try filtered_decls.append(decl),
        }
    }
    program.program.decls = try filtered_decls.toOwnedSlice();
}

fn pruneUnreachableEntryFunctionDecls(
    allocator: std.mem.Allocator,
    program: *ast.Node,
    tc: *const type_checker_mod.TypeChecker,
    entry_name: []const u8,
) !void {
    if (program.* != .program) return error.InvalidProgram;
    const entry = tc.funcs.get(entry_name) orelse return;

    var reachable = std.StringHashMap(void).init(allocator);
    var worklist = std.array_list.Managed([]const u8).init(allocator);
    try reachable.ensureTotalCapacity(@intCast(program.program.decls.len));
    try worklist.ensureTotalCapacity(program.program.decls.len);

    try reachable.put(entry_name, {});
    try collectReachableBlock(tc, &reachable, &worklist, entry.body);
    for (program.program.decls) |decl| {
        if (decl.* == .const_stmt) try collectReachableExpr(tc, &reachable, &worklist, decl.const_stmt.value);
    }

    var index: usize = 0;
    while (index < worklist.items.len) : (index += 1) {
        const name = worklist.items[index];
        const func = tc.funcs.get(name) orelse continue;
        try collectReachableBlock(tc, &reachable, &worklist, func.body);
    }

    var needed_trait_impls = std.StringHashMap(void).init(allocator);
    try needed_trait_impls.ensureTotalCapacity(@intCast(program.program.decls.len));
    for (program.program.decls) |decl| {
        switch (decl.*) {
            .const_stmt => |const_stmt| try collectNeededTraitImplsExpr(allocator, tc, &needed_trait_impls, const_stmt.value),
            .func_decl => |func_decl| {
                if (reachable.contains(func_decl.name)) try collectNeededTraitImplsBlock(allocator, tc, &needed_trait_impls, func_decl.body);
            },
            .impl_decl => |impl_decl| {
                const type_name = lowering_rules.concreteTypeName(impl_decl.target_ty) orelse continue;
                for (impl_decl.methods) |method| {
                    if (method.* != .func_decl) continue;
                    const symbol = if (impl_decl.trait_name) |trait_name|
                        try lowering_rules.mangleTraitMethodName(allocator, type_name, trait_name, method.func_decl.name)
                    else
                        try lowering_rules.mangleMethodName(allocator, type_name, method.func_decl.name);
                    if (reachable.contains(symbol)) try collectNeededTraitImplsBlock(allocator, tc, &needed_trait_impls, method.func_decl.body);
                }
            },
            .overload_decl => |overload_decl| {
                const type_name = lowering_rules.concreteTypeName(overload_decl.target_ty) orelse continue;
                for (overload_decl.methods) |method| {
                    if (method.* != .func_decl) continue;
                    const symbol = try lowering_rules.mangleMethodName(allocator, type_name, method.func_decl.name);
                    if (reachable.contains(symbol)) try collectNeededTraitImplsBlock(allocator, tc, &needed_trait_impls, method.func_decl.body);
                }
            },
            else => {},
        }
    }

    var filtered_decls = std.array_list.Managed(*ast.Node).init(allocator);
    try filtered_decls.ensureTotalCapacity(program.program.decls.len);
    for (program.program.decls) |decl| {
        switch (decl.*) {
            .func_decl => |func_decl| {
                if (func_decl.is_decl_only or reachable.contains(func_decl.name)) try filtered_decls.append(decl);
            },
            .test_decl => {},
            .impl_decl => |impl_decl| {
                if (impl_decl.trait_name != null) {
                    const type_name = lowering_rules.concreteTypeName(impl_decl.target_ty) orelse {
                        try filtered_decls.append(decl);
                        continue;
                    };
                    const key = try std.fmt.allocPrint(allocator, "{s}|{s}", .{ impl_decl.trait_name.?, type_name });
                    var keep_impl = needed_trait_impls.contains(key);
                    if (!keep_impl) {
                        for (impl_decl.methods) |method| {
                            if (method.* != .func_decl) continue;
                            const symbol = try lowering_rules.mangleTraitMethodName(allocator, type_name, impl_decl.trait_name.?, method.func_decl.name);
                            if (reachable.contains(symbol)) {
                                keep_impl = true;
                                break;
                            }
                        }
                    }
                    if (keep_impl) try filtered_decls.append(decl);
                    continue;
                }
                const type_name = lowering_rules.concreteTypeName(impl_decl.target_ty) orelse {
                    try filtered_decls.append(decl);
                    continue;
                };

                var methods = std.array_list.Managed(*ast.Node).init(allocator);
                for (impl_decl.methods) |method| {
                    if (method.* != .func_decl) {
                        try methods.append(method);
                        continue;
                    }
                    const symbol = try lowering_rules.mangleMethodName(allocator, type_name, method.func_decl.name);
                    if (method.func_decl.is_decl_only or reachable.contains(symbol)) try methods.append(method);
                }
                if (methods.items.len == impl_decl.methods.len) {
                    try filtered_decls.append(decl);
                } else if (methods.items.len > 0) {
                    const pruned = try allocator.create(ast.Node);
                    pruned.* = .{ .impl_decl = .{
                        .trait_name = null,
                        .target_ty = impl_decl.target_ty,
                        .methods = try methods.toOwnedSlice(),
                    } };
                    try filtered_decls.append(pruned);
                }
            },
            .overload_decl => |overload_decl| {
                const type_name = lowering_rules.concreteTypeName(overload_decl.target_ty) orelse {
                    try filtered_decls.append(decl);
                    continue;
                };
                var methods = std.array_list.Managed(*ast.Node).init(allocator);
                for (overload_decl.methods) |method| {
                    if (method.* != .func_decl) {
                        try methods.append(method);
                        continue;
                    }
                    const symbol = try lowering_rules.mangleMethodName(allocator, type_name, method.func_decl.name);
                    if (method.func_decl.is_decl_only or reachable.contains(symbol)) try methods.append(method);
                }
                if (methods.items.len == overload_decl.methods.len) {
                    try filtered_decls.append(decl);
                } else if (methods.items.len > 0) {
                    const pruned = try allocator.create(ast.Node);
                    pruned.* = .{ .overload_decl = .{
                        .target_ty = overload_decl.target_ty,
                        .methods = try methods.toOwnedSlice(),
                    } };
                    try filtered_decls.append(pruned);
                }
            },
            else => try filtered_decls.append(decl),
        }
    }
    program.program.decls = try filtered_decls.toOwnedSlice();
}

pub fn compileSlaToSaString(
    allocator: std.mem.Allocator,
    file: []const u8,
    output_file: ?[]const u8,
    stderr: *std.Io.Writer,
) !?[]const u8 {
    return compileSlaToSaStringWithOptions(allocator, file, output_file, stderr, defaultSlaCompileOptions());
}

/// Shared SLA compilation front-end: the trunk of the Y shared by the SA-text
/// (`compileSlaToSaStringWithOptions`) and SAB (`compileSlaFileToSabWithOptions`)
/// tails. Runs the byte-identical pipeline: read -> source-expand -> parse ->
/// `@import`-expand -> test-filter -> monomorphize -> load-contracts -> type-check ->
/// primary-decl filter.
///
/// `mono` and `tc` are caller-owned: the caller must `init`/`deinit` them (and
/// keep them alive across its tail codegen, which reads back from them). On any
/// front-end failure the diagnostic is printed and `null` is returned. On success
/// the type-checked, primary-decl-filtered program is returned.
fn runSlaFrontend(
    allocator: std.mem.Allocator,
    file: []const u8,
    mono: *monomorphizer_mod.Monomorphizer,
    tc: *type_checker_mod.TypeChecker,
    options: SlaCompileOptions,
    stderr: *std.Io.Writer,
    profile: bool,
    closure_out: ?*std.array_list.Managed([]const u8),
) !?*ast.Node {
    var stage_start = sio.nanoTimestamp();
    const raw_content = sio.cwd().readFileAlloc(allocator, file, 16 * 1024 * 1024) catch |err| {
        try stderr.print("Error: failed to read file {s}: {}\n", .{ file, err });
        return null;
    };
    slaProfileStage(stderr, profile, "read source", stage_start);

    // Target-conditional declarations (C-upper) materialize here, on the
    // shared trunk, before tuple expansion and parsing: both the SAB and
    // the SA-text tail consume the same selected variant, and neither the
    // parser nor the checker ever sees a conditional block.
    stage_start = sio.nanoTimestamp();
    const content = decl_materialize.materialize(allocator, raw_content, options.decl_target) catch |err| {
        try stderr.print("Target Declaration Error: failed to materialize target-conditional declarations in {s}: {}\n", .{ file, err });
        return null;
    };
    slaProfileStage(stderr, profile, "decl materialize", stage_start);

    stage_start = sio.nanoTimestamp();
    const expanded_content = source_expand.expandForModulePath(allocator, file, content) catch |err| {
        try stderr.print("Macro Expansion Error: failed to expand tuple templates in {s}: {}\n", .{ file, err });
        return null;
    };
    slaProfileStage(stderr, profile, "source expand", stage_start);

    stage_start = sio.nanoTimestamp();
    const sla_base_dir = std.fs.path.dirname(file) orelse ".";
    // Task 112 (B): every artifact-emitting root parse materializes @test bodies.
    // The old build/check condition skipped them, hollowing emitted @test decls to
    // a header + empty body (false green). codegen.genTestDecl now refuses any
    // empty body at emission (C).
    const parse_test_bodies = true;
    var p = parser_mod.Parser.initWithDirAndOptions(allocator, expanded_content, sla_base_dir, .{
        .parse_test_bodies = parse_test_bodies,
    });
    const prog = p.parseProgram() catch |err| {
        if (p.prescan_import_failure) |failed_import| {
            try stderr.print("Import Error: failed to resolve @import modules: FileNotFound: {s}\n", .{failed_import});
            return null;
        }
        try p.printDiagnostic(stderr, file, err);
        return null;
    };
    slaProfileStage(stderr, profile, "parse", stage_start);

    stage_start = sio.nanoTimestamp();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    var import_modules = if (options.load_reachable_imported_bodies_from_registry)
        SlaModuleTable.initWithParserOptions(allocator, .{
            .parse_function_bodies = false,
            .parse_macro_bodies = false,
            .parse_test_bodies = true,
            .prescan_sla_import_types = false,
        })
    else
        SlaModuleTable.initWithParserOptions(allocator, .{
            .parse_test_bodies = true,
            .prescan_sla_import_types = false,
        });
    import_modules.decl_target = options.decl_target;
    defer import_modules.deinit();
    var root_import_groups = std.array_list.Managed(SlaResolvedImportGroup).init(allocator);
    defer root_import_groups.deinit();
    var contract_imports = std.array_list.Managed(ResolvedImport).init(allocator);
    defer contract_imports.deinit();
    const expanded_prog = expandSlaImportsWithModuleTableUsingContractTypeChecker(allocator, prog, file, &primary_decls, .{
        .prune_for_test_codegen = options.prune_for_test_codegen,
        .test_filter = options.test_filter,
        .imported_bodies_decl_only = options.load_reachable_imported_bodies_from_registry,
        .load_reachable_imported_bodies_from_registry = options.load_reachable_imported_bodies_from_registry,
        .decl_target = options.decl_target,
        .no_cache = options.no_cache,
    }, &import_modules, &root_import_groups, &contract_imports, if (options.prune_for_test_codegen) tc else null) catch |err| {
        if (p.prescan_import_failure) |failed_import| {
            try stderr.print("Import Error: failed to resolve @import modules: FileNotFound: {s}\n", .{failed_import});
            return null;
        }
        try stderr.print("Import Error: failed to expand @import SLA sources: {}\n", .{err});
        return null;
    };
    slaProfileStage(stderr, profile, "import expand", stage_start);

    // Goroutine syntax batch: desugar `defer` into snapshot lets and
    // exit-path call copies before monomorphization, so no later
    // stage ever sees a defer_stmt.
    stage_start = sio.nanoTimestamp();
    var defer_desugarer = defer_desugar.Desugarer.init(allocator);
    defer_desugarer.text_exits = tc.check_text_outputs;
    defer_desugarer.desugarProgram(expanded_prog) catch |err| {
        try stderr.print("Defer Desugar Error: {s} ({})\n", .{ defer_desugarer.errorMessage(), err });
        return null;
    };
    slaProfileStage(stderr, profile, "defer desugar", stage_start);

    stage_start = sio.nanoTimestamp();
    pruneTestsByFilter(allocator, expanded_prog, options.test_filter) catch |err| {
        try stderr.print("Test Filter Error: failed to prune @test declarations: {}\n", .{err});
        return null;
    };
    slaProfileStage(stderr, profile, "test filter prune", stage_start);

    stage_start = sio.nanoTimestamp();
    var specialized_primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const specialized_prog = mono.monomorphize(expanded_prog, &primary_decls, &specialized_primary_decls) catch |err| {
        if (err == error.GenericOverloadConflict) {
            if (mono.genericOverloadConflictName()) |name| {
                try stderr.print("Monomorphization Error: generic function `{s}` shares its name with another function declaration; generic templates do not participate in overloading, so a name with a generic template must stand alone (error.GenericOverloadConflict)\n", .{name});
            } else {
                try stderr.print("Monomorphization Error: generic function name conflicts with another function declaration (generic templates do not participate in overloading) (error.GenericOverloadConflict)\n", .{});
            }
            return null;
        }
        if (err == error.TemplateNotFound) {
            if (mono.missingTemplateName()) |name| {
                try stderr.print("Monomorphization Error: failed to specialize generics: {}: {s}\n", .{ err, name });
            } else {
                try stderr.print("Monomorphization Error: failed to specialize generics: {}\n", .{err});
            }
        } else {
            try stderr.print("Monomorphization Error: failed to specialize generics: {}\n", .{err});
        }
        return null;
    };
    slaProfileStage(stderr, profile, "monomorphize", stage_start);

    stage_start = sio.nanoTimestamp();
    if (!options.prune_for_test_codegen) {
        loadImportedContractsFromResolvedImportsForTarget(tc, allocator, contract_imports.items, options.decl_target, options.no_cache) catch |err| {
            try stderr.print("Import Error: failed to load @import contracts: {}\n", .{err});
            return null;
        };
    }
    slaProfileStage(stderr, profile, "load contracts", stage_start);

    stage_start = sio.nanoTimestamp();
    registerImportedFunctionAliasesFromResolvedImports(tc, allocator, root_import_groups.items, &import_modules) catch |err| {
        try stderr.print("Import Error: failed to register @import function aliases: {}\n", .{err});
        return null;
    };
    slaProfileStage(stderr, profile, "import aliases", stage_start);

    if (options.prune_for_test_codegen) {
        stage_start = sio.nanoTimestamp();
        pruneUnreachableTestFunctionDeclsBeforeTypeCheck(allocator, specialized_prog, &tc.imported_macros, &specialized_primary_decls, true, true) catch |err| {
            try stderr.print("Test Filter Error: failed to prune unreachable functions before type checking: {}\n", .{err});
            return null;
        };
        slaProfileStage(stderr, profile, "pre-typecheck reachable decl filter", stage_start);
    }

    stage_start = sio.nanoTimestamp();
    tc.checkProgram(specialized_prog) catch |err| {
        try stderr.print("Type Check Error: failed to verify types: {s} ({})\n", .{ tc.last_error, err });
        return null;
    };
    slaProfileStage(stderr, profile, "type check", stage_start);

    // DEF-SAB-AUDIT (form A'): dual-backend registration audit on
    // the just-checked program, before syntax lowering rewrites
    // it. Every hardcoded-class call is looked up in the
    // probe-built registration registry (src/sab_audit_registry
    // .zig). A registration missing on the production backend
    // (SAB) is a hard error, listed in full above the failure —
    // never a reroute through the text backend. Registrations
    // missing only on the text mirror are mirror-distortion
    // findings and do not block (SA text is the teaching/debug
    // mirror; SAB is the production path).
    //
    // Print policy: the audit RUNS on every compile, but the
    // per-finding listing is diagnostics output. It is printed
    // when the compile fails the audit (full list above the
    // failure) or when SLA_SAB_AUDIT_REPORT=1 explicitly asks
    // for the report; a compile with no hard findings otherwise
    // leaves the diagnostics channel silent, so non-blocking
    // mirror/unprobed findings never pollute a successful
    // compile's stderr. The standalone audit driver
    // (src/sab_audit_driver.zig) always prints every finding.
    {
        const audit_result = sab_audit.auditProgram(allocator, tc, specialized_prog, .production) catch |err| {
            try stderr.print("SAB Audit Error: audit failed: {}\n", .{err});
            return null;
        };
        var audit_hard: usize = 0;
        for (audit_result.findings) |finding| {
            if (finding.severity == .hard) audit_hard += 1;
        }
        if (audit_hard > 0 or sabAuditReportEnabled(allocator)) {
            for (audit_result.findings) |finding| {
                try stderr.print("SAB Audit: {s} ({s}) backend={s} severity={s}: {s}\n", .{
                    finding.symbol,
                    finding.class,
                    if (finding.backend) |be| @tagName(be) else "-",
                    @tagName(finding.severity),
                    finding.signature,
                });
            }
        }
        if (audit_hard > 0) {
            try stderr.print("SAB Audit Error: {d} missing backend registration(s); full list above\n", .{audit_hard});
            return null;
        }
    }

    // Goroutine syntax batch: lower go/chan/select constructs into
    // plain SLA now that the checker has validated them, so both
    // codegens only see let bindings and extern calls.
    stage_start = sio.nanoTimestamp();
    var syntax_lowerer = syntax_lowering.Lowerer.init(allocator, tc);
    syntax_lowerer.lowerProgram(specialized_prog) catch |err| {
        try stderr.print("Syntax Lowering Error: {s} ({})\n", .{ syntax_lowerer.errorMessage(), err });
        return null;
    };
    // Decls synthesized by the lowering (slot-view structs,
    // head-word helper fns) are not in the primary set; keep them
    // or the filter below drops their bodies before codegen.
    for (syntax_lowerer.synthesizedDecls()) |synth_decl| {
        specialized_primary_decls.put(synth_decl, {}) catch |err| {
            try stderr.print("Syntax Lowering Error: failed to keep synthesized decl ({})\n", .{err});
            return null;
        };
    }
    slaProfileStage(stderr, profile, "syntax lowering", stage_start);

    // Cooperative goroutine lowering (build-wasm only): rewrite the
    // spawn closure into heap-frame state machines driven by the
    // cooperative runtime. Runs on the same lowered tree, so both
    // codegens consume it unchanged; off for every other command.
    if (options.goroutine_coop) {
        stage_start = sio.nanoTimestamp();
        var coop = coop_lowering.CoopTransformer.init(allocator, tc);
        coop.transformProgram(specialized_prog) catch |err| {
            try stderr.print("Coop Lowering Error: {s} ({})\n", .{ coop.err_msg orelse "unknown", err });
            return null;
        };
        for (coop.synthesizedDecls()) |synth_decl| {
            specialized_primary_decls.put(synth_decl, {}) catch |err| {
                try stderr.print("Coop Lowering Error: failed to keep synthesized decl ({})\n", .{err});
                return null;
            };
        }
        slaProfileStage(stderr, profile, "coop lowering", stage_start);
    }

    // Filter specialized_prog to only include primary declarations
    stage_start = sio.nanoTimestamp();
    var filtered_decls = std.array_list.Managed(*ast.Node).init(allocator);
    try filtered_decls.ensureTotalCapacity(specialized_prog.program.decls.len);
    for (specialized_prog.program.decls) |decl| {
        if (specialized_primary_decls.contains(decl)) {
            try filtered_decls.append(decl);
        }
    }
    specialized_prog.program.decls = try filtered_decls.toOwnedSlice();
    slaProfileStage(stderr, profile, "primary decl filter", stage_start);

    // Report the full dependency closure (root + every module the import
    // expansion touched + contract files) so callers can fingerprint the
    // compilation for the freshness gate.
    if (closure_out) |out| {
        try out.append(try allocator.dupe(u8, file));
        var module_it = import_modules.modules.keyIterator();
        while (module_it.next()) |key| {
            try out.append(try allocator.dupe(u8, key.*));
        }
        for (contract_imports.items) |contract_import| {
            try out.append(try allocator.dupe(u8, contract_import.path));
        }
        // A workspace manifest can redirect how import specifiers resolve;
        // fingerprint it too when it sits next to the root source.
        if (std.fs.path.dirname(file)) |dir| {
            try out.append(try std.fs.path.join(allocator, &.{ dir, "sa.mod" }));
        } else {
            try out.append(try allocator.dupe(u8, "sa.mod"));
        }
    }

    return specialized_prog;
}

pub fn compileSlaToSaStringWithOptions(
    allocator: std.mem.Allocator,
    file: []const u8,
    output_file: ?[]const u8,
    stderr: *std.Io.Writer,
    options: SlaCompileOptions,
) !?[]const u8 {
    const profile = slaProfileEnabled(allocator);

    if (plugin_freshness.tryLoadFreshArtifact(allocator, file, .sa_text, options, output_file)) |cached| {
        if (profile) stderr.print("[sla-profile] freshness gate: hit, front-end skipped\n", .{}) catch {};
        return cached;
    }

    var mono = monomorphizer_mod.Monomorphizer.init(allocator);
    defer mono.deinit();
    var tc = type_checker_mod.TypeChecker.init(allocator);
    tc.check_text_outputs = true;
    defer tc.deinit();
    var closure = std.array_list.Managed([]const u8).init(allocator);
    defer closure.deinit();

    const specialized_prog = (try runSlaFrontend(allocator, file, &mono, &tc, options, stderr, profile, &closure)) orelse return null;

    var stage_start = sio.nanoTimestamp();
    rewriteProgramImportsForOutput(allocator, specialized_prog, file, output_file) catch |err| {
        try stderr.print("Import Error: failed to rewrite @import paths for output: {}\n", .{err});
        return null;
    };
    slaProfileStage(stderr, profile, "rewrite imports", stage_start);

    stage_start = sio.nanoTimestamp();
    var cg = codegen_mod.Codegen.init(allocator, &tc);
    defer cg.deinit();

    const sa_code = cg.generate(specialized_prog) catch |err| {
        try stderr.print("Codegen Error: failed to generate SA code: {}\n", .{err});
        // DEF-deep-copy: surface a named diagnostic recorded by the
        // code generator (e.g. an UncloneableCopy refusal) alongside
        // the generic error.
        if (tc.codegen_diag.len > 0) try stderr.print("{s}\n", .{tc.codegen_diag});
        // NOTE(Zig 0.17): `@errorReturnTrace()` now yields `std.lang.StackTrace`,
        // which `std.debug.dumpStackTrace` no longer accepts; dump the current
        // trace instead (still inside the error path).
        if (@errorReturnTrace()) |_| std.debug.dumpCurrentStackTrace(.{});
        return null;
    };
    slaProfileStage(stderr, profile, "sa codegen", stage_start);
    plugin_freshness.storeFreshArtifact(allocator, file, .sa_text, options, output_file, closure.items, sa_code) catch {};
    return sa_code;
}

fn compileSlaFileToSa(
    allocator: std.mem.Allocator,
    file: []const u8,
    output_file: ?[]const u8,
    stderr: *std.Io.Writer,
) !?[]const u8 {
    return compileSlaToSaString(allocator, file, output_file, stderr);
}

pub fn resolveWorkspaceSourcePath(
    allocator: std.mem.Allocator,
    stderr: *std.Io.Writer,
    package_name: ?[]const u8,
) !?[]u8 {
    var resolution = sla_workspace.resolveFromCurrentDir(allocator, .{ .request = package_name }) catch |err| switch (err) {
        error.FileNotFound => {
            try stderr.writeAll("Error: missing file argument and no workspace source could be resolved from the current directory\n");
            return null;
        },
        error.UnknownPackage => {
            try stderr.print("Error: unknown workspace package: {s}\n", .{package_name orelse ""});
            return null;
        },
        error.MissingDefaultMember => {
            try stderr.writeAll("Error: workspace has no resolvable default member; pass -p/--package or run inside a member directory\n");
            return null;
        },
        error.InvalidFormat => {
            try stderr.writeAll("Error: failed to parse workspace sa.mod\n");
            return null;
        },
        else => return err,
    };
    defer resolution.deinit(allocator);

    return sla_workspace.selectedSourcePath(allocator, &resolution) catch |err| switch (err) {
        error.FileNotFound => {
            try stderr.writeAll("Error: workspace member has no src/main.sla or main.sla entry source\n");
            return null;
        },
        else => return err,
    };
}

pub fn resolveSlaInputFile(
    allocator: std.mem.Allocator,
    stderr: *std.Io.Writer,
    options: SlaCliOptions,
) !?[]u8 {
    if (options.source_file) |file| {
        const duped = try allocator.dupe(u8, file);
        return duped;
    }
    return resolveWorkspaceSourcePath(allocator, stderr, options.package_name);
}

pub fn compileSlaFileToSab(
    allocator: std.mem.Allocator,
    file: []const u8,
    output_file: []const u8,
    stderr: *std.Io.Writer,
) !?[]u8 {
    return compileSlaFileToSabWithOptions(allocator, file, output_file, stderr, defaultSlaCompileOptions());
}

pub fn compileSlaFileToSabWithOptions(
    allocator: std.mem.Allocator,
    file: []const u8,
    output_file: []const u8,
    stderr: *std.Io.Writer,
    options: SlaCompileOptions,
) !?[]u8 {
    // output_file is kept for API stability; the SAB-direct pipeline manages
    // its own cache paths and returns bytes (no SA-text fallback output).
    _ = output_file;
    const profile = slaProfileEnabled(allocator);

    if (plugin_freshness.tryLoadFreshArtifact(allocator, file, .sab, options, null)) |cached| {
        if (profile) stderr.print("[sla-profile] freshness gate: hit, front-end skipped\n", .{}) catch {};
        return cached;
    }

    var mono = monomorphizer_mod.Monomorphizer.init(allocator);
    defer mono.deinit();
    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    var closure = std.array_list.Managed([]const u8).init(allocator);
    defer closure.deinit();

    const specialized_prog = (try runSlaFrontend(allocator, file, &mono, &tc, options, stderr, profile, &closure)) orelse return null;

    var stage_start = sio.nanoTimestamp();
    if (options.prune_for_test_codegen) {
        pruneUnreachableTestFunctionDeclsBeforeTypeCheck(allocator, specialized_prog, &tc.imported_macros, null, true, false) catch |err| {
            try stderr.print("Test Filter Error: failed to prune syntactic unreachable declarations after type checking: {}\n", .{err});
            return null;
        };
    }
    slaProfileStage(stderr, profile, "post-typecheck syntactic reachable decl filter", stage_start);

    stage_start = sio.nanoTimestamp();
    pruneUnreachableFilteredTestDecls(allocator, specialized_prog, &tc, options.test_filter, options.prune_for_test_codegen) catch |err| {
        try stderr.print("Test Filter Error: failed to prune unreachable declarations: {}\n", .{err});
        return null;
    };
    slaProfileStage(stderr, profile, "reachable decl filter", stage_start);

    stage_start = sio.nanoTimestamp();
    if (options.prune_for_entry_function) |entry_name| {
        pruneUnreachableEntryFunctionDecls(allocator, specialized_prog, &tc, entry_name) catch |err| {
            try stderr.print("Reachability Error: failed to prune unreachable executable declarations: {}\n", .{err});
            return null;
        };
    }
    slaProfileStage(stderr, profile, "entry reachable decl filter", stage_start);

    stage_start = sio.nanoTimestamp();
    // SAB-H1-ENROL: thread the compilation target into the SAB std
    // loader and collect the std source files it consumed, so the
    // freshness closure below covers the SAB std dependency graph —
    // not only the front-end import closure — and a std source change
    // invalidates the cached artifact (condition 5).
    var sab_std_deps = std.array_list.Managed([]const u8).init(allocator);
    defer {
        for (sab_std_deps.items) |path| allocator.free(path);
        sab_std_deps.deinit();
    }
    const sab_bytes = sab_codegen_mod.generateWithTarget(allocator, &tc, specialized_prog, options.decl_target, &sab_std_deps) catch |err| {
        slaProfileStage(stderr, profile, "sab direct codegen", stage_start);
        switch (err) {
            error.OutOfMemory => return err,
            else => {
                try stderr.print("SAB Error: direct SLA-to-SAB lowering failed: {}\n", .{err});
                // DEF-deep-copy: surface a named diagnostic recorded
                // by the code generator (e.g. an UncloneableCopy
                // refusal) alongside the generic error.
                if (tc.codegen_diag.len > 0) try stderr.print("{s}\n", .{tc.codegen_diag});
                return null;
            },
        }
    };
    slaProfileStage(stderr, profile, "sab direct codegen", stage_start);
    // SAB-H1-ENROL: extend the recorded closure with the SAB std deps
    // (storeFreshArtifact dedups and fingerprints file contents, so a
    // changed std source — e.g. mem.sa behind vec.sa — now invalidates
    // the cached SAB on the next invocation).
    for (sab_std_deps.items) |path| {
        closure.append(allocator.dupe(u8, path) catch continue) catch {};
    }
    plugin_freshness.storeFreshArtifact(allocator, file, .sab, options, null, closure.items, sab_bytes) catch {};
    return sab_bytes;
}

pub fn compileSlaFileToSabOrSa(
    allocator: std.mem.Allocator,
    file: []const u8,
    output_file: []const u8,
    stderr: *std.Io.Writer,
) !?[]u8 {
    return compileSlaFileToSab(allocator, file, output_file, stderr);
}

pub fn maybeWriteSiblingSab(
    allocator: std.mem.Allocator,
    file: []const u8,
    stderr: *std.Io.Writer,
) !void {
    const sab_out = try defaultOutputPath(allocator, file, ".sla", ".sab");
    const sab_bytes = (try compileSlaFileToSabOrSa(allocator, file, sab_out, stderr)) orelse return error.InvalidFormat;
    try sio.cwd().writeFile(.{ .sub_path = sab_out, .data = sab_bytes });
}

pub const CompiledTestInput = struct {
    path: []const u8,
    delete_after: bool = false,
};

fn sabAuditReportEnabled(allocator: std.mem.Allocator) bool {
    const value = sio.getEnvVarOwned(allocator, "SLA_SAB_AUDIT_REPORT") catch return false;
    defer allocator.free(value);
    return value.len != 0 and !std.mem.eql(u8, value, "0") and !std.mem.eql(u8, value, "false") and !std.mem.eql(u8, value, "no");
}

fn keepGeneratedSaTestInput(allocator: std.mem.Allocator) bool {
    const value = sio.getEnvVarOwned(allocator, "SLA_KEEP_TEST_SA") catch return false;
    defer allocator.free(value);
    return value.len != 0 and !std.mem.eql(u8, value, "0") and !std.mem.eql(u8, value, "false") and !std.mem.eql(u8, value, "no");
}

pub fn compileSlaSabTestInput(
    allocator: std.mem.Allocator,
    file: []const u8,
    stderr: *std.Io.Writer,
    extra_args: []const []const u8,
    emit_sab_file: bool,
    no_cache: bool,
) !?CompiledTestInput {
    const sab_out = try managedSabTestPath(allocator, file, extra_args);
    const sab_bytes = (try compileSlaFileToSabWithOptions(allocator, file, sab_out, stderr, .{
        .test_filter = saTestFilterFromArgs(extra_args),
        .prune_for_test_codegen = true,
        .load_reachable_imported_bodies_from_registry = true,
        // `--no-cache` for one invocation: the pre-source parse (the
        // caller passes noCacheFor) plus any post-source occurrence in
        // the passthrough. Checking only the passthrough drops a
        // pre-source flag: `parseSlaCliOptionsFrom` consumes it into
        // options.no_cache, so it never appears in extra_args (face-B
        // poison discriminator, DM 32996).
        .no_cache = no_cache or plugin_cli.hasNoCacheArg(extra_args),
    })) orelse return null;
    if (!try writeSabFile(allocator, sab_out, sab_bytes, stderr)) return null;
    if (emit_sab_file) {
        maybeWriteSiblingSab(allocator, file, stderr) catch |err| {
            try stderr.print("File Error: failed to emit sibling SAB for {s}: {}\n", .{ file, err });
            return null;
        };
    }
    return .{ .path = sab_out };
}

pub fn compileSlaSaTestInput(
    allocator: std.mem.Allocator,
    file: []const u8,
    stderr: *std.Io.Writer,
    extra_args: []const []const u8,
    emit_sab_file: bool,
    no_cache: bool,
) !?CompiledTestInput {
    const sa_out = if (std.mem.endsWith(u8, file, ".sla"))
        try std.fmt.allocPrint(allocator, "{s}.test.sa", .{file[0 .. file.len - 4]})
    else
        try std.fmt.allocPrint(allocator, "{s}.test.sa", .{file});

    const sa_code = (try compileSlaToSaStringWithOptions(allocator, file, sa_out, stderr, .{
        .test_filter = saTestFilterFromArgs(extra_args),
        .prune_for_test_codegen = true,
        .load_reachable_imported_bodies_from_registry = true,
        // Same pre-source/post-source combination as the SAB test
        // input above (DM 32996): a pre-source `--no-cache` is
        // consumed by the CLI parse and never reaches extra_args.
        .no_cache = no_cache or plugin_cli.hasNoCacheArg(extra_args),
    })) orelse return null;

    sio.cwd().writeFile(.{ .sub_path = sa_out, .data = sa_code }) catch |err| {
        try stderr.print("File Error: failed to write {s}: {}\n", .{ sa_out, err });
        return null;
    };
    if (emit_sab_file) {
        maybeWriteSiblingSab(allocator, file, stderr) catch |err| {
            try stderr.print("File Error: failed to emit sibling SAB for {s}: {}\n", .{ file, err });
            return null;
        };
    }
    return .{ .path = sa_out, .delete_after = !keepGeneratedSaTestInput(allocator) };
}
