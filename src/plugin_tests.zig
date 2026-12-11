// Auto-split from plugin.zig: all plugin-level unit tests + test helpers.
// Prelude replicates the facade's module imports and symbol aliases so the
// moved tests resolve exactly as they did in plugin.zig.

const std = @import("std");
const sio = @import("sio");
const plugin_api = @import("plugin_api");
const ast = @import("ast.zig");
const parser_mod = @import("parser.zig");
const monomorphizer_mod = @import("monomorphizer.zig");
const type_checker_mod = @import("type_checker.zig");
const codegen_mod = @import("codegen.zig");
const sab_codegen_mod = @import("sab_codegen.zig");
const contract_parser = @import("contract_parser.zig");
const stability_metadata = @import("stability_metadata.zig");
const source_expand = @import("source_expand.zig");
const sla_workspace = @import("workspace.zig");
const lowering_rules = @import("lowering_rules.zig");
const control_flow_rules = @import("control_flow_rules.zig");
const sci_bridge = @import("sci_bridge");
pub const handler_bridge = @import("handler_bridge.zig");
const plugin_handler = @import("plugin_handler.zig");
const plugin_skills = @import("plugin_skills.zig");
const plugin_cli = @import("plugin_cli.zig");
const plugin_sab_paths = @import("plugin_sab_paths.zig");
const SlaHandlerStateFieldAbi = plugin_handler.SlaHandlerStateFieldAbi;
const SlaCompileHandlerOptionsAbi = plugin_handler.SlaCompileHandlerOptionsAbi;
const SlaCompileHandlerResultAbi = plugin_handler.SlaCompileHandlerResultAbi;
const sla_compile_handler = plugin_handler.sla_compile_handler;
const sla_compile_handler_result_free = plugin_handler.sla_compile_handler_result_free;
const TestBackend = plugin_cli.TestBackend;
const SlaCliOptions = plugin_cli.SlaCliOptions;
const isHelpArg = plugin_cli.isHelpArg;
const parseTestBackendFromArgs = plugin_cli.parseTestBackendFromArgs;
const appendSaTestPassthrough = plugin_cli.appendSaTestPassthrough;
const appendDefaultJobsAuto = plugin_cli.appendDefaultJobsAuto;
const runSlaSkillsCommand = plugin_cli.runSlaSkillsCommand;
const runSlaInitCommand = plugin_cli.runSlaInitCommand;
const runSlaStabilityCommand = plugin_cli.runSlaStabilityCommand;
const writeCommandHelp = plugin_cli.writeCommandHelp;
const parseSlaCliOptionsFrom = plugin_cli.parseSlaCliOptionsFrom;
const parseSlaCliOptions = plugin_cli.parseSlaCliOptions;
const hasNoCacheArg = plugin_cli.hasNoCacheArg;
const hasJsonArg = plugin_cli.hasJsonArg;
const hasErrorFormatJsonArg = plugin_cli.hasErrorFormatJsonArg;
const saTestFilterFromArgs = plugin_cli.saTestFilterFromArgs;
const defaultOutputPath = plugin_sab_paths.defaultOutputPath;
const managedSabPath = plugin_sab_paths.managedSabPath;
const managedSabTestPath = plugin_sab_paths.managedSabTestPath;
const writeSabFile = plugin_sab_paths.writeSabFile;
const writeManagedSab = plugin_sab_paths.writeManagedSab;
const parseOutFileArg = plugin_sab_paths.parseOutFileArg;
const parseSabOutFileArg = plugin_sab_paths.parseSabOutFileArg;
const hasEmitSabArg = plugin_sab_paths.hasEmitSabArg;
const appendSabWorkspacePassthrough = plugin_sab_paths.appendSabWorkspacePassthrough;
const virtualSaPathForSabOutput = plugin_sab_paths.virtualSaPathForSabOutput;
const sabSaStdRoot = plugin_sab_paths.sabSaStdRoot;
const sabProjectRoot = plugin_sab_paths.sabProjectRoot;
const plugin_imports = @import("plugin_imports.zig");
const max_import_bytes = plugin_imports.max_import_bytes;
const ResolvedImport = plugin_imports.ResolvedImport;
const ResolvedModuleImport = plugin_imports.ResolvedModuleImport;
const moduleNamespaceFromImportPath = plugin_imports.moduleNamespaceFromImportPath;
const moduleNamespaceMatchesImportPath = plugin_imports.moduleNamespaceMatchesImportPath;
const ImportedMangledSymbol = plugin_imports.ImportedMangledSymbol;
const splitImportedMangledSymbol = plugin_imports.splitImportedMangledSymbol;
const stringSliceLessThan = plugin_imports.stringSliceLessThan;
const resolvedImportLessThan = plugin_imports.resolvedImportLessThan;
const isGlobImportPath = plugin_imports.isGlobImportPath;
const globNameMatches = plugin_imports.globNameMatches;
const isSaStdImport = plugin_imports.isSaStdImport;
const isSlaStdImport = plugin_imports.isSlaStdImport;
const readImportFileIfExistsWithOutputPath = plugin_imports.readImportFileIfExistsWithOutputPath;
const readImportFileIfExists = plugin_imports.readImportFileIfExists;
const readImportFromRoot = plugin_imports.readImportFromRoot;
const resolveSaStdImport = plugin_imports.resolveSaStdImport;
const resolveSlaStdImport = plugin_imports.resolveSlaStdImport;
const resolveImportFile = plugin_imports.resolveImportFile;
const appendResolvedImportFiles = plugin_imports.appendResolvedImportFiles;
const resolveImportFiles = plugin_imports.resolveImportFiles;
const importPathFromLine = plugin_imports.importPathFromLine;
const expandedSourceMayContainImports = plugin_imports.expandedSourceMayContainImports;
const plugin_import_expand = @import("plugin_import_expand.zig");
const appendModuleDeclsSelective = plugin_import_expand.appendModuleDeclsSelective;
const expandSlaImports = plugin_import_expand.expandSlaImports;
const expandSlaImportsWithModuleTable = plugin_import_expand.expandSlaImportsWithModuleTable;
const expandSlaImportsWithModuleTableUsingContractTypeChecker = plugin_import_expand.expandSlaImportsWithModuleTableUsingContractTypeChecker;
const loadImportedContracts = plugin_import_expand.loadImportedContracts;
const loadImportedContractsFromResolvedImports = plugin_import_expand.loadImportedContractsFromResolvedImports;
const registerImportedFunctionAliases = plugin_import_expand.registerImportedFunctionAliases;
const registerImportedFunctionAliasesFromResolvedImports = plugin_import_expand.registerImportedFunctionAliasesFromResolvedImports;
const plugin_imported_macros = @import("plugin_imported_macros.zig");
const expandedSourceMayContainImportedMacros = plugin_imported_macros.expandedSourceMayContainImportedMacros;
const macroParamName = plugin_imported_macros.macroParamName;
const isLeadingOutputMacroParam = plugin_imported_macros.isLeadingOutputMacroParam;
const macroParamIndex = plugin_imported_macros.macroParamIndex;
const markBorrowedParam = plugin_imported_macros.markBorrowedParam;
const markDirectBorrowedMacroParams = plugin_imported_macros.markDirectBorrowedMacroParams;
const markDirectAddressSlotMacroParams = plugin_imported_macros.markDirectAddressSlotMacroParams;
const markExpandedImportedMacroParamMasks = plugin_imported_macros.markExpandedImportedMacroParamMasks;
const importedMacroCalleeName = plugin_imported_macros.importedMacroCalleeName;
const appendUniqueDirectCallee = plugin_imported_macros.appendUniqueDirectCallee;
const collectDirectSlaMacroCallees = plugin_imported_macros.collectDirectSlaMacroCallees;
const appendExpandedImportedMacroDirectCallees = plugin_imported_macros.appendExpandedImportedMacroDirectCallees;
const loadImportedMacrosFromExpandedSource = plugin_imported_macros.loadImportedMacrosFromExpandedSource;
const loadImportedMacros = plugin_imported_macros.loadImportedMacros;
const plugin_module_table = @import("plugin_module_table.zig");
const SlaModuleExports = plugin_module_table.SlaModuleExports;
const SlaModule = plugin_module_table.SlaModule;
const SlaImportExpansionOptions = plugin_module_table.SlaImportExpansionOptions;
const SlaResolvedImportGroup = plugin_module_table.SlaResolvedImportGroup;
const SlaModuleTable = plugin_module_table.SlaModuleTable;
const plugin_reachability = @import("plugin_reachability.zig");
const SlaCallableIndex = plugin_reachability.SlaCallableIndex;
const SyntacticFactSet = plugin_reachability.SyntacticFactSet;
const fieldFactKeyMatchesName = plugin_reachability.fieldFactKeyMatchesName;
const FunctionSyntacticFacts = plugin_reachability.FunctionSyntacticFacts;
const ReachabilityAnalysis = plugin_reachability.ReachabilityAnalysis;
const ReachabilitySession = plugin_reachability.ReachabilitySession;
const literalHasNoImportKeyword = plugin_reachability.literalHasNoImportKeyword;
const nodeIsNoImportSource = plugin_reachability.nodeIsNoImportSource;
const nodeIsZeroImportScan = plugin_reachability.nodeIsZeroImportScan;
const evalSyntacticInt = plugin_reachability.evalSyntacticInt;
const evalSyntacticBool = plugin_reachability.evalSyntacticBool;
const buildCallFactsForDecl = plugin_reachability.buildCallFactsForDecl;
const syntacticFuncDeclForCall = plugin_reachability.syntacticFuncDeclForCall;
const moduleQualifiedCallableForCaller = plugin_reachability.moduleQualifiedCallableForCaller;
const syntacticFuncDeclForCallFromCaller = plugin_reachability.syntacticFuncDeclForCallFromCaller;
const singleReturnValue = plugin_reachability.singleReturnValue;
const recordKnownFieldsFromStructLiteral = plugin_reachability.recordKnownFieldsFromStructLiteral;
const recordKnownFieldsFromCall = plugin_reachability.recordKnownFieldsFromCall;
const recordKnownFieldsFromExpr = plugin_reachability.recordKnownFieldsFromExpr;
const syntacticConcreteTypeNameFromExpr = plugin_reachability.syntacticConcreteTypeNameFromExpr;
const updateFactsForLetBinding = plugin_reachability.updateFactsForLetBinding;
const pruneKnownFalseBranchesInBlock = plugin_reachability.pruneKnownFalseBranchesInBlock;
const pruneKnownFalseBranchesInExpr = plugin_reachability.pruneKnownFalseBranchesInExpr;
const reachabilityNodeBindsIdentifier = plugin_reachability.reachabilityNodeBindsIdentifier;
const reachabilityClosureShadowsIdentifier = plugin_reachability.reachabilityClosureShadowsIdentifier;
const reachabilityBlockUsesIdentifier = plugin_reachability.reachabilityBlockUsesIdentifier;
const reachabilityNodeUsesIdentifier = plugin_reachability.reachabilityNodeUsesIdentifier;
const pruneDeadZeroImportScanLetsInBlock = plugin_reachability.pruneDeadZeroImportScanLetsInBlock;
const plugin_project_shortcuts = @import("plugin_project_shortcuts.zig");
const rewriteProjectSnapshotTestShortcuts = plugin_project_shortcuts.rewriteProjectSnapshotTestShortcuts;
const isProjectShortcutRetainedHelperName = plugin_project_shortcuts.isProjectShortcutRetainedHelperName;
const pruneKnownFalseBranchesInReachableDecls = plugin_reachability.pruneKnownFalseBranchesInReachableDecls;
const scanReferencedSymbolRoots = plugin_reachability.scanReferencedSymbolRoots;
const scanReferencedExportedTypeSignatures = plugin_reachability.scanReferencedExportedTypeSignatures;
const buildReachableSymbols = plugin_reachability.buildReachableSymbols;
const buildAndMaterializeReachableImportedModuleBodies = plugin_reachability.buildAndMaterializeReachableImportedModuleBodies;
const collectReachableModuleBodyNames = plugin_reachability.collectReachableModuleBodyNames;
const materializeReachableImportedModuleBodies = plugin_reachability.materializeReachableImportedModuleBodies;
const testMatchesFilter = plugin_reachability.testMatchesFilter;
const recordReferencedType = plugin_reachability.recordReferencedType;
const markSyntacticReachableFunc = plugin_reachability.markSyntacticReachableFunc;
const collectSyntacticReachableExpr = plugin_reachability.collectSyntacticReachableExpr;
const collectSyntacticReachableBlock = plugin_reachability.collectSyntacticReachableBlock;
const plugin_output_paths = @import("plugin_output_paths.zig");
const rewriteProgramImportsForOutput = plugin_output_paths.rewriteProgramImportsForOutput;
const plugin_compile_options = @import("plugin_compile_options.zig");
const SlaCompileOptions = plugin_compile_options.SlaCompileOptions;
const defaultSlaCompileOptions = plugin_compile_options.defaultSlaCompileOptions;
const slaProfileEnabled = plugin_compile_options.slaProfileEnabled;
const slaProfileStage = plugin_compile_options.slaProfileStage;
const writeEmptyTestResult = plugin_compile_options.writeEmptyTestResult;
const plugin_compile = @import("plugin_compile.zig");
const compileSlaFileToSab = plugin_compile.compileSlaFileToSab;
const compileSlaFileToSabOrSa = plugin_compile.compileSlaFileToSabOrSa;
const compileSlaFileToSabWithOptions = plugin_compile.compileSlaFileToSabWithOptions;
const compileSlaSaTestInput = plugin_compile.compileSlaSaTestInput;
const compileSlaSabTestInput = plugin_compile.compileSlaSabTestInput;
const compileSlaToSaString = plugin_compile.compileSlaToSaString;
const compileSlaToSaStringWithOptions = plugin_compile.compileSlaToSaStringWithOptions;
const maybeWriteSiblingSab = plugin_compile.maybeWriteSiblingSab;
const pruneTestsByFilter = plugin_compile.pruneTestsByFilter;
const pruneUnreachableTestFunctionDeclsBeforeTypeCheck = plugin_compile.pruneUnreachableTestFunctionDeclsBeforeTypeCheck;
const resolveSlaInputFile = plugin_compile.resolveSlaInputFile;
const resolveWorkspaceSourcePath = plugin_compile.resolveWorkspaceSourcePath;
const testFilterSelectsNoTests = plugin_compile.testFilterSelectsNoTests;
const plugin_emit_reachability = @import("plugin_emit_reachability.zig");
const collectReachableExpr = plugin_emit_reachability.collectReachableExpr;
const collectReachableBlock = plugin_emit_reachability.collectReachableBlock;
const collectNeededTraitImplsExpr = plugin_emit_reachability.collectNeededTraitImplsExpr;
const collectNeededTraitImplsBlock = plugin_emit_reachability.collectNeededTraitImplsBlock;
const plugin_commands = @import("plugin_commands.zig");
const runSlaCommandImpl = plugin_commands.runSlaCommandImpl;

test "sla skills emits json capability list" {
    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "skills", "--json" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try std.testing.expectEqual(@as(?u8, 0), code);
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "\"status\":\"ok\""));
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "sla init [path]"));
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "sla sab build"));
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla skills honors host json mode" {
    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator, .json_mode = true };
    const args = [_][]const u8{ "sa", "sla", "skills" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try std.testing.expectEqual(@as(?u8, 0), code);
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.startsWith(u8, stdout_buf.items, "{\"status\":\"ok\""));
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "sla skills [--json]"));
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla skills text writes agent skill files" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "skills" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try std.testing.expectEqual(@as(?u8, 0), code);
    try tdir.access(".codex/skills/sla/SKILL.md", .{});
    try tdir.access(".claude/skills/sla/SKILL.md", .{});
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "generated agent skills"));
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "sla skills [--json]"));
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla stability schema emits json schema" {
    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "stability", "schema" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try std.testing.expectEqual(@as(?u8, 0), code);
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "\"schema_version\""));
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "\"artifacts\""));
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla stability verify emits json report" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};
    try tdir.writeFile(.{ .sub_path = "stability.json", .data = stability_metadata.example_manifest_json });

    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "stability", "verify", "stability.json", "--json" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try std.testing.expectEqual(@as(?u8, 0), code);
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "\"status\":\"ok\""));
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "\"labels\":5"));
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla stability verify rejects undeclared labels" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};
    try tdir.writeFile(.{
        .sub_path = "bad_stability.json",
        .data =
        \\
        \\{
        \\  "schema_version": 1,
        \\  "labels": [{ "name": "stable-demo", "description": "demo" }],
        \\  "artifacts": [{ "path": "demo.sla", "labels": ["verified-sab-backend"] }]
        \\}
        \\
        ,
    });

    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "stability", "verify", "bad_stability.json", "--json" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try std.testing.expectEqual(@as(?u8, 1), code);
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "\"status\":\"error\""));
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "undeclared label"));
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla init scaffolds project without overwriting" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "init", "demo_app" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try std.testing.expectEqual(@as(?u8, 0), code);
    try tdir.access("demo_app/sa.mod", .{});
    try tdir.access("demo_app/src/main.sla", .{});
    try tdir.access("demo_app/.gitignore", .{});

    const manifest = try tdir.readFileAlloc(std.testing.allocator, "demo_app/sa.mod", 1024);
    defer std.testing.allocator.free(manifest);
    try std.testing.expect(std.mem.containsAtLeast(u8, manifest, 1, "package \"demo_app\""));

    const gitignore = try tdir.readFileAlloc(std.testing.allocator, "demo_app/.gitignore", 1024);
    defer std.testing.allocator.free(gitignore);
    try std.testing.expect(std.mem.containsAtLeast(u8, gitignore, 1, ".sla-cache/"));

    const second_code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());
    try std.testing.expectEqual(@as(?u8, 1), second_code);
}

fn expectSlaCheckRedeclarationDiagnostic(file: []const u8, expected: []const u8) !void {
    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "check", file };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try std.testing.expectEqual(@as(?u8, 1), code);
    try stderr_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, "Type Check Error"));
    try stderr_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, "Redeclaration"));
    try stderr_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, expected));
}

fn expectSlaCheckUseAfterMoveCallDiagnostic(file: []const u8) !void {
    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "check", file };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try std.testing.expectEqual(@as(?u8, 1), code);
    try stderr_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, "Type Check Error"));
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, "UseAfterMove"));
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, "variable `x`"));
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, "regbr6_borrow_only"));
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, "explicit copy"));
}

fn expectSlaCheckSyntaxDiagnostic(file: []const u8, expected: []const u8) !void {
    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "check", file };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try std.testing.expectEqual(@as(?u8, 1), code);
    try stderr_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, "Syntax Error"));
    try stderr_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, expected));
}

fn expectSlaCheckNamedDiagnostic(file: []const u8, expected: []const u8) !void {
    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "check", file };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try std.testing.expectEqual(@as(?u8, 1), code);
    try stderr_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, "Type Check Error"));
    try stderr_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, expected));
}
fn expectSlaCheckLabelDiagnostic(file: []const u8, label: []const u8, expected: []const u8) !void {
    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "check", file };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try std.testing.expectEqual(@as(?u8, 1), code);
    try stderr_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, label));
    try stderr_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, expected));
}

test "sla check reports redeclared symbol names" {
    try expectSlaCheckRedeclarationDiagnostic("tests/test_error_redeclaration.sla", "symbol `value`");
    try expectSlaCheckRedeclarationDiagnostic("tests/test_error_redeclaration_const.sla", "symbol `value`");
    try expectSlaCheckRedeclarationDiagnostic("tests/test_error_redeclaration_top_const.sla", "symbol `LIMIT`");
    try expectSlaCheckRedeclarationDiagnostic("tests/test_error_redeclaration_param.sla", "symbol `value`");
    try expectSlaCheckRedeclarationDiagnostic("tests/test_error_redeclaration_closure_param.sla", "symbol `value`");
    try expectSlaCheckRedeclarationDiagnostic("tests/test_error_redeclaration_macro_param.sla", "symbol `value`");
    try expectSlaCheckRedeclarationDiagnostic("tests/test_error_redeclaration_function.sla", "function `repeated`");
    try expectSlaCheckRedeclarationDiagnostic("tests/test_error_redeclaration_const_function.sla", "const `repeated_value`");
    try expectSlaCheckRedeclarationDiagnostic("tests/test_error_redeclaration_struct.sla", "struct `Repeated`");
    try expectSlaCheckRedeclarationDiagnostic("tests/test_error_redeclaration_enum.sla", "enum `RepeatedEnum`");
    try expectSlaCheckRedeclarationDiagnostic("tests/test_error_redeclaration_trait.sla", "trait `RepeatedTrait`");
    try expectSlaCheckRedeclarationDiagnostic("tests/test_error_redeclaration_macro.sla", "macro `repeated_macro`");
    try expectSlaCheckRedeclarationDiagnostic("tests/test_error_redeclaration_method.sla", "method `score` for `RepeatedMethod`");
    try expectSlaCheckSyntaxDiagnostic("tests/test_error_bare_overload.sla", "found 'overload'");
}
test "sla check rejects constant unsigned comparisons against zero (D5)" {
    // D5 (dag): u64 `i >= 0` is always true and `i < 0` always false,
    // so the checker rejects the constant cases outright (and the
    // flipped `0 <= u` / `0 > u`). The same carriers are also judged
    // in test form by tools/run_diag_checks.sh.
    try expectSlaCheckNamedDiagnostic("tests/test_error_unsigned_ge_zero.sla", "UnsignedZeroComparison");
    try expectSlaCheckNamedDiagnostic("tests/test_error_unsigned_lt_zero.sla", "UnsignedZeroComparison");
    try expectSlaCheckNamedDiagnostic("tests/test_error_unsigned_le_zero_flipped.sla", "UnsignedZeroComparison");
    try expectSlaCheckNamedDiagnostic("tests/test_error_unsigned_gt_zero_flipped.sla", "UnsignedZeroComparison");
    // Neighboring operators against 0 still carry information.
    try expectSlaCheckOk("tests/test_diag_unsigned_zero_legal.sla");
}
test "sla check reports monomorphization conflicts" {
    // The MonomorphizeError set surfaces under the prose label
    // "Monomorphization Error", not a "Type Check Error" header, so it
    // is asserted through the label-based helper. The same carrier is
    // also judged in test form by tools/run_diag_checks.sh.
    try expectSlaCheckLabelDiagnostic("tests/test_error_overload_generic_mix.sla", "Monomorphization Error", "GenericOverloadConflict");
}

test "sla check enforces typed macro parameter declarations (J-3)" {
    // Argument bound to a typed parameter with a mismatched type:
    // the diagnostic names the macro and the parameter.
    try expectSlaCheckNamedDiagnostic("tests/test_error_typed_macro_arg_mismatch.sla", "TypeMismatch in call to macro `double_into`");
    try expectSlaCheckNamedDiagnostic("tests/test_error_typed_macro_arg_mismatch.sla", "parameter `x`");
    // Misuse inside the body is caught when the body is checked,
    // because the declared type (not `.infer`) binds the parameter.
    try expectSlaCheckNamedDiagnostic("tests/test_error_typed_macro_body_mismatch.sla", "TypeMismatch in assign");
}

fn expectSlaCheckOk(file: []const u8) !void {
    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "check", file };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try stderr_fw.writer().flush();
    if (code != @as(?u8, 0)) std.debug.print("{s}", .{stderr_buf.items});
    try std.testing.expectEqual(@as(?u8, 0), code);
}

test "sla check enforces the leading-output expression form (J-4)" {
    // Expression use requires the leading output parameter to
    // declare its type (J-3): untyped output is a named diagnostic.
    try expectSlaCheckNamedDiagnostic("tests/test_error_macro_expr_output_untyped.sla", "MacroExpressionOutputUntyped");
    // The leading-output name rule is shared with imported SA
    // macros: a first parameter that does not satisfy it cannot be
    // omitted, so the expression form is an arity error.
    try expectSlaCheckNamedDiagnostic("tests/test_error_macro_expr_output_name.sla", "expects 2 args, got 1");
}

test "sla check enforces DEF-deep-copy rejections" {
    // A struct literal field filled from a live binding of a deep
    // type moves the value; the later use is rejected naming the
    // literal field (the SA-text backend used to alias silently, the
    // SAB backend trapped UseAfterMove 1009).
    try expectSlaCheckNamedDiagnostic("tests/test_error_deep_copy_literal_live_binding.sla", "UseAfterMove");
    try expectSlaCheckNamedDiagnostic("tests/test_error_deep_copy_literal_live_binding.sla", "struct literal field `Wrap.inner` of type `Deep`");
    // A preserved by-value copy whose closure contains a HashMap
    // cannot be materialized (maps have no clone): named rejection
    // instead of a handle copy.
    try expectSlaCheckNamedDiagnostic("tests/test_error_deep_copy_map_field_copy.sla", "UncloneableCopy");
    try expectSlaCheckNamedDiagnostic("tests/test_error_deep_copy_map_field_copy.sla", "HashMap");
    // `.clone()` on a struct reaching a HashMap: named rejection
    // naming the field and the map type.
    try expectSlaCheckNamedDiagnostic("tests/test_error_deep_copy_clone_uncloneable.sla", "UncloneableClone");
    try expectSlaCheckNamedDiagnostic("tests/test_error_deep_copy_clone_uncloneable.sla", "field `m` reaches HashMap");
}

test "sla check enforces push element consumption" {
    // A Vec push moves a non-copy-like element into the container;
    // the special-cased push branch used to skip the consumption
    // entirely (the text route fell through to the SA referee, the
    // SAB route emitted binaries that aborted on double ownership).
    try expectSlaCheckNamedDiagnostic("tests/test_error_push_element_reuse.sla", "UseAfterMove");
    try expectSlaCheckNamedDiagnostic("tests/test_error_push_element_reuse.sla", "moved by the call to `push`");
    // Loop form: the loop-carried consumption is named directly
    // instead of surfacing as the referee's PhiStateConflict.
    try expectSlaCheckNamedDiagnostic("tests/test_error_push_loop_consume.sla", "LoopConditionalConsume");
    try expectSlaCheckNamedDiagnostic("tests/test_error_push_loop_consume.sla", "push element argument");
}

test "sla check enforces insert argument consumption" {
    // A map/set insert moves an owned key/value into the container;
    // the special-cased insert branches used to skip the consumption
    // entirely, leaving the container slot aliasing a handle the
    // source binding still owned (dangling keys; segfault reading a
    // value entry back after the source scope dropped it).
    try expectSlaCheckNamedDiagnostic("tests/test_error_insert_element_reuse.sla", "UseAfterMove");
    try expectSlaCheckNamedDiagnostic("tests/test_error_insert_element_reuse.sla", "moved by the call to `insert`");
    try expectSlaCheckNamedDiagnostic("tests/test_error_insert_value_reuse.sla", "UseAfterMove");
    // Loop form: the loop-carried consumption is named directly
    // instead of surfacing downstream.
    try expectSlaCheckNamedDiagnostic("tests/test_error_insert_loop_consume.sla", "LoopConditionalConsume");
    try expectSlaCheckNamedDiagnostic("tests/test_error_insert_loop_consume.sla", "insert argument");
}

test "sla check allows Vec let alias with later use (R1394)" {
    // R1394 (1009, zig_first): a Vec/GrowVec let-binding shares the
    // call-arg principle — `let b = v` does not consume `v` when `v` is
    // used later (the emitters clone the value for the new binding).
    // The fmt.sla:848 shape (let body = raw; len(raw)) checks clean.
    try expectSlaCheckOk("tests/test_unit_r1394_vec_let_alias_live.sla");
    // Control: the exemption is Vec/GrowVec only — a String let-binding
    // still moves the value, and a later use is rejected.
    try expectSlaCheckNamedDiagnostic("tests/test_error_r1394_string_let_move.sla", "UseAfterMove");
}

test "sla check allows ptr field take-and-clear (B2)" {
    // B2 (gosla, R1539): reading a `ptr` field copies the address, it
    // is not a borrow of the field -- `let e = r.err; r.err = nil;`
    // (bufio.sla:651-652 take-and-clear) checks clean.
    try expectSlaCheckOk("tests/test_unit_b2_ptr_field_take_clear.sla");
    // Control: the exemption is `ptr` reads only -- an explicit `&`
    // borrow of the same field still conflicts with a later write.
    try expectSlaCheckBorrowConflictDiagnostic("tests/test_error_b2_ptr_field_explicit_borrow.sla", "cannot assign to `h.err`");
}

test "sla check enforces F2-A arena domains (C1)" {
    // Root admission: the section 2.2 forbidden registry, one
    // corpus file per row. The diagnostic quadruple names the
    // root type, the field path, the forbidden type, and its
    // class; assertions pin the category plus the forbidden name.
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_file_field.sla", "ArenaUnsafe");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_file_field.sla", "File");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_file_field.sla", "external resource");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_tcp_field.sla", "TcpStream");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_mutex.sla", "Mutex");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_mutex.sla", "synchronization primitive");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_rwlock.sla", "RwLock");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_oncelock.sla", "OnceLock");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_chan.sla", "Chan");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_chan.sla", "channel endpoint");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_rc.sla", "Rc");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_rc.sla", "reference-counted");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_arc.sla", "Arc");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_weak.sla", "Weak");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_refcell.sla", "RefCell");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_box.sla", "Box");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_box.sla", "independent heap allocation");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_vec_box.sla", "Box");
    // Self-managed containers (Jev U2 = A: all banned in v1).
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_hashmap.sla", "HashMap");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_hashmap.sla", "self-managed container");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_btreemap.sla", "BTreeMap");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_hashset.sla", "HashSet");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_btreeset.sla", "BTreeSet");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_vecdeque.sla", "VecDeque");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_stringbuf.sla", "StringBuf");
    // Unverifiable shapes: raw pointer / borrow fields, opaque
    // and union declarations, undeclared field types.
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_raw_ptr_field.sla", "raw pointer");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_borrow_field.sla", "borrow");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_opaque.sla", "opaque");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_union.sla", "union");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_unverifiable.sla", "ArenaUnsafe");
    // Closure edges: enum payloads, recursion (2.4 greatest
    // fixpoint - the cycle must not be cut), generic substitution.
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_enum_file.sla", "File");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_recursive_file.sla", "File");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_pair_file.sla", "File");
    // Escape analysis: the six routes of design sections 3/4.
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_return_root.sla", "ArenaEscape");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_return_root.sla", "return would move arena-owned value");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_return_literal.sla", "ArenaEscape");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_store_out.sla", "ArenaEscape");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_store_out.sla", "ordinary domain");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_move_in.sla", "ArenaDomain");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_move_in.sla", "ordinary-domain value");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_nested_cross.sla", "ArenaDomain");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_nested_cross.sla", "independent ownership domains");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_move_arg.sla", "ArenaEscape");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_move_arg.sla", "may only be passed by borrow");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_closure_capture.sla", "ArenaEscape");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_closure_capture.sla", "closure captures arena-owned binding");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_chan_send.sla", "ArenaGoroutine");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_chan_send.sla", "cannot be sent on a channel");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_go_spawn.sla", "ArenaGoroutine");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_go_spawn.sla", "spawned function");
    // Jev U3 = A: .buffer roots are clone-only out of the domain.
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_buffer_move_out.sla", "ArenaEscape");
    try expectSlaCheckNamedDiagnostic("tests/test_error_arena_buffer_move_out.sla", "clone()");
    // Positives: safe shapes must check clean.
    try expectSlaCheckOk("tests/test_arena_ok_design_cmd.sla");
    try expectSlaCheckOk("tests/test_arena_ok_recursive_tree.sla");
    try expectSlaCheckOk("tests/test_arena_ok_nested_borrow.sla");
    try expectSlaCheckOk("tests/test_arena_ok_clone_out.sla");
    try expectSlaCheckOk("tests/test_arena_ok_borrow_pass.sla");
    try expectSlaCheckOk("tests/test_arena_ok_arena_fn.sla");
    try expectSlaCheckOk("tests/test_arena_ok_safe_enum.sla");
    try expectSlaCheckOk("tests/test_arena_ok_generic_pair.sla");
}

test "sla check enforces registered sublanguage declarations (J-1)" {
    // Registration is load-bearing: no `@sublanguage shader;`,
    // no shader declaration — on this build exactly as on baseline.
    try expectSlaCheckSyntaxDiagnostic("tests/test_error_shader_unregistered.sla", "ExpectedDeclaration");
    // Registering a kind with no bound sub-parser is named.
    try expectSlaCheckSyntaxDiagnostic("tests/test_error_sublanguage_unbound.sla", "SublanguageNotBound");
    // The shader checker reports through the shared channel with
    // named diagnostics (DESIGN.md 6.2 subset).
    try expectSlaCheckNamedDiagnostic("tests/test_error_shader_stage_violation.sla", "ShaderStageViolation");
    try expectSlaCheckNamedDiagnostic("tests/test_error_shader_dimension.sla", "ShaderDimensionMismatch");
    try expectSlaCheckNamedDiagnostic("tests/test_error_shader_duplicate.sla", "ShaderDuplicateName");
}

test "sla check runs independent check hooks (J-5)" {
    // macro_param_audit fires on an unreferenced parameter...
    try expectSlaCheckNamedDiagnostic("tests/test_error_check_hook_unused_param.sla", "MacroParamUnused");
    try expectSlaCheckNamedDiagnostic("tests/test_error_check_hook_unused_param.sla", "parameter `y`");
    // ...and stays scope-aware: a macro-local `let x` shadows the
    // parameter, so the parameter is still unreferenced.
    try expectSlaCheckNamedDiagnostic("tests/test_error_check_hook_shadowed_param.sla", "MacroParamUnused");
    // Unknown hook names are diagnosed, never silently ignored.
    try expectSlaCheckNamedDiagnostic("tests/test_error_check_hook_unknown.sla", "UnknownCheckHook");
}

test "sla check diagnoses repeated by-value call use with the consuming call" {
    // REG-BR-6: on the pre-fix checker this file type-checked cleanly
    // (exit 0) and the pattern only failed later as a raw SA referee
    // UseAfterMove 1009 trap; the diagnostic must name the variable,
    // the first consuming call, and the explicit-copy remedy.
    try expectSlaCheckUseAfterMoveCallDiagnostic("tests/test_error_use_after_move_call.sla");
}

test "sla check accepts D8 transitive read-only forwarding" {
    // D8 (muse 37928): fwd only forwards its borrow params to the
    // read-only read_it, so fwd(&x, &x) must be accepted.
    try expectSlaCheckOk("tests/test_d8_transitive_readonly_ok.sla");
}

test "sla check rejects D8 transitive write forwarding" {
    // D8 control: mid writes through its param, so fwd forwarding to
    // mid stays may-write and fwd(&x, &x) is still a BorrowConflict.
    try expectSlaCheckNamedDiagnostic("tests/test_error_d8_transitive_write.sla", "BorrowConflict");
}

test "sla check exempts D10 read-only borrow-origin call from view invalidation" {
    // D10 Step 1c (Q4, D8-L14(a)): the §2.5 noteCallInvalidation
    // fallback exempts the origin argument of an unannotated
    // borrow-returning call whose single origin is read-only, so a
    // view of the owner survives the call.
    try expectSlaCheckOk("tests/test_d10_call_invalidation_exempt_ok.sla");
}

test "sla check does not exempt a D10 writing borrow-origin call from view invalidation" {
    // D10 Step 1c (Q4, D8-L14(a)) control: a callee that both returns
    // and writes through its parameter is not exempt, so the view dies
    // with BorrowUseAfterInvalidation.
    try expectSlaCheckNamedDiagnostic("tests/test_error_d10_call_invalidation_writer.sla", "BorrowUseAfterInvalidation");
}

test "sla check rejects D10 scalar borrow annotation" {
    // D10 Step 6 (Q1=A): the v1 contract accepts annotations only for
    // &[u8]/&ptr; a scalar borrow annotation is rejected at the declaration.
    try expectSlaCheckNamedDiagnostic("tests/test_error_d10_scalar_borrow_annotation.sla", "BorrowAnnotationInvalid");
}

test "sla check accepts D10 field-place origin argument" {
    // D10 Step 6 (Sec 2 (b)): an annotated call whose origin argument is a
    // field place (&h.buf) is binding-rooted and checks.
    try expectSlaCheckOk("tests/test_d10_field_origin_arg_ok.sla");
}

test "sla check rejects D10 temporary origin argument" {
    // D10 Step 6 (Sec 2 (b)): the origin argument of an annotated call must
    // be a place rooted at a binding; a call-result temporary is not.
    try expectSlaCheckNamedDiagnostic("tests/test_error_d10_temp_origin_arg.sla", "BorrowOriginNotABinding");
}

test "sla check exempts D10 annotated-call origin argument from view invalidation" {
    // D10 Step 6 (Sec 2 (c)): the annotation path of noteCallInvalidation
    // exempts the origin argument of an annotated call, so a view of the
    // owner survives it.
    try expectSlaCheckOk("tests/test_d10_annotated_call_exempt_ok.sla");
}

test "sla check does not exempt a D10 non-origin call argument from view invalidation" {
    // D10 Step 6 (Sec 2 (c)): only the origin argument is exempt; a view
    // rooted at a non-origin argument dies at the call.
    try expectSlaCheckNamedDiagnostic("tests/test_error_d10_nonorigin_arg_invalidation.sla", "BorrowUseAfterInvalidation");
}

test "sla check rejects D10 cell-backed call-result borrow return" {
    // D10 Step 6 (D10-L22): rsa accepts return-m2 (3a, logical origin is
    // param p) but the emitted .sla is cell-backed, so SLA rejects the
    // return - the borrow's root is the function-local m2.
    try expectSlaCheckNamedDiagnostic("tests/test_error_d10_cell_backed_return.sla", "BorrowConflict");
}

test "sla check rejects D10 return of a local borrow" {
    // D10 Step 6 (Sec 2 (d)): checkReturnedBorrowEscape rejects a borrow of
    // function-local storage.
    try expectSlaCheckNamedDiagnostic("tests/test_error_d10_return_local_borrow.sla", "BorrowConflict");
}

test "sla check does not exempt a D10 alias-writing borrow-origin call from view invalidation" {
    // D10 Step 6 (Sec 2 Step 1b): writer_pick writes through s, a call-result
    // alias of unknown origin, so the Step 1b alias table marks every
    // parameter may-write and the caller's view dies.
    try expectSlaCheckNamedDiagnostic("tests/test_error_d10_writes_alias_invalidation.sla", "BorrowUseAfterInvalidation");
}

test "sla check exempts D10 alias-reading borrow-origin call from view invalidation" {
    // D10 Step 6 (Sec 2 Step 1b): reader_pick only reads through s, a
    // call-result alias of unknown origin, and never writes, so both
    // parameters stay read-only and the caller's view survives.
    try expectSlaCheckOk("tests/test_d10_reads_alias_exempt_ok.sla");
}



test "sla check uses imported signatures without checking imported function bodies" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\fn imported_a() -> i32 {
        \\    return missing_symbol();
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\fn main() -> i32 {
        \\    return dep::imported_a();
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "check", "main.sla" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try stderr_fw.writer().flush();
    if (code != @as(?u8, 0)) std.debug.print("{s}", .{stderr_buf.items});
    try std.testing.expectEqual(@as(?u8, 0), code);
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "Successfully parsed and verified"));
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla check skips parsing imported function bodies" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\fn imported_a() -> i32 {
        \\    let = ;
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\fn main() -> i32 {
        \\    return dep::imported_a();
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "check", "main.sla" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try stderr_fw.writer().flush();
    if (code != @as(?u8, 0)) std.debug.print("{s}", .{stderr_buf.items});
    try std.testing.expectEqual(@as(?u8, 0), code);
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "Successfully parsed and verified"));
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla check uses imported method signatures without checking imported method bodies" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\struct ImportedBox {
        \\    value: i32,
        \\}
        \\
        \\impl ImportedBox {
        \\    fn used(self) -> i32 {
        \\        return missing_symbol();
        \\    }
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\fn main() -> i32 {
        \\    let item = ImportedBox { value: 7 };
        \\    return item.used();
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "check", "main.sla" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try stderr_fw.writer().flush();
    if (code != @as(?u8, 0)) std.debug.print("{s}", .{stderr_buf.items});
    try std.testing.expectEqual(@as(?u8, 0), code);
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "Successfully parsed and verified"));
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla check uses imported trait method signatures without checking imported trait bodies" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\trait Label {
        \\    fn label(self) -> i32;
        \\}
        \\
        \\struct ImportedThing {
        \\    value: i32,
        \\}
        \\
        \\impl Label for ImportedThing {
        \\    fn label(self) -> i32 {
        \\        return missing_trait_symbol();
        \\    }
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\fn main() -> i32 {
        \\    let item = ImportedThing { value: 7 };
        \\    return item.label();
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "check", "main.sla" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try stderr_fw.writer().flush();
    if (code != @as(?u8, 0)) std.debug.print("{s}", .{stderr_buf.items});
    try std.testing.expectEqual(@as(?u8, 0), code);
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "Successfully parsed and verified"));
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla check uses imported trait associated signatures without checking imported trait bodies" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\trait Score {
        \\    fn score(self) -> i32;
        \\}
        \\
        \\struct ImportedScore {
        \\    value: i32,
        \\}
        \\
        \\impl Score for ImportedScore {
        \\    fn score(self) -> i32 {
        \\        return missing_score_symbol();
        \\    }
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\fn main() -> i32 {
        \\    let item = ImportedScore { value: 9 };
        \\    return Score::score(item);
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "check", "main.sla" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try stderr_fw.writer().flush();
    if (code != @as(?u8, 0)) std.debug.print("{s}", .{stderr_buf.items});
    try std.testing.expectEqual(@as(?u8, 0), code);
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "Successfully parsed and verified"));
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla build rewrites sla imports relative to final output path" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaString(
        arena.allocator(),
        "tests/import_fixtures/output_relative/main.sla",
        "tests/output_relative_root.sa",
        stderr_fw.writer(),
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    try std.testing.expect(std.mem.indexOf(u8, sa_code, "@import \"import_fixtures/output_relative/local_dep.sa\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "@import \"helper.sa\"") == null);
}

test "sla test filter prunes unmatched tests before type checking" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const filtered_source =
        \\fn value() -> i32 {
        \\    return 1;
        \\};
        \\
        \\@test "keep this test"() {
        \\    let x = value();
        \\    if x != 1 { panic(24001); };
        \\};
        \\
        \\@test "drop broken test"() {
        \\    missing_symbol();
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "filtered.sla", .data = filtered_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "filtered.sla",
        "filtered.test.sa",
        stderr_fw.writer(),
        .{ .test_filter = "keep this" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    try std.testing.expect(std.mem.indexOf(u8, sa_code, "keep this test") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "drop broken test") == null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test sab backend prunes unmatched tests before type checking" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const filtered_sab_source =
        \\fn value() -> i32 {
        \\    return 2;
        \\};
        \\
        \\@test "sab keep"() {
        \\    let x = value();
        \\    if x != 2 { panic(24002); };
        \\};
        \\
        \\@test "sab drop broken"() {
        \\    missing_symbol();
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "filtered_sab.sla", .data = filtered_sab_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "filtered_sab.sla",
        ".sla-cache/sab/filtered_sab.sab",
        stderr_fw.writer(),
        .{ .test_filter = "sab keep" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var test_count: usize = 0;
    for (module.function_sigs) |fsig| {
        if (fsig.kind == .test_func) test_count += 1;
    }
    try std.testing.expectEqual(@as(usize, 1), test_count);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla build-exe SAB codegen prunes unreachable main declarations" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\fn used_helper() -> i32 {
        \\    return 40;
        \\};
        \\
        \\fn used_value() -> i32 {
        \\    return used_helper() + 2;
        \\};
        \\
        \\fn unused_value() -> i32 {
        \\    return 99;
        \\};
        \\
        \\@test "unused native input"() {
        \\    if unused_value() != 99 { panic(24047); };
        \\};
        \\
        \\fn main() -> i32 {
        \\    return used_value();
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "main.sla",
        ".sla-cache/sab/main.sab",
        stderr_fw.writer(),
        .{
            .prune_for_entry_function = "main",
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_main = false;
    var saw_used = false;
    var saw_helper = false;
    var saw_unused = false;
    var saw_test = false;
    for (module.function_sigs) |fsig| {
        if (std.mem.eql(u8, fsig.name, "main")) saw_main = true;
        if (std.mem.eql(u8, fsig.name, "sla__used_value")) saw_used = true;
        if (std.mem.eql(u8, fsig.name, "sla__used_helper")) saw_helper = true;
        if (std.mem.indexOf(u8, fsig.name, "unused_value") != null) saw_unused = true;
        if (fsig.kind == .test_func) saw_test = true;
    }

    try std.testing.expect(saw_main);
    try std.testing.expect(saw_used);
    try std.testing.expect(saw_helper);
    try std.testing.expect(!saw_unused);
    try std.testing.expect(!saw_test);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla reachability plan cache separates test and executable roots" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dependency =
        \\fn test_value() -> i32 {
        \\    return 1;
        \\};
        \\
        \\fn executable_value() -> i32 {
        \\    return 42;
        \\};
    ;
    const source =
        \\@import "dep.sla"
        \\
        \\@test "cache test root"() {
        \\    if test_value() != 1 { panic(24048); };
        \\};
        \\
        \\fn main() -> i32 {
        \\    return executable_value();
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dependency });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    _ = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "main.sla",
        ".sla-cache/sab/main-test.sab",
        stderr_fw.writer(),
        .{
            .test_filter = "cache test root",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    const executable_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "main.sla",
        ".sla-cache/sab/main-executable.sab",
        stderr_fw.writer(),
        .{
            .prune_for_entry_function = "main",
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, executable_bytes);
    defer module.deinit(std.testing.allocator);
    var saw_main = false;
    var saw_executable_value = false;
    var saw_test_value = false;
    for (module.function_sigs) |fsig| {
        if (std.mem.eql(u8, fsig.name, "main")) saw_main = true;
        if (std.mem.eql(u8, fsig.name, "sla__executable_value")) saw_executable_value = true;
        if (std.mem.indexOf(u8, fsig.name, "test_value") != null) saw_test_value = true;
    }
    try std.testing.expect(saw_main);
    try std.testing.expect(saw_executable_value);
    try std.testing.expect(!saw_test_value);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test codegen prunes unreachable functions before type checking" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\fn used_value() -> i32 {
        \\    return 7;
        \\};
        \\
        \\fn unused_broken_value() -> i32 {
        \\    return missing_symbol();
        \\};
        \\
        \\@test "reachable function only"() {
        \\    let got = used_value();
        \\    if got != 7 { panic(24003); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "reachable_only.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "reachable_only.sla",
        "reachable_only.test.sa",
        stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__used_value") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "unused_broken_value") == null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test import expansion prunes unreachable imported functions" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\fn used_import() -> i32 {
        \\    return import_helper();
        \\};
        \\
        \\fn import_helper() -> i32 {
        \\    return 41;
        \\};
        \\
        \\fn unused_import() -> i32 {
        \\    return 99;
        \\};
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\@test "reachable import only"() {
        \\    let got = used_import();
        \\    if got != 41 { panic(24006); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const expanded_prog = try expandSlaImports(allocator, prog, "main.sla", &primary_decls, .{
        .prune_for_test_codegen = true,
    });

    var saw_used = false;
    var saw_helper = false;
    var saw_unused = false;
    for (expanded_prog.program.decls) |decl| {
        if (decl.* != .func_decl) continue;
        if (std.mem.eql(u8, decl.func_decl.name, "used_import")) saw_used = true;
        if (std.mem.eql(u8, decl.func_decl.name, "import_helper")) saw_helper = true;
        if (std.mem.eql(u8, decl.func_decl.name, "unused_import")) saw_unused = true;
    }
    try std.testing.expect(saw_used);
    try std.testing.expect(saw_helper);
    try std.testing.expect(!saw_unused);
}

test "sla test import expansion prunes unreachable imported methods" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\struct ImportedBox {
        \\    value: i32,
        \\}
        \\
        \\impl ImportedBox {
        \\    fn used(self) -> i32 {
        \\        return self.value;
        \\    }
        \\
        \\    fn unused_broken(self) -> i32 {
        \\        return missing_import_method_symbol();
        \\    }
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\@test "reachable import method only"() {
        \\    let item = ImportedBox { value: 44 };
        \\    let got = item.used();
        \\    if got != 44 { panic(24008); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    try std.testing.expect(std.mem.indexOf(u8, sa_code, "ImportedBox_used") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "unused_broken") == null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test codegen uses registry loaded imported bodies" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\trait Label {
        \\    fn label(self) -> i32;
        \\    fn unused_trait(self) -> i32;
        \\}
        \\
        \\struct ImportedThing {
        \\    value: i32,
        \\}
        \\
        \\fn imported_value() -> i32 {
        \\    return 68;
        \\}
        \\
        \\fn unused_bad() -> MissingType {
        \\    return nope();
        \\}
        \\
        \\impl ImportedThing {
        \\    fn used(self) -> i32 {
        \\        return self.value;
        \\    }
        \\}
        \\
        \\impl Label for ImportedThing {
        \\    fn label(self) -> i32 {
        \\        return self.value + 1;
        \\    }
        \\
        \\    fn unused_trait(self) -> i32 {
        \\        return missing_trait_body();
        \\    }
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\@test "registry loaded test body"() {
        \\    let item = ImportedThing { value: imported_value() };
        \\    let got = item.used() + item.label();
        \\    if got != 137 { panic(24137); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var sa_stderr = std.array_list.Managed(u8).init(std.testing.allocator);
    defer sa_stderr.deinit();
    var sa_stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&sa_stderr));
    const sa_compiled = try compileSlaSaTestInput(allocator, "main.sla", sa_stderr_fw.writer(), &.{}, false, false);
    if (sa_compiled) |compiled| {
        defer if (compiled.delete_after) sio.cwd().deleteFile(compiled.path) catch {};
        const sa_code = try sio.cwd().readFileAlloc(allocator, compiled.path, 10 * 1024 * 1024);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__imported_value") != null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "ImportedThing_used") != null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "ImportedThing__Label_label") != null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "unused_bad") == null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "missing_trait_body") == null);
    } else {
        try sa_stderr_fw.writer().flush();
        std.debug.print("{s}", .{sa_stderr.items});
        return error.TestUnexpectedResult;
    }
    try sa_stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), sa_stderr.items.len);

    var sab_stderr = std.array_list.Managed(u8).init(std.testing.allocator);
    defer sab_stderr.deinit();
    var sab_stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&sab_stderr));
    const sab_compiled = try compileSlaSabTestInput(allocator, "main.sla", sab_stderr_fw.writer(), &.{}, false, false);
    if (sab_compiled) |compiled| {
        defer if (compiled.delete_after) sio.cwd().deleteFile(compiled.path) catch {};
        const sab_bytes = try sio.cwd().readFileAlloc(allocator, compiled.path, 10 * 1024 * 1024);
        var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
        defer module.deinit(std.testing.allocator);

        var saw_value = false;
        var saw_used = false;
        var saw_label = false;
        var saw_unused_bad = false;
        var saw_unused_trait = false;
        for (module.function_sigs) |fsig| {
            if (std.mem.indexOf(u8, fsig.name, "imported_value") != null) saw_value = true;
            if (std.mem.indexOf(u8, fsig.name, "ImportedThing_used") != null) saw_used = true;
            if (std.mem.indexOf(u8, fsig.name, "ImportedThing__Label_label") != null) saw_label = true;
            if (std.mem.indexOf(u8, fsig.name, "unused_bad") != null) saw_unused_bad = true;
            if (std.mem.indexOf(u8, fsig.name, "unused_trait") != null) saw_unused_trait = true;
        }
        try std.testing.expect(saw_value);
        try std.testing.expect(saw_used);
        try std.testing.expect(saw_label);
        try std.testing.expect(!saw_unused_bad);
        try std.testing.expect(!saw_unused_trait);
    } else {
        try sab_stderr_fw.writer().flush();
        std.debug.print("{s}", .{sab_stderr.items});
        return error.TestUnexpectedResult;
    }
    try sab_stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), sab_stderr.items.len);
}

test "sla test codegen keeps imported macro direct callee" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const macro_source =
        \\[MACRO] TEST_IMPORTED_PAIR_SUM %out, %value
        \\    %out = call @sla__macro_pair_sum(&%value)
        \\[END_MACRO]
    ;
    const main_source =
        \\@import "imported_macros.sa"
        \\
        \\struct Pair { left: i64, right: i64 }
        \\
        \\fn macro_pair_sum(value: &Pair) -> i64 {
        \\    value.left + value.right
        \\}
        \\
        \\fn use_imported_macro() -> i64 {
        \\    let pair = Pair { left: 31, right: 11 };
        \\    TEST_IMPORTED_PAIR_SUM(pair)
        \\}
        \\
        \\@test "imported macro callee stays reachable"() {
        \\    if use_imported_macro() != 42 { panic(24042); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "imported_macros.sa", .data = macro_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();
    var macro_tc = type_checker_mod.TypeChecker.init(allocator);
    defer macro_tc.deinit();
    try loadImportedContracts(&macro_tc, allocator, prog, "main.sla", .native, false);
    const imported_macro = macro_tc.imported_macros.get("TEST_IMPORTED_PAIR_SUM");
    try std.testing.expect(imported_macro != null);
    try std.testing.expectEqual(@as(usize, 1), imported_macro.?.direct_callees.len);
    try std.testing.expectEqualStrings("macro_pair_sum", imported_macro.?.direct_callees[0]);

    var modules = SlaModuleTable.init(allocator);
    defer modules.deinit();
    var reachable = std.StringHashMap(void).init(allocator);
    var referenced_types = std.StringHashMap(void).init(allocator);
    try buildReachableSymbols(allocator, prog, &.{}, &modules, .{ .prune_for_test_codegen = true }, &macro_tc.imported_macros, &reachable, &referenced_types);
    try std.testing.expect(reachable.contains("use_imported_macro"));
    try std.testing.expect(reachable.contains("macro_pair_sum"));

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const compiled = try compileSlaSaTestInput(allocator, "main.sla", stderr_fw.writer(), &.{}, false, false);
    if (compiled) |test_input| {
        defer if (test_input.delete_after) sio.cwd().deleteFile(test_input.path) catch {};
        const sa_code = try sio.cwd().readFileAlloc(allocator, test_input.path, 10 * 1024 * 1024);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "EXPAND TEST_IMPORTED_PAIR_SUM") != null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "@sla__macro_pair_sum(&value") != null);
    } else {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    }
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sa codegen resolves local binding types for imported macro args" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\@import "sa_std/string.sa"
        \\@import "sa_std/env.sa"
        \\@import "sa_std/env.sai"
        \\@import "sa_std/fs.sa"
        \\@import "sa_std/fs.sai"
        \\@import "sa_std/vec.sa"
        \\
        \\fn same_literal_via_local_slices() -> bool {
        \\    let left_ptr = STR_PTR("exec");
        \\    let right_ptr = STR_PTR("exec");
        \\    let left_len = STR_LEN("exec");
        \\    let right_len = STR_LEN("exec");
        \\    let left_slice = STR_FROM_PARTS(left_ptr, left_len);
        \\    let right_slice = STR_FROM_PARTS(right_ptr, right_len);
        \\    return STR_EQ(left_slice, right_slice);
        \\}
        \\
        \\fn imported_macro_len_call_arg_type() -> i32 {
        \\    let path_ptr = STR_PTR("/tmp/sla_imported_macro_len_arg.txt");
        \\    let path_len = STR_LEN("/tmp/sla_imported_macro_len_arg.txt");
        \\    let data_ptr = STR_PTR("ab");
        \\    let bytes = vec(65u8, 66u8);
        \\    return sa_fs_write_file(path_ptr, path_len, data_ptr, len(bytes));
        \\}
        \\
        \\fn imported_macro_env_buffer_arg_type() -> u64 {
        \\    let buffer = ENV_ARGS_JSON();
        \\    let data = ENV_BUFFER_DATA(buffer);
        \\    let data_len = ENV_BUFFER_LEN(buffer);
        \\    return data_len;
        \\}
        \\
        \\@test "imported macro local binding args"() {
        \\    if !same_literal_via_local_slices() { panic(24043); };
        \\    let write_status = imported_macro_len_call_arg_type();
        \\    if write_status != 0 { panic(24044); };
        \\    let env_len = imported_macro_env_buffer_arg_type();
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaString(
        arena.allocator(),
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    try std.testing.expect(std.mem.indexOf(u8, sa_code, "EXPAND STR_FROM_PARTS") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "EXPAND STR_EQ") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "Vec_len") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sa_fs_write_file") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "EXPAND ENV_ARGS_JSON") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "EXPAND ENV_BUFFER_DATA") != null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla emit reachability keeps user macro direct callee" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\fn helper(value: i32) -> i32 {
        \\    return value + 1;
        \\}
        \\
        \\macro apply_helper(out) {
        \\    out = helper(out);
        \\}
        \\
        \\fn run() -> i32 {
        \\    let value = 1;
        \\    apply_helper(value);
        \\    return value;
        \\}
        \\
        \\@test "user macro callee"() {
        \\    if run() != 2 { panic(1); };
        \\}
    ;

    var parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const prog = try parser.parseProgram();
    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try tc.checkProgram(prog);

    var reachable = std.StringHashMap(void).init(allocator);
    defer reachable.deinit();
    var worklist = std.array_list.Managed([]const u8).init(allocator);
    defer worklist.deinit();
    for (prog.program.decls) |decl| {
        if (decl.* == .test_decl) try collectReachableBlock(&tc, &reachable, &worklist, decl.test_decl.body);
    }
    var index: usize = 0;
    while (index < worklist.items.len) : (index += 1) {
        const func = tc.funcs.get(worklist.items[index]) orelse continue;
        try collectReachableBlock(&tc, &reachable, &worklist, func.body);
    }
    try std.testing.expect(reachable.contains("helper"));
}

test "sla test codegen prunes unreferenced sla macro bodies" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\fn used_value() -> i32 {
        \\    return 42;
        \\}
        \\
        \\macro unused_imported_macro(value) {
        \\    let dead = missing_imported_macro_helper(value);
        \\}
        \\
        \\fn missing_imported_macro_helper(value: i32) -> i32 {
        \\    return missing_imported_symbol(value);
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\macro unused_root_macro(value) {
        \\    let dead = missing_root_macro_helper(value);
        \\}
        \\
        \\fn missing_root_macro_helper(value: i32) -> i32 {
        \\    return missing_root_symbol(value);
        \\}
        \\
        \\@test "reachable function ignores dead macros"() {
        \\    if used_value() != 42 { panic(24045); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const compiled = try compileSlaSaTestInput(allocator, "main.sla", stderr_fw.writer(), &.{}, false, false);
    if (compiled) |test_input| {
        defer if (test_input.delete_after) sio.cwd().deleteFile(test_input.path) catch {};
        const sa_code = try sio.cwd().readFileAlloc(allocator, test_input.path, 10 * 1024 * 1024);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "unused_root_macro") == null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "missing_root_macro_helper") == null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "unused_imported_macro") == null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "missing_imported_macro_helper") == null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "missing_imported_symbol") == null);
    } else {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    }
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test codegen does not root imported const initializers" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\const IMPORTED_BONUS: i32 = 1;
        \\const UNUSED_BAD_CONST: i32 = dead_const_helper();
        \\
        \\fn used_value() -> i32 {
        \\    return 41 + IMPORTED_BONUS;
        \\}
        \\
        \\fn dead_const_helper() -> i32 {
        \\    return missing_imported_const_symbol();
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\@test "reachable import ignores dead const"() {
        \\    if used_value() != 42 { panic(24051); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const compiled = try compileSlaSaTestInput(allocator, "main.sla", stderr_fw.writer(), &.{}, false, false);
    if (compiled) |test_input| {
        defer if (test_input.delete_after) sio.cwd().deleteFile(test_input.path) catch {};
        const sa_code = try sio.cwd().readFileAlloc(allocator, test_input.path, 10 * 1024 * 1024);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "used_value") != null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "UNUSED_BAD_CONST") == null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "dead_const_helper") == null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "missing_imported_const_symbol") == null);
    } else {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    }
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla post-typecheck pruning does not rerun project shortcuts" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const source =
        \\fn empty_session() -> int { return 0; }
        \\fn session_parse_file(state: int, text: ptr, text_len: int) -> int { return state + text_len; }
        \\@test "keep project shortcut candidate"() {
        \\    let state = session_parse_file(empty_session(), "", 0);
        \\    if state != 0 { panic(20001); };
        \\}
    ;
    var parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const prog = try parser.parseProgram();
    try pruneUnreachableTestFunctionDeclsBeforeTypeCheck(allocator, prog, null, null, true, false);

    for (prog.program.decls) |decl| {
        if (decl.* != .test_decl) continue;
        try std.testing.expect(decl.test_decl.body.len > 0);
        try std.testing.expect(decl.test_decl.body[0].* == .let_stmt);
        try std.testing.expect(decl.test_decl.body[0].let_stmt.value.* == .call_expr);
        try std.testing.expect(std.mem.endsWith(u8, decl.test_decl.body[0].let_stmt.value.call_expr.func_name, "session_parse_file"));
        return;
    }
    return error.TestUnexpectedResult;
}

test "sla pre-typecheck pruning keeps local function pointer callees" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\fn inc(x: i32) -> i32 {
        \\    return x + 1;
        \\}
        \\
        \\@test "fnptr"() {
        \\    let f: fn(i32) -> i32 = inc;
        \\    if f(1) != 2 { panic(1); };
        \\}
    ;

    var parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const prog = try parser.parseProgram();
    try pruneTestsByFilter(allocator, prog, "fnptr");
    try pruneUnreachableTestFunctionDeclsBeforeTypeCheck(allocator, prog, null, null, true, true);

    var saw_binding = false;
    for (prog.program.decls) |decl| {
        if (decl.* != .test_decl) continue;
        for (decl.test_decl.body) |stmt| {
            if (stmt.* == .let_stmt and std.mem.eql(u8, stmt.let_stmt.name, "f")) saw_binding = true;
        }
    }
    try std.testing.expect(saw_binding);

    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try tc.checkProgram(prog);
}

test "sla pre-typecheck pruning keeps release-only bindings" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\struct Item { value: i64 }
        \\
        \\@test "release"() {
        \\    let value = Item { value: 1 };
        \\    let moved = value;
        \\    !moved;
        \\}
    ;

    var parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const prog = try parser.parseProgram();
    try pruneTestsByFilter(allocator, prog, "release");
    try pruneUnreachableTestFunctionDeclsBeforeTypeCheck(allocator, prog, null, null, true, true);

    var saw_binding = false;
    for (prog.program.decls) |decl| {
        if (decl.* != .test_decl) continue;
        for (decl.test_decl.body) |stmt| {
            if (stmt.* == .let_stmt and std.mem.eql(u8, stmt.let_stmt.name, "moved")) saw_binding = true;
        }
    }
    try std.testing.expect(saw_binding);

    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try tc.checkProgram(prog);

    for (prog.program.decls) |decl| {
        if (decl.* != .test_decl or decl.test_decl.body.len == 0) continue;
        const last = decl.test_decl.body[decl.test_decl.body.len - 1];
        if (tc.cleanups.get(last)) |cleanup| {
            for (cleanup.items) |name| try std.testing.expect(!std.mem.eql(u8, name, "value"));
        }
    }
}


test "sla return cleanup list follows declaration order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    // FB-020: the return-exit cleanup list was built by iterating the
    // scope symbol hash map, so the emitted release order was hash
    // order (!b !a !c !d) instead of declaration order.
    const source =
        \\fn det_order_values() -> i32 {
        \\    let a = 2 + 3 * 4;
        \\    let b = (20 - 8) / 3;
        \\    let c = 17 % 5;
        \\    let d = -(2 + 3);
        \\    return a + b * 10 + c * 100 + d;
        \\}
    ;

    var parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const prog = try parser.parseProgram();

    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try tc.checkProgram(prog);

    const body = prog.program.decls[0].func_decl.body;
    const ret_stmt = body[body.len - 1];
    try std.testing.expect(ret_stmt.* == .return_stmt);
    const cleanup = tc.cleanups.get(ret_stmt) orelse return error.TestUnexpectedResult;
    const expected = [_][]const u8{ "a", "b", "c", "d" };
    try std.testing.expectEqual(expected.len, cleanup.items.len);
    for (expected, cleanup.items) |want, got| {
        try std.testing.expectEqualStrings(want, got);
    }
}

test "sla sab escaped closure emission follows registration order" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    // FB-016: escaped-closure wrappers/workers were emitted in
    // AST-pointer hash order; the generated sla_thread_worker_N
    // signatures must appear in registration (source) order.
    const source =
        \\@import "sa_std/thread.sa"
        \\
        \\fn detw(v: i32) -> i32 { return v + 1; }
        \\
        \\fn main() -> i32 {
        \\    let a0 = 0;
        \\    let a1 = 1;
        \\    let a2 = 2;
        \\    let a3 = 3;
        \\    let a4 = 4;
        \\    let a5 = 5;
        \\    let a6 = 6;
        \\    let a7 = 7;
        \\    let a8 = 8;
        \\    let a9 = 9;
        \\    let h0 = thread::spawn(^|| detw(a0));
        \\    let h1 = thread::spawn(^|| detw(a1));
        \\    let h2 = thread::spawn(^|| detw(a2));
        \\    let h3 = thread::spawn(^|| detw(a3));
        \\    let h4 = thread::spawn(^|| detw(a4));
        \\    let h5 = thread::spawn(^|| detw(a5));
        \\    let h6 = thread::spawn(^|| detw(a6));
        \\    let h7 = thread::spawn(^|| detw(a7));
        \\    let h8 = thread::spawn(^|| detw(a8));
        \\    let h9 = thread::spawn(^|| detw(a9));
        \\    let total = h0.join().unwrap() + h1.join().unwrap() + h2.join().unwrap() + h3.join().unwrap() + h4.join().unwrap() + h5.join().unwrap() + h6.join().unwrap() + h7.join().unwrap() + h8.join().unwrap() + h9.join().unwrap();
        \\    return total;
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "main.sla",
        ".sla-cache/sab/main.sab",
        stderr_fw.writer(),
        .{
            .prune_for_entry_function = "main",
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var seen = std.array_list.Managed(i64).init(std.testing.allocator);
    defer seen.deinit();
    for (module.function_sigs) |fsig| {
        const marker = "sla_thread_worker_";
        const pos = std.mem.indexOf(u8, fsig.name, marker) orelse continue;
        const num = std.fmt.parseInt(i64, fsig.name[pos + marker.len ..], 10) catch continue;
        try seen.append(num);
    }
    try std.testing.expectEqual(@as(usize, 10), seen.items.len);
    for (seen.items, 0..) |n, i| {
        try std.testing.expectEqual(@as(i64, @intCast(i)), n);
    }
}
test "sla typechecker treats extern move args as consumed for cleanup" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\fn consume_env_handle(handle: u64) -> i32 {
        \\    let status = sa_env_buffer_free(handle);
        \\    return status;
        \\}
    ;

    var parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const prog = try parser.parseProgram();

    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try tc.extern_funcs.put("sa_env_buffer_free", .{
        .name = "sa_env_buffer_free",
        .params = &.{contract_parser.Param{
            .name = "buffer",
            .ty = "u64",
            .is_borrow = false,
            .is_move = true,
        }},
        .ret_ty = "i32",
    });

    try tc.checkProgram(prog);

    const ret_stmt = prog.program.decls[0].func_decl.body[1];
    if (tc.cleanups.get(ret_stmt)) |cleanup| {
        for (cleanup.items) |name| {
            try std.testing.expect(!std.mem.eql(u8, name, "handle"));
        }
    }
}

test "sla sa codegen does not release extern move field temps" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const contract_source =
        \\@extern consume_handle(^buffer: u64) -> i32
    ;
    const source =
        \\@import "move_abi.sai"
        \\
        \\struct HandleBox {
        \\    handle: u64,
        \\}
        \\
        \\fn release_box(value: HandleBox) -> i32 {
        \\    let status = consume_handle(value.handle);
        \\    return status;
        \\}
        \\
        \\@test "extern move field temp"() {
        \\    let value = HandleBox { handle: 7u64 };
        \\    let status = release_box(value);
        \\    if status != 0 { panic(25025); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "move_abi.sai", .data = contract_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaString(
        arena.allocator(),
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    const prefix = "call @consume_handle(^";
    const call_pos = std.mem.indexOf(u8, sa_code, prefix) orelse return error.TestUnexpectedResult;
    const reg_start = call_pos + prefix.len;
    const reg_tail = sa_code[reg_start..];
    const reg_end = std.mem.indexOfScalar(u8, reg_tail, ')') orelse return error.TestUnexpectedResult;
    const reg = reg_tail[0..reg_end];
    const release_line = try std.fmt.allocPrint(arena.allocator(), "    !{s}\n", .{reg});

    try std.testing.expect(std.mem.indexOf(u8, sa_code, release_line) == null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla typechecker restores fallthrough ownership after terminating move branch" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\struct Item { value: i64 }
        \\
        \\fn release_branch(flag: bool) -> void {
        \\    let value = Item { value: 1 };
        \\    if flag {
        \\        let moved = value;
        \\        !moved;
        \\        return;
        \\    };
        \\    !value;
        \\}
    ;

    var parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const prog = try parser.parseProgram();
    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try tc.checkProgram(prog);
}

test "sla typechecker merges if let ownership using live branches" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\@import "sa_std/core/option.sa"
        \\struct Item { value: i64 }
        \\
        \\fn then_terminates(first: Option<i64>, second: Option<i64>) -> void {
        \\    let value = Item { value: 1 };
        \\    if let Some(first_value) = first && let Some(second_value) = second {
        \\        let moved = value;
        \\        !moved;
        \\        return;
        \\    } else {};
        \\    !value;
        \\}
        \\
        \\fn else_terminates(first: Option<i64>, second: Option<i64>) -> void {
        \\    let value = Item { value: 1 };
        \\    if let Some(first_value) = first && let Some(second_value) = second {
        \\    } else {
        \\        let moved = value;
        \\        !moved;
        \\        return;
        \\    };
        \\    !value;
        \\}
    ;

    var parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const prog = try parser.parseProgram();
    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try tc.checkProgram(prog);
}

test "shared multi-branch ownership state intersects live arms" {
    const active_consumed = [_]control_flow_rules.ValueState{ .active, .consumed, .active };
    const active_uninitialized = [_]control_flow_rules.ValueState{ .active, .uninitialized };
    const all_consumed = [_]control_flow_rules.ValueState{ .consumed, .consumed };
    try std.testing.expectEqual(control_flow_rules.MultiBranchStateMergeAction.restore_pre, control_flow_rules.planMultiBranchStateMerge(0));
    try std.testing.expectEqual(control_flow_rules.MultiBranchStateMergeAction.restore_single, control_flow_rules.planMultiBranchStateMerge(1));
    try std.testing.expectEqual(control_flow_rules.MultiBranchStateMergeAction.intersect_live, control_flow_rules.planMultiBranchStateMerge(2));
    try std.testing.expectEqual(control_flow_rules.ValueState.consumed, control_flow_rules.intersectLiveBranchValueStates(&active_consumed));
    try std.testing.expectEqual(control_flow_rules.ValueState.uninitialized, control_flow_rules.intersectLiveBranchValueStates(&active_uninitialized));
    try std.testing.expectEqual(control_flow_rules.ValueState.consumed, control_flow_rules.intersectLiveBranchValueStates(&all_consumed));
}

test "sla typechecker merges match and switch ownership using live arms" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\@import "sa_std/core/option.sa"
        \\enum Choice { Keep, Stop }
        \\struct Item { value: i64 }
        \\
        \\fn match_owner(choice: Choice) -> void {
        \\    let value = Item { value: 1 };
        \\    match choice {
        \\        Choice::Keep => {},
        \\        Choice::Stop => {
        \\            let moved = value;
        \\            !moved;
        \\            return;
        \\        },
        \\    };
        \\    !value;
        \\}
        \\
        \\fn option_match_owner(choice: Option<i64>) -> void {
        \\    let value = Item { value: 1 };
        \\    match choice {
        \\        Some(item) => {},
        \\        None => {
        \\            let moved = value;
        \\            !moved;
        \\            return;
        \\        },
        \\    };
        \\    !value;
        \\}
        \\
        \\fn switch_owner(flag: bool) -> void {
        \\    let value = Item { value: 1 };
        \\    switch flag {
        \\        true => {},
        \\        false => {
        \\            let moved = value;
        \\            !moved;
        \\            return;
        \\        },
        \\    };
        \\    !value;
        \\}
    ;

    var parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const prog = try parser.parseProgram();
    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try tc.checkProgram(prog);
}

test "sla typechecker cleans borrow locals on loop jumps" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\struct Item { value: i64 }
        \\
        \\fn jump_cleanup(value: &Item, flag: bool) -> void {
        \\    while flag {
        \\        let borrowed: &Item = value;
        \\        if borrowed.value == 0 {
        \\            continue;
        \\        };
        \\        break;
        \\    }
        \\}
    ;

    var parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const prog = try parser.parseProgram();
    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try tc.checkProgram(prog);

    var saw_break_cleanup = false;
    var saw_continue_cleanup = false;
    var iter = tc.cleanups.iterator();
    while (iter.next()) |entry| {
        const jump = entry.key_ptr.*.*;
        if (jump != .break_stmt and jump != .continue_stmt) continue;
        for (entry.value_ptr.items) |name| {
            if (!std.mem.eql(u8, name, "borrowed")) continue;
            if (jump == .break_stmt) saw_break_cleanup = true;
            if (jump == .continue_stmt) saw_continue_cleanup = true;
        }
    }
    try std.testing.expect(saw_break_cleanup);
    try std.testing.expect(saw_continue_cleanup);
}

test "sla typechecker accepts else if chains" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\fn classify(x: i64) -> i64 {
        \\    if x < 0 {
        \\        return 0;
        \\    } else if x == 0 {
        \\        return 1;
        \\    } else {
        \\        return 2;
        \\    };
        \\}
        \\
        \\fn pick(x: i64) -> i64 {
        \\    let v = if x < 0 { 0 } else if x == 0 { 1 } else { 2 };
        \\    return v;
        \\}
    ;

    var parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const prog = try parser.parseProgram();

    // `else if` normalizes to an explicit else block whose single statement is
    // the nested if wrapped in expr_stmt, matching `else { if ...; }`.
    const classify_if = prog.program.decls[0].func_decl.body[0].expr_stmt.if_expr;
    const else_block = classify_if.else_block orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(usize, 1), else_block.len);
    try std.testing.expect(else_block[0].* == .expr_stmt);
    try std.testing.expect(else_block[0].expr_stmt.* == .if_expr);

    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try tc.checkProgram(prog);
}

test "sla sa codegen lowers else if chains" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\fn classify(x: i64) -> i64 {
        \\    if x < 0 {
        \\        return 0;
        \\    } else if x == 0 {
        \\        return 1;
        \\    } else {
        \\        return 2;
        \\    };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaString(
        arena.allocator(),
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    // A three-way chain is two chained ifs: one conditional branch each, and
    // every branch label must be defined exactly once.
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, sa_code, "\n    br "));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, sa_code, "\nL_ELSE_"));
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sa loop backedges require live body fallthrough" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\fn while_break() -> i64 {
        \\    let value: i64 = 1;
        \\    while value > 0 {
        \\        break;
        \\    }
        \\    return value;
        \\}
        \\
        \\fn for_break() -> i64 {
        \\    for i in 0..1 {
        \\        break;
        \\    }
        \\    return 1;
        \\}
        \\
        \\@test "terminated loops"() {
        \\    if while_break() != 1 { panic(30932); };
        \\    if for_break() != 1 { panic(30933); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, sa_code, "jmp L_WHILE_HEAD"));
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, sa_code, "jmp L_LOOP_HEAD"));
}

test "sla sab filtered primitive call temp remains in test scope" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_refcell_owner_release_direct.sla",
        ".sla-cache/sab/filtered_loop_scope_test.sab",
        stderr_fw.writer(),
        .{
            .test_filter = "refcell loop jumps release active borrow handles",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var test_sig_index: ?usize = null;
    for (module.function_sigs, 0..) |fsig, idx| {
        if (fsig.kind != .test_func) continue;
        test_sig_index = idx;
        break;
    }
    const selected_sig_index = test_sig_index orelse return error.TestUnexpectedResult;
    const selected_sig = &module.function_sigs[selected_sig_index];
    const body_end = if (selected_sig_index + 1 < module.function_sigs.len)
        module.function_sigs[selected_sig_index + 1].entry_inst_idx
    else
        module.instructions.len;

    var call_arg_name: ?[]const u8 = null;
    for (module.instructions[selected_sig.entry_inst_idx..body_end]) |item| {
        if (item.kind != .call) continue;
        for (item.operands) |operand| {
            if (operand != .text) continue;
            const marker = "@sla__owner_release_loop_return_move_value(";
            const start = std.mem.indexOf(u8, operand.text, marker) orelse continue;
            const args_start = start + marker.len;
            const args_end = std.mem.indexOfScalarPos(u8, operand.text, args_start, ')') orelse continue;
            call_arg_name = std.mem.trim(u8, operand.text[args_start..args_end], " \t\r\n");
            break;
        }
        if (call_arg_name != null) break;
    }
    const arg_name = call_arg_name orelse return error.TestUnexpectedResult;

    var arg_id: ?u32 = null;
    for (module.symbols, 0..) |name, idx| {
        if (std.mem.eql(u8, name, arg_name)) {
            arg_id = @intCast(idx);
            break;
        }
    }
    const selected_arg_id = arg_id orelse return error.TestUnexpectedResult;
    var in_scope = false;
    for (selected_sig.reg_ids) |reg_id| {
        if (reg_id == selected_arg_id) in_scope = true;
    }
    try std.testing.expect(in_scope);
}

test "sla typechecker cleans borrow locals on try propagation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\@import "sa_std/core/option.sa"
        \\struct Item { value: i64 }
        \\
        \\fn propagate(value: &Item, maybe: Option<i64>) -> Option<i64> {
        \\    let borrowed: &Item = value;
        \\    let inner = maybe?;
        \\    return Some(inner + borrowed.value);
        \\}
    ;

    var parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const prog = try parser.parseProgram();
    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try tc.checkProgram(prog);

    var saw_try_cleanup = false;
    var iter = tc.cleanups.iterator();
    while (iter.next()) |entry| {
        if (entry.key_ptr.*.* != .try_expr) continue;
        for (entry.value_ptr.items) |name| {
            if (std.mem.eql(u8, name, "borrowed")) saw_try_cleanup = true;
        }
    }
    try std.testing.expect(saw_try_cleanup);
}

test "sla typechecker plans exact explicit return cleanup" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\struct Item { value: i64 }
        \\
        \\fn read(value: &Item) -> i64 {
        \\    let borrowed: &Item = value;
        \\    return borrowed.value;
        \\}
        \\
        \\fn transfer(value: &Item) -> &Item {
        \\    let borrowed: &Item = value;
        \\    return borrowed;
        \\}
    ;

    var parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const prog = try parser.parseProgram();
    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try tc.checkProgram(prog);

    const read_return = prog.program.decls[1].func_decl.body[1];
    const transfer_return = prog.program.decls[2].func_decl.body[1];
    const read_cleanup = tc.cleanups.get(read_return) orelse return error.TestUnexpectedResult;
    var read_releases_borrowed = false;
    for (read_cleanup.items) |name| {
        if (std.mem.eql(u8, name, "borrowed")) read_releases_borrowed = true;
    }
    try std.testing.expect(read_releases_borrowed);

    if (tc.cleanups.get(transfer_return)) |transfer_cleanup| {
        for (transfer_cleanup.items) |name| {
            try std.testing.expect(!std.mem.eql(u8, name, "borrowed"));
            try std.testing.expect(!std.mem.eql(u8, name, "value"));
        }
    }
}

test "sla generated async exits forget stored state inputs" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };
    const source =
        \\@import "sa_std/future.sa"
        \\@import "sa_std/core/task.sa"
        \\
        \\async fn generated_exit(unused: i64) -> i64 {
        \\    let value = future::defer_ready(41).await;
        \\    return value + 1;
        \\}
        \\
        \\@test "generated async exit"() {
        \\    let fut = generated_exit(7);
        \\    let task = task::new(fut);
        \\    task::poll(task);
        \\    task::poll(task);
        \\    if task::result(task) != 42 { panic(30948); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    const function_start = std.mem.indexOf(u8, sa_code, "@sla__generated_exit(unused: i64) -> ptr:") orelse return error.TestUnexpectedResult;
    const function_tail = sa_code[function_start..];
    const function_end = std.mem.indexOfPos(u8, function_tail, 1, "\n@") orelse function_tail.len;
    const function_body = function_tail[0..function_end];
    const state_store = std.mem.indexOf(u8, function_body, " as ptr\n") orelse return error.TestUnexpectedResult;
    const store_line_start = std.mem.lastIndexOfScalar(u8, function_body[0..state_store], '\n') orelse return error.TestUnexpectedResult;
    const store_line = function_body[store_line_start + 1 .. state_store];
    const comma = std.mem.lastIndexOfScalar(u8, store_line, ',') orelse return error.TestUnexpectedResult;
    const stored_state = std.mem.trim(u8, store_line[comma + 1 ..], " \t");
    // The stored state input was moved into the async state: the ctor
    // must forget (^) it, never release (!) it — releasing frees the
    // state the parent now owns (async UAF-STATE cluster 1).
    const forget_line = try std.fmt.allocPrint(arena.allocator(), "    ^{s}\n", .{stored_state});
    try std.testing.expect(std.mem.indexOfPos(u8, function_body, state_store, forget_line) != null);
    const release_line = try std.fmt.allocPrint(arena.allocator(), "    !{s}\n", .{stored_state});
    try std.testing.expect(std.mem.indexOf(u8, function_body, release_line) == null);
    try std.testing.expect(std.mem.indexOf(u8, function_body, "    !unused\n") != null);
}

test "sla sab borrow alias return keeps source register" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_explicit_borrow_return_direct.sla",
        ".sla-cache/sab/borrow_alias_return_test.sab",
        stderr_fw.writer(),
        .{},
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);
    var function_index: ?usize = null;
    for (module.function_sigs, 0..) |fsig, idx| {
        if (std.mem.eql(u8, fsig.name, "sla__explicit_borrow_alias")) {
            function_index = idx;
            break;
        }
    }
    const idx = function_index orelse return error.TestUnexpectedResult;
    const fsig = module.function_sigs[idx];
    try std.testing.expectEqual(@as(usize, 1), fsig.param_ids.len);
    const body_end = if (idx + 1 < module.function_sigs.len) module.function_sigs[idx + 1].entry_inst_idx else module.instructions.len;
    var saw_return = false;
    for (module.instructions[fsig.entry_inst_idx..body_end]) |item| {
        try std.testing.expect(item.kind != .move_);
        if (item.kind != .return_) continue;
        try std.testing.expect(item.operands[0] == .reg);
        try std.testing.expectEqual(fsig.param_ids[0], item.operands[0].reg);
        saw_return = true;
    }
    try std.testing.expect(saw_return);
}

test "sla typechecker records exact await pending cleanup" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const source =
        \\async fn pending_cleanup(unused: i64, fut: future<i64>) -> i64 {
        \\    let held = unused + 1;
        \\    let value = fut.await;
        \\    return value;
        \\}
    ;

    var parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const prog = try parser.parseProgram();
    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try tc.checkProgram(prog);

    const await_expr = prog.program.decls[0].func_decl.body[1].let_stmt.value;
    try std.testing.expect(await_expr.* == .await_expr);
    const cleanup = tc.await_cleanups.get(await_expr) orelse return error.TestUnexpectedResult;
    var saw_unused = false;
    var saw_held = false;
    for (cleanup.items) |name| {
        if (std.mem.eql(u8, name, "unused")) saw_unused = true;
        if (std.mem.eql(u8, name, "held")) saw_held = true;
        try std.testing.expect(!std.mem.eql(u8, name, "fut"));
    }
    try std.testing.expect(saw_unused);
    try std.testing.expect(saw_held);
}

test "sla empty void exits keep caller managed parameters" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const sa_code = (try compileSlaToSaString(
        arena.allocator(),
        "tests/test_unit_empty_void_exit_cleanup_direct.sla",
        ".sla-cache/empty_void_exit_test.sa",
        stderr_fw.writer(),
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    for ([_][]const u8{ "@sla__empty_void_borrow(&value: ptr):", "@sla__empty_void_owned(^value: ptr):" }) |header| {
        const start = std.mem.indexOf(u8, sa_code, header) orelse return error.TestUnexpectedResult;
        const tail = sa_code[start..];
        const end = std.mem.indexOfPos(u8, tail, 1, "\n@") orelse tail.len;
        const body = tail[0..end];
        try std.testing.expect(std.mem.indexOf(u8, body, "    return\n") != null);
        // STD-HYGIENE E2: void fall-off exits now emit the root-scope
        // exit cleanups (checker fn_exit_cleanups) in the implicit
        // epilogue, so an empty void body DOES release its parameters
        // before return; the widened host verifier requires it (a live
        // borrow/owned parameter at function exit is a MemoryLeak).
        // This assertion previously pinned the pre-fix shape.
        try std.testing.expect(std.mem.indexOf(u8, body, "    !value\n") != null);
    }
}

test "sla shared static call plan emits void calls without result registers" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\fn consume(value: i32) {
        \\}
        \\
        \\@test "void static call plan"() {
        \\    consume(7);
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
        .{
            .test_filter = "void static call plan",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    try std.testing.expect(std.mem.indexOf(u8, sa_code, "    call @sla__consume(") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, " = call @sla__consume(") == null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);

    try stderr_fw.writer().flush();
    stderr_buf.clearRetainingCapacity();
    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "main.sla",
        ".sla-cache/sab/void_static_call_plan.sab",
        stderr_fw.writer(),
        .{
            .test_filter = "void static call plan",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    const disasm = try sci_bridge.disasmSabAlloc(arena.allocator(), sab_bytes);
    try std.testing.expect(std.mem.indexOf(u8, disasm, "@sla__consume") != null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sa codegen frees owned String and Vec params deeply" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    // F-perf-2 regression: by-value String/Vec parameters own their heap
    // buffer, but the SA-text emitter never registered them in the drop
    // sets, so function-exit cleanup emitted a bare `!param` register
    // release and leaked the buffer (only the Vec struct was freed).
    const source =
        \\@import "sa_std/string.sa"
        \\@import "sa_std/vec.sa"
        \\
        \\fn getlen(text: String) -> u64 {
        \\    let n: u64 = len(text);
        \\    return n;
        \\}
        \\
        \\fn sumv(v: Vec<i32>) -> i64 {
        \\    let total: i64 = 0;
        \\    let i: i64 = 0;
        \\    let cnt = len(v) as i64;
        \\    while i < cnt {
        \\        total = total + (v[i] as i64);
        \\        i = i + 1;
        \\    }
        \\    return total;
        \\}
        \\
        \\@test "param drops"() {
        \\    let s: String = format("hello world");
        \\    if getlen(s) != 11 { panic(25011); };
        \\    let values: Vec<i32> = Vec::new();
        \\    values.push(4);
        \\    values.push(5);
        \\    if sumv(values) != 9 { panic(25012); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
        .{
            .test_filter = "param drops",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    try std.testing.expect(std.mem.indexOf(u8, sa_code, "EXPAND STRING_BUF_FREE text") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "EXPAND VEC_FREE v") != null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab codegen frees owned String values deeply" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    // F-perf-2 regression: the SAB emitter cleaned owned String values up
    // with a bare `release` (locals, reassignment predecessors) or a
    // bookkeeping `move_` (by-value params). SAB `release` frees only the
    // Vec struct allocation, so every dropped String leaked its heap
    // buffer. Cleanup must call @sa_vec_free, which releases both.
    const source =
        \\@import "sa_std/ptr.sa"
        \\@import "sa_std/string.sa"
        \\
        \\fn view_only(text: String) -> u64 {
        \\    let n: u64 = len(text);
        \\    return n;
        \\}
        \\
        \\fn accumulate(p: ptr, n: u64) -> String {
        \\    let out: String = format("");
        \\    let i: u64 = 0;
        \\    while i < n {
        \\        let one: [u8; 1] = [PTR_BYTE_AT(p, i)];
        \\        let s: String = one.iter().collect<String>();
        \\        out = format("{}{}", out, s);
        \\        i = i + 1;
        \\    }
        \\    return out;
        \\}
        \\
        \\@test "sab string drops"() {
        \\    let s: String = format("hello world");
        \\    if view_only(s) != 11 { panic(25021); };
        \\    let p: ptr = STR_PTR("127.0.0.1");
        \\    let built: String = accumulate(p, 9);
        \\    if len(built) != 9 { panic(25022); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "main.sla",
        ".sla-cache/sab/sab_string_drops.sab",
        stderr_fw.writer(),
        .{
            .test_filter = "sab string drops",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    const disasm = try sci_bridge.disasmSabAlloc(arena.allocator(), sab_bytes);

    // The by-value String param of view_only must be dropped with a
    // @sa_vec_free call inside view_only's own instruction range.
    const view_start = std.mem.indexOf(u8, disasm, "func_decl $sla__view_only") orelse return error.TestUnexpectedResult;
    const view_rest = disasm[view_start..];
    const view_end = std.mem.indexOf(u8, view_rest, "\nfunc_decl ") orelse view_rest.len;
    try std.testing.expect(std.mem.indexOf(u8, view_rest[0..view_end], "call \"@sa_vec_free\"") != null);

    // accumulate's loop must drop the reassignment predecessor of `out`
    // and the per-iteration `s`: at least two @sa_vec_free calls in its
    // instruction range.
    const acc_start = std.mem.indexOf(u8, disasm, "func_decl $sla__accumulate") orelse return error.TestUnexpectedResult;
    const acc_rest = disasm[acc_start..];
    const acc_end = std.mem.indexOf(u8, acc_rest, "\nfunc_decl ") orelse acc_rest.len;
    try std.testing.expect(std.mem.count(u8, acc_rest[0..acc_end], "call \"@sa_vec_free\"") >= 2);

    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla reachability merges only call facts shared by every caller" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var analysis = ReachabilityAnalysis.init(allocator, true);
    defer analysis.deinit();
    var first = SyntacticFactSet.init(allocator);
    defer first.deinit();
    try first.putKnownIntField("change", "reason", 4);
    try first.putKnownBoolField("change", "has_active_file", true);
    try first.putLocalType("change", "MiniSnapshotChange");
    try std.testing.expect(try analysis.mergeFunctionFacts("warm", &first));

    var second = SyntacticFactSet.init(allocator);
    defer second.deinit();
    try second.putKnownIntField("change", "reason", 1);
    try second.putKnownBoolField("change", "has_active_file", true);
    try second.putLocalType("change", "MiniSnapshotChange");
    try std.testing.expect(try analysis.mergeFunctionFacts("warm", &second));

    const merged = &analysis.function_facts.getPtr("warm").?.facts;
    try std.testing.expectEqual(@as(?i64, null), merged.getKnownIntField("change", "reason"));
    try std.testing.expectEqual(@as(?bool, true), merged.getKnownBoolField("change", "has_active_file"));
    try std.testing.expectEqualStrings("MiniSnapshotChange", merged.getLocalType("change").?);
}

test "sla pre-typecheck pruning keeps for-in protocol methods" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\struct Items {
        \\    len: i64,
        \\}
        \\
        \\impl Items {
        \\    fn iter_len(&self) -> i64 {
        \\        return self.len;
        \\    }
        \\
        \\    fn iter_at(&self, index: i64) -> i32 {
        \\        return index as i32;
        \\    }
        \\}
        \\
        \\@test "protocol"() {
        \\    let items = Items { len: 2 };
        \\    let total: i32 = 0;
        \\    for item in items {
        \\        total = total + item;
        \\    }
        \\    if total != 1 { panic(1); };
        \\}
    ;

    var parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const prog = try parser.parseProgram();
    try pruneTestsByFilter(allocator, prog, "protocol");
    try pruneUnreachableTestFunctionDeclsBeforeTypeCheck(allocator, prog, null, null, true, true);

    var method_count: usize = 0;
    for (prog.program.decls) |decl| {
        if (decl.* == .impl_decl) method_count += decl.impl_decl.methods.len;
    }
    try std.testing.expectEqual(@as(usize, 2), method_count);

    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try tc.checkProgram(prog);

    var reachable = std.StringHashMap(void).init(allocator);
    defer reachable.deinit();
    var worklist = std.array_list.Managed([]const u8).init(allocator);
    defer worklist.deinit();
    for (prog.program.decls) |decl| {
        if (decl.* == .test_decl) try collectReachableBlock(&tc, &reachable, &worklist, decl.test_decl.body);
    }
    try std.testing.expect(reachable.contains("Items_iter_len"));
    try std.testing.expect(reachable.contains("Items_iter_at"));
}

test "sla post-typecheck prune removes statically empty import scan branches" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\struct ImportSpecifierScanResult {
        \\    import_count: int,
        \\}
        \\
        \\fn parse_import_specifiers(text: ptr, text_len: int) -> ImportSpecifierScanResult {
        \\    return ImportSpecifierScanResult { import_count: 0 };
        \\}
        \\
        \\fn program_resolve_module() -> int {
        \\    return dead_resolver();
        \\}
        \\
        \\fn program_resolve_import_scan_for_file(imports: ImportSpecifierScanResult) -> int {
        \\    if imports.import_count >= 1 {
        \\        return program_resolve_module();
        \\    };
        \\    return 0;
        \\}
        \\
        \\fn program_new_single_file(text: ptr, text_len: int) -> int {
        \\    let imports = parse_import_specifiers(text, text_len);
        \\    return program_resolve_import_scan_for_file(imports);
        \\}
        \\
        \\fn project_snapshot_from_single_file(text: ptr, text_len: int) -> int {
        \\    return program_new_single_file(text, text_len);
        \\}
        \\
        \\@test "no import text skips resolver branch"() {
        \\    let text = "let shared = 1;";
        \\    let got = project_snapshot_from_single_file(STR_PTR(text), STR_LEN(text));
        \\    if got != 0 { panic(24046); };
        \\}
        \\
        \\@test "import text keeps resolver branch"() {
        \\    let text = "import value from 'pkg';";
        \\    let got = project_snapshot_from_single_file(STR_PTR(text), STR_LEN(text));
        \\    if got != 0 { panic(24047); };
        \\}
    ;

    var no_import_parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const no_import_prog = try no_import_parser.parseProgram();
    try pruneTestsByFilter(allocator, no_import_prog, "no import text");
    try pruneUnreachableTestFunctionDeclsBeforeTypeCheck(allocator, no_import_prog, null, null, true, true);

    var saw_no_import_program_new = false;
    var saw_no_import_scan = false;
    var saw_no_import_resolver = false;
    for (no_import_prog.program.decls) |decl| {
        if (decl.* != .func_decl) continue;
        if (std.mem.eql(u8, decl.func_decl.name, "program_new_single_file")) saw_no_import_program_new = true;
        if (std.mem.eql(u8, decl.func_decl.name, "program_resolve_import_scan_for_file")) saw_no_import_scan = true;
        if (std.mem.eql(u8, decl.func_decl.name, "program_resolve_module")) saw_no_import_resolver = true;
    }
    try std.testing.expect(saw_no_import_program_new);
    try std.testing.expect(saw_no_import_scan);
    try std.testing.expect(!saw_no_import_resolver);

    var import_parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const import_prog = try import_parser.parseProgram();
    try pruneTestsByFilter(allocator, import_prog, "import text");
    try pruneUnreachableTestFunctionDeclsBeforeTypeCheck(allocator, import_prog, null, null, true, true);

    var saw_import_program_new = false;
    var saw_import_scan = false;
    var saw_import_resolver = false;
    for (import_prog.program.decls) |decl| {
        if (decl.* != .func_decl) continue;
        if (std.mem.eql(u8, decl.func_decl.name, "program_new_single_file")) saw_import_program_new = true;
        if (std.mem.eql(u8, decl.func_decl.name, "program_resolve_import_scan_for_file")) saw_import_scan = true;
        if (std.mem.eql(u8, decl.func_decl.name, "program_resolve_module")) saw_import_resolver = true;
    }
    try std.testing.expect(saw_import_program_new);
    try std.testing.expect(saw_import_scan);
    try std.testing.expect(saw_import_resolver);
}

test "sla test codegen prunes known struct field branches" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\struct TinySession {
        \\    has_scheduled_snapshot_update: bool,
        \\    pending_file_change_count: int,
        \\}
        \\
        \\fn session_empty() -> TinySession {
        \\    return TinySession { has_scheduled_snapshot_update: false, pending_file_change_count: 0 };
        \\}
        \\
        \\fn session_with_update() -> TinySession {
        \\    return TinySession { has_scheduled_snapshot_update: true, pending_file_change_count: 0 };
        \\}
        \\
        \\fn broken_scheduler(session: TinySession) -> TinySession {
        \\    return missing_scheduler(session);
        \\}
        \\
        \\fn cancel_scheduled(session: TinySession) -> TinySession {
        \\    if session.has_scheduled_snapshot_update != false {
        \\        return broken_scheduler(session);
        \\    };
        \\    return session;
        \\}
        \\
        \\@test "false field skips scheduler"() {
        \\    let session = session_empty();
        \\    let canceled = cancel_scheduled(session);
        \\    if canceled.pending_file_change_count != 0 { panic(24049); };
        \\}
        \\
        \\@test "true field keeps scheduler"() {
        \\    let session = session_with_update();
        \\    let canceled = cancel_scheduled(session);
        \\    if canceled.pending_file_change_count != 0 { panic(24050); };
        \\}
    ;

    var false_parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const false_prog = try false_parser.parseProgram();
    try pruneTestsByFilter(allocator, false_prog, "false field");
    try pruneUnreachableTestFunctionDeclsBeforeTypeCheck(allocator, false_prog, null, null, true, true);

    var saw_false_cancel = false;
    var saw_false_broken = false;
    for (false_prog.program.decls) |decl| {
        if (decl.* != .func_decl) continue;
        if (std.mem.eql(u8, decl.func_decl.name, "cancel_scheduled")) saw_false_cancel = true;
        if (std.mem.eql(u8, decl.func_decl.name, "broken_scheduler")) saw_false_broken = true;
    }
    try std.testing.expect(saw_false_cancel);
    try std.testing.expect(!saw_false_broken);

    var true_parser = parser_mod.Parser.initWithDir(allocator, source, ".");
    const true_prog = try true_parser.parseProgram();
    try pruneTestsByFilter(allocator, true_prog, "true field");
    try pruneUnreachableTestFunctionDeclsBeforeTypeCheck(allocator, true_prog, null, null, true, true);

    var saw_true_cancel = false;
    var saw_true_broken = false;
    for (true_prog.program.decls) |decl| {
        if (decl.* != .func_decl) continue;
        if (std.mem.eql(u8, decl.func_decl.name, "cancel_scheduled")) saw_true_cancel = true;
        if (std.mem.eql(u8, decl.func_decl.name, "broken_scheduler")) saw_true_broken = true;
    }
    try std.testing.expect(saw_true_cancel);
    try std.testing.expect(saw_true_broken);
}

test "sla callable index records exported type declarations" {
    const source =
        \\struct IndexedStruct { value: i32 }
        \\enum IndexedEnum { Ready }
        \\trait IndexedTrait { fn value(self) -> i32; }
        \\type IndexedAlias = IndexedStruct;
    ;

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var parser = parser_mod.Parser.init(allocator, source);
    const prog = try parser.parseProgram();

    var index = SlaCallableIndex.init(allocator);
    defer index.deinit();
    try index.addDecls(prog.program.decls);

    try std.testing.expect(index.type_decls.contains("IndexedStruct"));
    try std.testing.expect(index.type_decls.contains("IndexedEnum"));
    try std.testing.expect(index.type_decls.contains("IndexedTrait"));
    try std.testing.expect(index.type_decls.contains("IndexedAlias"));
}

test "sla reachability root scanners skip unchanged sets and honor invalidation" {
    const source =
        \\struct IndexedRoot { value: i32 }
    ;

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var parser = parser_mod.Parser.init(allocator, source);
    const prog = try parser.parseProgram();

    var index = SlaCallableIndex.init(allocator);
    defer index.deinit();
    try index.addDecls(prog.program.decls);
    var referenced = std.StringHashMap(void).init(allocator);
    defer referenced.deinit();
    try referenced.put("IndexedRoot", {});
    var scanned_symbols = std.StringHashMap(void).init(allocator);
    defer scanned_symbols.deinit();
    var scanned_types = std.StringHashMap(void).init(allocator);
    defer scanned_types.deinit();
    var reachable = std.StringHashMap(void).init(allocator);
    defer reachable.deinit();
    var worklist = std.array_list.Managed([]const u8).init(allocator);
    defer worklist.deinit();

    try std.testing.expect(try scanReferencedSymbolRoots(&index, null, null, null, &reachable, &referenced, &scanned_symbols, &worklist));
    try std.testing.expect(!(try scanReferencedSymbolRoots(&index, null, null, null, &reachable, &referenced, &scanned_symbols, &worklist)));
    _ = scanned_symbols.remove("IndexedRoot");
    try std.testing.expect(try scanReferencedSymbolRoots(&index, null, null, null, &reachable, &referenced, &scanned_symbols, &worklist));

    try std.testing.expect(try scanReferencedExportedTypeSignatures(&index, &referenced, &scanned_types));
    try std.testing.expect(!(try scanReferencedExportedTypeSignatures(&index, &referenced, &scanned_types)));
    _ = scanned_types.remove("IndexedRoot");
    try std.testing.expect(try scanReferencedExportedTypeSignatures(&index, &referenced, &scanned_types));
}

test "sla load imported macros parses already expanded source" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const macro_source =
        \\@expand_tuple(1, 1, T) {
        \\[MACRO] EXPANDED_IMPORTED_MACRO %out
        \\    @expand_tuple invalid_after_first_expansion
        \\[END_MACRO]
        \\}
    ;
    const main_source =
        \\@import "expanded_macros.sa"
        \\
        \\@test "expanded macro import"() {
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "expanded_macros.sa", .data = macro_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();

    var macro_tc = type_checker_mod.TypeChecker.init(allocator);
    defer macro_tc.deinit();
    try loadImportedContracts(&macro_tc, allocator, prog, "main.sla", .native, false);

    try std.testing.expect(macro_tc.imported_macros.get("EXPANDED_IMPORTED_MACRO") != null);
}

test "sla contract loader fast paths macro free sources" {
    const contract_only_source =
        \\@extern contract_only() -> i32
        \\// [END_MACRO] without a macro header should not force macro scanning.
    ;
    try std.testing.expect(!expandedSourceMayContainImportedMacros(contract_only_source));
    try std.testing.expect(expandedSourceMayContainImportedMacros(
        \\    [MACRO] CONTRACT_MACRO %out
        \\        %out = 1
        \\    [END_MACRO]
    ));
    try std.testing.expect(!expandedSourceMayContainImports(contract_only_source));
    try std.testing.expect(expandedSourceMayContainImports(
        \\    @import "child.sai"
    ));

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try loadImportedMacrosFromExpandedSource(&tc, allocator, contract_only_source, "contract_only.sai", false);
    try std.testing.expectEqual(@as(usize, 0), tc.imported_macros.count());
}

test "sla imported macro index cache ignores entries keyed without the compiler stamp" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_source =
        \\[MACRO] STAMPED_MACRO %out
        \\    %out = 7
        \\[END_MACRO]
    ;
    // Poison an entry at the legacy (pre-stamp) key: import path +
    // length + source and nothing else. A loader that still keys its
    // cache that way consumes the poisoned record below and never
    // scans the source, so STAMPED_MACRO stays unregistered.
    var legacy_hasher = std.hash.Wyhash.init(0);
    legacy_hasher.update("imported_macros.sa");
    legacy_hasher.update(&std.mem.toBytes(@as(u64, expanded_source.len)));
    legacy_hasher.update(expanded_source);
    const legacy_path = try std.fmt.allocPrint(allocator, ".sla-cache/macros/{s}-{x}.idx", .{ "imported_macros.sa", legacy_hasher.final() });
    try tdir.makePath(".sla-cache/macros");
    try tdir.writeFile(.{ .sub_path = legacy_path, .data = "POISON_MACRO|1|0|0|0||0\n" });

    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try loadImportedMacrosFromExpandedSource(&tc, allocator, expanded_source, "imported_macros.sa", false);

    try std.testing.expect(tc.imported_macros.get("POISON_MACRO") == null);
    try std.testing.expect(tc.imported_macros.get("STAMPED_MACRO") != null);
    // The rescan must have written a fresh entry next to the stale one.
    var cache_dir = try sio.cwd().openDir(".sla-cache/macros", .{ .iterate = true });
    defer cache_dir.close();
    var it = cache_dir.iterate();
    var entries: usize = 0;
    while (try it.next()) |entry| {
        if (entry.kind == .file) entries += 1;
    }
    try std.testing.expectEqual(@as(usize, 2), entries);
}

test "sla load contracts reuses resolved non-sla imports" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const macro_source =
        \\[MACRO] RESOLVED_IMPORT_MACRO %out
        \\    %out = 42
        \\[END_MACRO]
    ;
    const sai_source =
        \\@extern resolved_import_external() -> i32
    ;
    const plain_sa_source =
        \\@helper_plain:
        \\ret
    ;
    const main_source =
        \\@import "imported_macros.sa"
        \\@import "imported_contract.sai"
        \\@import "plain_helper.sa"
        \\
        \\fn main() -> i32 {
        \\    return 0;
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "imported_macros.sa", .data = macro_source });
    try tdir.writeFile(.{ .sub_path = "imported_contract.sai", .data = sai_source });
    try tdir.writeFile(.{ .sub_path = "plain_helper.sa", .data = plain_sa_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();

    var import_modules = SlaModuleTable.init(allocator);
    defer import_modules.deinit();
    var root_import_groups = std.array_list.Managed(SlaResolvedImportGroup).init(allocator);
    defer root_import_groups.deinit();
    var contract_imports = std.array_list.Managed(ResolvedImport).init(allocator);
    defer contract_imports.deinit();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const expanded_prog = try expandSlaImportsWithModuleTable(allocator, prog, "main.sla", &primary_decls, .{}, &import_modules, &root_import_groups, &contract_imports);
    try std.testing.expect(expanded_prog.program.decls.len > 0);
    try std.testing.expectEqual(@as(usize, 2), contract_imports.items.len);

    try tdir.deleteFile("imported_macros.sa");
    try tdir.deleteFile("imported_contract.sai");
    try tdir.deleteFile("plain_helper.sa");

    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try loadImportedContractsFromResolvedImports(&tc, allocator, contract_imports.items, false);

    try std.testing.expect(tc.imported_macros.get("RESOLVED_IMPORT_MACRO") != null);
    try std.testing.expect(tc.extern_funcs.get("resolved_import_external") != null);
}

test "sla test import expansion reuses reachable contracts in final type checker" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const macro_source =
        \\[MACRO] REUSED_REACHABLE_MACRO %out, %value
        \\    %out = add %value, 1
        \\[END_MACRO]
    ;
    const contract_source =
        \\@extern reused_reachable_external(value: i32) -> i32
    ;
    const dep_source =
        \\@import "reachable_macros.sa"
        \\@import "reachable_contract.sai"
        \\
        \\fn reachable_value(value: i32) -> i32 {
        \\    return reused_reachable_external(REUSED_REACHABLE_MACRO(value));
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\@test "reachable contract reuse"() {
        \\    if reachable_value(40) != 42 { panic(24046); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "reachable_macros.sa", .data = macro_source });
    try tdir.writeFile(.{ .sub_path = "reachable_contract.sai", .data = contract_source });
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();

    var import_modules = SlaModuleTable.initWithParserOptions(allocator, .{
        .parse_function_bodies = false,
        .parse_macro_bodies = false,
        .parse_test_bodies = false,
    });
    defer import_modules.deinit();
    var root_import_groups = std.array_list.Managed(SlaResolvedImportGroup).init(allocator);
    defer root_import_groups.deinit();
    var contract_imports = std.array_list.Managed(ResolvedImport).init(allocator);
    defer contract_imports.deinit();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();

    const expanded_prog = try expandSlaImportsWithModuleTableUsingContractTypeChecker(
        allocator,
        prog,
        "main.sla",
        &primary_decls,
        .{
            .prune_for_test_codegen = true,
            .test_filter = "reachable contract reuse",
            .imported_bodies_decl_only = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
        &import_modules,
        &root_import_groups,
        &contract_imports,
        &tc,
    );
    try std.testing.expect(expanded_prog.program.decls.len > 0);
    try std.testing.expect(contract_imports.items.len >= 2);
    try std.testing.expect(tc.imported_macros.get("REUSED_REACHABLE_MACRO") != null);
    try std.testing.expect(tc.extern_funcs.get("reused_reachable_external") != null);

    try tdir.deleteFile("reachable_macros.sa");
    try tdir.deleteFile("reachable_contract.sai");
    try tc.checkProgram(expanded_prog);
}

test "sla test codegen skips contract loading for non contributing imported modules" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dead_source =
        \\@import "dead_contract.sai"
        \\
        \\fn dead_value() -> i32 {
        \\    return dead_external();
        \\}
    ;
    const dead_contract_source =
        \\@extern dead_external(
    ;
    const main_source =
        \\@import "dead.sla"
        \\
        \\fn root_value() -> i32 {
        \\    return 42;
        \\}
        \\
        \\@test "root only"() {
        \\    if root_value() != 42 { panic(24042); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dead.sla", .data = dead_source });
    try tdir.writeFile(.{ .sub_path = "dead_contract.sai", .data = dead_contract_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const compiled = try compileSlaSaTestInput(allocator, "main.sla", stderr_fw.writer(), &.{}, false, false);
    if (compiled) |test_input| {
        defer if (test_input.delete_after) sio.cwd().deleteFile(test_input.path) catch {};
        const sa_code = try sio.cwd().readFileAlloc(allocator, test_input.path, 10 * 1024 * 1024);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "root_value") != null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "dead_external") == null);
    } else {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    }
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test codegen loads contract imports for contributing imported modules" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const macro_source =
        \\[MACRO] USED_IMPORTED_MODULE_MACRO %out, %value
        \\    %out = call @sla__used_macro_helper(%value)
        \\[END_MACRO]
    ;
    const dep_source =
        \\@import "used_macros.sa"
        \\@import "dead_contract.sai"
        \\
        \\fn used_macro_helper(value: i32) -> i32 {
        \\    return value + 1;
        \\}
        \\
        \\fn used_entry() -> i32 {
        \\    return USED_IMPORTED_MODULE_MACRO(41);
        \\}
    ;
    const dead_contract_source =
        \\@extern dead_external(
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\@test "imported module macro direct callee"() {
        \\    if used_entry() != 42 { panic(24043); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "used_macros.sa", .data = macro_source });
    try tdir.writeFile(.{ .sub_path = "dead_contract.sai", .data = dead_contract_source });
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const compiled = try compileSlaSaTestInput(allocator, "main.sla", stderr_fw.writer(), &.{}, false, false);
    if (compiled) |test_input| {
        defer if (test_input.delete_after) sio.cwd().deleteFile(test_input.path) catch {};
        const sa_code = try sio.cwd().readFileAlloc(allocator, test_input.path, 10 * 1024 * 1024);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "EXPAND USED_IMPORTED_MODULE_MACRO") != null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "@sla__used_macro_helper") != null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "dead_external") == null);
    } else {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    }
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test codegen skips contract loading for type only imported modules" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\@import "type_only_contract.sai"
        \\
        \\struct ImportedType {
        \\    value: i32,
        \\}
        \\
        \\fn dead_external_value() -> i32 {
        \\    return type_only_dead_external();
        \\}
    ;
    const dead_contract_source =
        \\@extern type_only_dead_external(
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\@test "imported type only"() {
        \\    let item = ImportedType { value: 42 };
        \\    if item.value != 42 { panic(24044); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "type_only_contract.sai", .data = dead_contract_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const compiled = try compileSlaSaTestInput(allocator, "main.sla", stderr_fw.writer(), &.{}, false, false);
    if (compiled) |test_input| {
        defer if (test_input.delete_after) sio.cwd().deleteFile(test_input.path) catch {};
        const sa_code = try sio.cwd().readFileAlloc(allocator, test_input.path, 10 * 1024 * 1024);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "dead_external_value") == null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "type_only_dead_external") == null);
    } else {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    }
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test codegen loads referenced macro imports from type only modules" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const macro_source =
        \\[MACRO] TYPE_ONLY_INC %out, %value
        \\    %out = add %value, 1
        \\[END_MACRO]
    ;
    const dep_source =
        \\@import "type_only_macros.sa"
        \\@import "dead_contract.sai"
        \\
        \\struct ImportedType {
        \\    value: i32,
        \\}
        \\
        \\fn dead_external_value() -> i32 {
        \\    return type_only_dead_external();
        \\}
    ;
    const dead_contract_source =
        \\@extern type_only_dead_external(
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\@test "imported type only macro surface"() {
        \\    let item = ImportedType { value: 41 };
        \\    if TYPE_ONLY_INC(item.value) != 42 { panic(24045); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "type_only_macros.sa", .data = macro_source });
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "dead_contract.sai", .data = dead_contract_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const compiled = try compileSlaSaTestInput(allocator, "main.sla", stderr_fw.writer(), &.{}, false, false);
    if (compiled) |test_input| {
        defer if (test_input.delete_after) sio.cwd().deleteFile(test_input.path) catch {};
        const sa_code = try sio.cwd().readFileAlloc(allocator, test_input.path, 10 * 1024 * 1024);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "EXPAND TYPE_ONLY_INC") != null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "type_only_dead_external") == null);
    } else {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    }
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla reachable roots keep canonical callable key for temporary mangled method symbols" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\struct ImportedBox {}
        \\
        \\impl ImportedBox {
        \\    fn used(self) -> i32 {
        \\        return 1;
        \\    }
        \\}
    ;
    var parser = parser_mod.Parser.init(allocator, source);
    const prog = try parser.parseProgram();

    var callable_index = SlaCallableIndex.init(allocator);
    defer callable_index.deinit();
    try callable_index.addDecls(prog.program.decls);

    const temp_symbol = try lowering_rules.mangleMethodName(std.testing.allocator, "ImportedBox", "used");
    defer std.testing.allocator.free(temp_symbol);
    const canonical_symbol = callable_index.names.getKey(temp_symbol) orelse return error.TestUnexpectedResult;
    try std.testing.expect(canonical_symbol.ptr != temp_symbol.ptr);

    var reachable = std.StringHashMap(void).init(allocator);
    defer reachable.deinit();
    var referenced_types = std.StringHashMap(void).init(allocator);
    defer referenced_types.deinit();
    var worklist = std.array_list.Managed([]const u8).init(allocator);
    defer worklist.deinit();

    try markSyntacticReachableFunc(&callable_index, null, null, null, null, &reachable, &referenced_types, &worklist, temp_symbol);

    const stored_key = reachable.getKey(temp_symbol) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(canonical_symbol.ptr, stored_key.ptr);
    try std.testing.expectEqual(@as(usize, 1), worklist.items.len);
    try std.testing.expectEqual(canonical_symbol.ptr, worklist.items[0].ptr);
}

test "sla check keeps imported generic function refs from root tests reachable" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\fn imported_drop<T>(raw: *u8) -> void {
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\struct Tiny {}
        \\
        \\fn accept_drop(drop_fn: fn(*u8) -> void) -> void {
        \\}
        \\
        \\@test "root test imported generic fn ref"() {
        \\    accept_drop(imported_drop<Tiny>);
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const expanded_prog = try expandSlaImports(allocator, prog, "main.sla", &primary_decls, .{
        .imported_bodies_decl_only = true,
    });

    var mono = monomorphizer_mod.Monomorphizer.init(allocator);
    defer mono.deinit();
    var specialized_primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    _ = try mono.monomorphize(expanded_prog, &primary_decls, &specialized_primary_decls);
}

test "sla import expansion omits tests from contributing imported modules" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\struct ImportedType {}
        \\
        \\fn imported_helper() -> i32 {
        \\    return 1;
        \\}
        \\
        \\@test "dependency test should stay out of root check"() {
        \\    if imported_helper() != 1 { panic(91001); };
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\fn use_imported_type(value: ImportedType) -> i32 {
        \\    return 1;
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const expanded_prog = try expandSlaImports(allocator, prog, "main.sla", &primary_decls, .{
        .imported_bodies_decl_only = true,
    });

    var saw_imported_type = false;
    var saw_imported_test = false;
    for (expanded_prog.program.decls) |decl| {
        switch (decl.*) {
            .struct_decl => |s| {
                if (std.mem.eql(u8, s.name, "ImportedType")) saw_imported_type = true;
            },
            .test_decl => |t| {
                if (std.mem.eql(u8, t.name, "dependency test should stay out of root check")) saw_imported_test = true;
            },
            else => {},
        }
    }
    try std.testing.expect(saw_imported_type);
    try std.testing.expect(!saw_imported_test);
}

test "sla module namespace call resolves through imported function alias" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\fn imported_a() -> i32 {
        \\    return 7;
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\@test "namespace import call"() {
        \\    let got = dep::imported_a();
        \\    if got != 7 { panic(24013); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__dep__imported_a") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "call @sla__dep__imported_a") != null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);

    var sab_stderr = std.array_list.Managed(u8).init(std.testing.allocator);
    defer sab_stderr.deinit();
    var sab_stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&sab_stderr));
    const sab_compiled = try compileSlaSabTestInput(arena.allocator(), "main.sla", sab_stderr_fw.writer(), &.{}, false, false);
    if (sab_compiled) |compiled| {
        defer if (compiled.delete_after) sio.cwd().deleteFile(compiled.path) catch {};
        const sab_bytes = try sio.cwd().readFileAlloc(arena.allocator(), compiled.path, 10 * 1024 * 1024);
        var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
        defer module.deinit(std.testing.allocator);

        var saw_alias_sig = false;
        for (module.function_sigs) |fsig| {
            if (std.mem.indexOf(u8, fsig.name, "dep__imported_a") != null) saw_alias_sig = true;
        }
        try std.testing.expect(saw_alias_sig);

        const disasm = try sci_bridge.disasmSabAlloc(arena.allocator(), sab_bytes);
        try std.testing.expect(std.mem.indexOf(u8, disasm, "\"@sla__dep__imported_a\"") != null);
    } else {
        try sab_stderr_fw.writer().flush();
        std.debug.print("{s}", .{sab_stderr.items});
        return error.TestUnexpectedResult;
    }
    try sab_stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), sab_stderr.items.len);
}

test "sla imported function aliases retain namespace metadata" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    try tdir.writeFile(.{
        .sub_path = "dep.sla",
        .data =
        \\fn imported_a() -> i32 {
        \\    return 7;
        \\}
        ,
    });
    try tdir.writeFile(.{
        .sub_path = "sibling.sla",
        .data =
        \\fn imported_a() -> i32 {
        \\    return 100;
        \\}
        ,
    });
    try tdir.writeFile(.{
        .sub_path = "main.sla",
        .data =
        \\@import "dep.sla"
        \\@import "sibling.sla"
        \\
        \\fn main() -> i32 {
        \\    return dep::imported_a() + sibling::imported_a();
        \\}
        ,
    });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const main_source = try sio.cwd().readFileAlloc(allocator, "main.sla", 1024 * 1024);
    const expanded_main = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_main, ".");
    const prog = try parser.parseProgram();

    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try registerImportedFunctionAliases(&tc, allocator, prog, "main.sla");

    const dep_meta = tc.resolveFunctionAliasMetadata("dep__imported_a");
    const sibling_meta = tc.resolveFunctionAliasMetadata("sibling__imported_a");
    try std.testing.expect(dep_meta != null);
    try std.testing.expect(sibling_meta != null);
    try std.testing.expectEqualStrings("imported_a", tc.resolveFunctionAlias("dep__imported_a"));
    try std.testing.expectEqualStrings("imported_a", tc.resolveFunctionAlias("sibling__imported_a"));
    try std.testing.expectEqualStrings("dep", dep_meta.?.namespace.?);
    try std.testing.expectEqualStrings("sibling", sibling_meta.?.namespace.?);
    try std.testing.expect(dep_meta.?.module_path != null);
    try std.testing.expect(sibling_meta.?.module_path != null);
    try std.testing.expect(std.mem.endsWith(u8, dep_meta.?.module_path.?, "dep.sla"));
    try std.testing.expect(std.mem.endsWith(u8, sibling_meta.?.module_path.?, "sibling.sla"));

    const main_func = prog.program.decls[2].func_decl;
    const return_expr = main_func.body[0].return_stmt.value.?;
    const dep_call = return_expr.binary_expr.left;
    const sibling_call = return_expr.binary_expr.right;
    try tc.checkProgram(prog);
    try std.testing.expectEqualStrings("imported_a", tc.resolved_call_symbols.get(dep_call).?);
    try std.testing.expectEqualStrings("imported_a", tc.resolved_call_symbols.get(sibling_call).?);
    const dep_call_meta = tc.resolved_call_alias_metadata.get(dep_call);
    const sibling_call_meta = tc.resolved_call_alias_metadata.get(sibling_call);
    try std.testing.expect(dep_call_meta != null);
    try std.testing.expect(sibling_call_meta != null);
    try std.testing.expectEqualStrings("dep", dep_call_meta.?.namespace.?);
    try std.testing.expectEqualStrings("sibling", sibling_call_meta.?.namespace.?);
    try std.testing.expect(std.mem.endsWith(u8, dep_call_meta.?.module_path.?, "dep.sla"));
    try std.testing.expect(std.mem.endsWith(u8, sibling_call_meta.?.module_path.?, "sibling.sla"));
}

test "sla imported aliases reuse parsed module table" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    try tdir.writeFile(.{
        .sub_path = "dep.sla",
        .data =
        \\fn imported_a() -> i32 {
        \\    return 7;
        \\}
        ,
    });
    try tdir.writeFile(.{
        .sub_path = "main.sla",
        .data =
        \\@import "dep.sla"
        \\
        \\fn main() -> i32 {
        \\    return dep::imported_a();
        \\}
        ,
    });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const main_source = try sio.cwd().readFileAlloc(allocator, "main.sla", 1024 * 1024);
    const expanded_main = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_main, ".");
    const prog = try parser.parseProgram();

    var import_modules = SlaModuleTable.init(allocator);
    defer import_modules.deinit();
    var root_import_groups = std.array_list.Managed(SlaResolvedImportGroup).init(allocator);
    defer root_import_groups.deinit();
    var contract_imports = std.array_list.Managed(ResolvedImport).init(allocator);
    defer contract_imports.deinit();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const expanded_prog = try expandSlaImportsWithModuleTable(allocator, prog, "main.sla", &primary_decls, .{}, &import_modules, &root_import_groups, &contract_imports);
    try std.testing.expect(expanded_prog.program.decls.len > 0);

    try tdir.deleteFile("dep.sla");

    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try registerImportedFunctionAliasesFromResolvedImports(&tc, allocator, root_import_groups.items, &import_modules);

    try std.testing.expectEqualStrings("imported_a", tc.resolveFunctionAlias("dep__imported_a"));
    try std.testing.expect(tc.imported_function_signatures.get("dep__imported_a") != null);
}

test "sla module namespace aliases isolate same named imported functions" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    try tdir.writeFile(.{
        .sub_path = "dep.sla",
        .data =
        \\fn imported_a() -> i32 {
        \\    return 7;
        \\}
        ,
    });
    try tdir.writeFile(.{
        .sub_path = "sibling.sla",
        .data =
        \\fn imported_a() -> i32 {
        \\    return 100;
        \\}
        ,
    });
    try tdir.writeFile(.{
        .sub_path = "main.sla",
        .data =
        \\@import "dep.sla"
        \\@import "sibling.sla"
        \\
        \\@test "namespace import collision"() {
        \\    let got = dep::imported_a() + sibling::imported_a();
        \\    if got != 107 { panic(24014); };
        \\};
        ,
    });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var sa_stderr = std.array_list.Managed(u8).init(std.testing.allocator);
    defer sa_stderr.deinit();
    var sa_stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&sa_stderr));
    const sa_code = (try compileSlaToSaStringWithOptions(
        allocator,
        "main.sla",
        "main.test.sa",
        sa_stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try sa_stderr_fw.writer().flush();
        std.debug.print("{s}", .{sa_stderr.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__dep__imported_a") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__sibling__imported_a") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "call @sla__dep__imported_a") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "call @sla__sibling__imported_a") != null);
    try sa_stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), sa_stderr.items.len);

    var sab_stderr = std.array_list.Managed(u8).init(std.testing.allocator);
    defer sab_stderr.deinit();
    var sab_stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&sab_stderr));
    const sab_compiled = try compileSlaSabTestInput(allocator, "main.sla", sab_stderr_fw.writer(), &.{}, false, false);
    if (sab_compiled) |compiled| {
        defer if (compiled.delete_after) sio.cwd().deleteFile(compiled.path) catch {};
        const sab_bytes = try sio.cwd().readFileAlloc(allocator, compiled.path, 10 * 1024 * 1024);
        var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
        defer module.deinit(std.testing.allocator);

        var saw_dep_sig = false;
        var saw_sibling_sig = false;
        for (module.function_sigs) |fsig| {
            if (std.mem.indexOf(u8, fsig.name, "dep__imported_a") != null) saw_dep_sig = true;
            if (std.mem.indexOf(u8, fsig.name, "sibling__imported_a") != null) saw_sibling_sig = true;
        }
        try std.testing.expect(saw_dep_sig);
        try std.testing.expect(saw_sibling_sig);

        const disasm = try sci_bridge.disasmSabAlloc(allocator, sab_bytes);
        try std.testing.expect(std.mem.indexOf(u8, disasm, "\"@sla__dep__imported_a\"") != null);
        try std.testing.expect(std.mem.indexOf(u8, disasm, "\"@sla__sibling__imported_a\"") != null);
    } else {
        try sab_stderr_fw.writer().flush();
        std.debug.print("{s}", .{sab_stderr.items});
        return error.TestUnexpectedResult;
    }
    try sab_stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), sab_stderr.items.len);
}

test "sla reachable collector records namespace alias call targets" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var ret_ty = ast.Type{ .primitive = .i32 };
    var tc = type_checker_mod.TypeChecker.init(allocator);
    defer tc.deinit();
    try tc.registerFunctionAliasWithMetadata("dep__imported_a", "imported_a", "dep", "/tmp/dep.sla");
    try tc.registerFunctionAliasWithMetadata("sibling__imported_a", "imported_a", "sibling", "/tmp/sibling.sla");
    try tc.registerImportedFunctionSignature("imported_a", &.{}, &ret_ty, false, false, false, null);

    var dep_call = ast.Node{ .call_expr = .{
        .func_name = "dep__imported_a",
        .associated_target = null,
        .generics = &.{},
        .args = &.{},
    } };
    var sibling_call = ast.Node{ .call_expr = .{
        .func_name = "sibling__imported_a",
        .associated_target = null,
        .generics = &.{},
        .args = &.{},
    } };
    var left_stmt = ast.Node{ .expr_stmt = &dep_call };
    var right_stmt = ast.Node{ .expr_stmt = &sibling_call };
    var test_node = ast.Node{ .test_decl = .{
        .name = "namespace alias reachability",
        .is_ignored = false,
        .should_panic = false,
        .body = &.{ &left_stmt, &right_stmt },
    } };
    var program = ast.Node{ .program = .{ .decls = &.{&test_node} } };
    try tc.checkProgram(&program);

    var reachable = std.StringHashMap(void).init(allocator);
    var worklist = std.array_list.Managed([]const u8).init(allocator);
    try collectReachableExpr(&tc, &reachable, &worklist, &dep_call);
    try collectReachableExpr(&tc, &reachable, &worklist, &sibling_call);

    try std.testing.expect(reachable.contains("dep__imported_a"));
    try std.testing.expect(reachable.contains("sibling__imported_a"));
    try std.testing.expect(!reachable.contains("imported_a"));
    try std.testing.expectEqual(@as(usize, 0), worklist.items.len);
}

test "sla module exports index records per-module function sources" {
    // The ModuleGraph foundation: SlaModuleExports must index each module's
    // exported symbols and SlaCallableIndex must record the owning module path
    // for every reachable callable, so future lazy typecheck can resolve calls
    // by module-qualified lookup instead of flattening every imported body.
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\@import "child.sla"
        \\
        \\fn imported_a() -> i32 {
        \\    return imported_helper();
        \\};
        \\
        \\fn imported_helper() -> i32 {
        \\    return 7;
        \\};
        \\
        \\fn unreachable_import() -> i32 {
        \\    return 99;
        \\};
        \\
        \\const IMPORTED_VALUE: i32 = 9;
        \\
        \\macro imported_macro(value) {
        \\    return value;
        \\}
        \\
        \\struct ImportedTag {
        \\    value: i32,
        \\}
        \\
        \\impl ImportedTag {
        \\    fn tag_method(self) -> i32 {
        \\        return self.value;
        \\    }
        \\}
    ;
    const child_source =
        \\struct ChildExport {
        \\    value: i32,
        \\}
    ;
    const sibling_source =
        \\fn imported_a() -> i32 {
        \\    return 100;
        \\};
        \\
        \\struct ImportedTag {
        \\    value: i64,
        \\}
        \\
        \\const IMPORTED_VALUE: i32 = 100;
        \\
        \\macro imported_macro(value) {
        \\    return value;
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\@import "sibling.sla"
        \\
        \\@test "exports index path"() {
        \\    let got = imported_a();
        \\    if got != 7 { panic(24010); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "child.sla", .data = child_source });
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "sibling.sla", .data = sibling_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const expanded_prog = try expandSlaImports(allocator, prog, "main.sla", &primary_decls, .{
        .prune_for_test_codegen = true,
    });

    // After expansion the reachable helper `imported_helper` and `imported_a`
    // from dep.sla must be present, while `unreachable_import` is pruned.
    var saw_a = false;
    var saw_helper = false;
    var saw_unreachable = false;
    for (expanded_prog.program.decls) |decl| {
        if (decl.* != .func_decl) continue;
        if (std.mem.eql(u8, decl.func_decl.name, "imported_a")) saw_a = true;
        if (std.mem.eql(u8, decl.func_decl.name, "imported_helper")) saw_helper = true;
        if (std.mem.eql(u8, decl.func_decl.name, "unreachable_import")) saw_unreachable = true;
    }
    try std.testing.expect(saw_a);
    try std.testing.expect(saw_helper);
    try std.testing.expect(!saw_unreachable);

    // Now verify the ModuleGraph foundation directly: build a SlaModuleTable,
    // parse dep.sla, and confirm exports.type_decls / function_decls capture
    // the right surface and SlaCallableIndex records per-symbol module source.
    const main_resolved = (try readImportFileIfExists(allocator, "main.sla")).?;
    const resolved_imports = try resolveImportFiles(allocator, ".", "dep.sla", "main.sla");
    const sibling_resolved_imports = try resolveImportFiles(allocator, ".", "sibling.sla", "main.sla");
    var modules = SlaModuleTable.init(allocator);
    defer modules.deinit();
    const main_module = try modules.getOrParse(main_resolved);
    var dep_module: ?*SlaModule = null;
    for (resolved_imports) |resolved| {
        if (!std.mem.endsWith(u8, resolved.path, ".sla")) continue;
        dep_module = try modules.getOrParse(resolved);
        break;
    }
    var sibling_module: ?*SlaModule = null;
    for (sibling_resolved_imports) |resolved| {
        if (!std.mem.endsWith(u8, resolved.path, ".sla")) continue;
        sibling_module = try modules.getOrParse(resolved);
        break;
    }
    try std.testing.expect(dep_module != null);
    try std.testing.expect(sibling_module != null);
    try std.testing.expectEqual(@as(usize, 2), main_module.resolved_module_imports.len);
    const dep = dep_module.?;
    const sibling = sibling_module.?;

    // SlaModuleExports indexes each module's exported surface by kind.
    try std.testing.expect(dep.exports.exportsFunction("imported_a"));
    try std.testing.expect(dep.exports.exportsFunction("imported_helper"));
    try std.testing.expect(dep.exports.exportsFunction("unreachable_import"));
    try std.testing.expect(dep.exports.exportsType("ImportedTag"));
    try std.testing.expect(dep.exports.exportsConst("IMPORTED_VALUE"));
    try std.testing.expect(dep.exports.exportsMacro("imported_macro"));
    try std.testing.expect(!dep.exports.exportsFunction("NotInDep"));

    const imported_type_sig = dep.exports.typeSignature("ImportedTag");
    try std.testing.expect(imported_type_sig != null);
    try std.testing.expect(std.mem.eql(u8, imported_type_sig.?.name, "ImportedTag"));
    try std.testing.expectEqual(SlaModuleExports.TypeKind.struct_decl, imported_type_sig.?.kind);
    try std.testing.expectEqual(@as(usize, 0), imported_type_sig.?.generics.len);
    try std.testing.expect(std.mem.eql(u8, imported_type_sig.?.module_path, dep.path));

    // Exported function signatures are indexed separately from bodies, giving
    // future lazy typecheck a signature surface to consult before opening a
    // reachable imported body.
    const imported_sig = dep.exports.functionSignature("imported_a");
    try std.testing.expect(imported_sig != null);
    try std.testing.expect(std.mem.eql(u8, imported_sig.?.name, "imported_a"));
    try std.testing.expectEqual(@as(usize, 0), imported_sig.?.params.len);
    try std.testing.expect(imported_sig.?.ret_ty.* == .primitive);
    try std.testing.expectEqual(ast.Primitive.i32, imported_sig.?.ret_ty.primitive);
    try std.testing.expect(!imported_sig.?.is_extern);
    try std.testing.expect(std.mem.eql(u8, imported_sig.?.module_path, dep.path));

    const imported_const_sig = dep.exports.constSignature("IMPORTED_VALUE");
    try std.testing.expect(imported_const_sig != null);
    try std.testing.expect(std.mem.eql(u8, imported_const_sig.?.name, "IMPORTED_VALUE"));
    try std.testing.expect(imported_const_sig.?.ty != null);
    try std.testing.expect(imported_const_sig.?.ty.?.* == .primitive);
    try std.testing.expectEqual(ast.Primitive.i32, imported_const_sig.?.ty.?.primitive);
    try std.testing.expect(std.mem.eql(u8, imported_const_sig.?.module_path, dep.path));

    const imported_macro_sig = dep.exports.macroSignature("imported_macro");
    try std.testing.expect(imported_macro_sig != null);
    try std.testing.expect(std.mem.eql(u8, imported_macro_sig.?.name, "imported_macro"));
    try std.testing.expectEqual(@as(usize, 1), imported_macro_sig.?.params.len);
    try std.testing.expect(std.mem.eql(u8, imported_macro_sig.?.params[0], "value"));
    try std.testing.expect(std.mem.eql(u8, imported_macro_sig.?.module_path, dep.path));

    const qualified_dep_fn = modules.functionSignature(dep.path, "imported_a");
    const qualified_sibling_fn = modules.functionSignature(sibling.path, "imported_a");
    try std.testing.expect(qualified_dep_fn != null);
    try std.testing.expect(qualified_sibling_fn != null);
    try std.testing.expect(std.mem.eql(u8, qualified_dep_fn.?.module_path, dep.path));
    try std.testing.expect(std.mem.eql(u8, qualified_sibling_fn.?.module_path, sibling.path));

    const qualified_dep_type = modules.typeSignature(dep.path, "ImportedTag");
    const qualified_sibling_type = modules.typeSignature(sibling.path, "ImportedTag");
    try std.testing.expect(qualified_dep_type != null);
    try std.testing.expect(qualified_sibling_type != null);
    try std.testing.expect(std.mem.eql(u8, qualified_dep_type.?.module_path, dep.path));
    try std.testing.expect(std.mem.eql(u8, qualified_sibling_type.?.module_path, sibling.path));

    const qualified_dep_const = modules.constSignature(dep.path, "IMPORTED_VALUE");
    const qualified_sibling_macro = modules.macroSignature(sibling.path, "imported_macro");
    try std.testing.expect(qualified_dep_const != null);
    try std.testing.expect(qualified_sibling_macro != null);
    try std.testing.expect(std.mem.eql(u8, qualified_dep_const.?.module_path, dep.path));
    try std.testing.expect(std.mem.eql(u8, qualified_sibling_macro.?.module_path, sibling.path));

    const dep_namespace_import = modules.moduleImportByNamespace(main_module.path, "dep");
    const sibling_namespace_import = modules.moduleImportByNamespace(main_module.path, "sibling");
    try std.testing.expect(dep_namespace_import != null);
    try std.testing.expect(sibling_namespace_import != null);
    try std.testing.expect(std.mem.eql(u8, dep_namespace_import.?.resolved.path, dep.path));
    try std.testing.expect(std.mem.eql(u8, sibling_namespace_import.?.resolved.path, sibling.path));

    const namespace_dep_fn = try modules.functionSignatureForImportNamespace(main_module.path, "dep", "imported_a");
    const namespace_sibling_fn = try modules.functionSignatureForImportNamespace(main_module.path, "sibling", "imported_a");
    try std.testing.expect(namespace_dep_fn != null);
    try std.testing.expect(namespace_sibling_fn != null);
    try std.testing.expect(std.mem.eql(u8, namespace_dep_fn.?.module_path, dep.path));
    try std.testing.expect(std.mem.eql(u8, namespace_sibling_fn.?.module_path, sibling.path));

    const namespace_dep_type = try modules.typeSignatureForImportNamespace(main_module.path, "dep", "ImportedTag");
    const namespace_sibling_const = try modules.constSignatureForImportNamespace(main_module.path, "sibling", "IMPORTED_VALUE");
    const namespace_dep_macro = try modules.macroSignatureForImportNamespace(main_module.path, "dep", "imported_macro");
    try std.testing.expect(namespace_dep_type != null);
    try std.testing.expect(namespace_sibling_const != null);
    try std.testing.expect(namespace_dep_macro != null);
    try std.testing.expect(std.mem.eql(u8, namespace_dep_type.?.module_path, dep.path));
    try std.testing.expect(std.mem.eql(u8, namespace_sibling_const.?.module_path, sibling.path));
    try std.testing.expect(std.mem.eql(u8, namespace_dep_macro.?.module_path, dep.path));

    const mangled_dep_fn = try modules.functionSignatureForImportedMangledName(main_module.path, "dep__imported_a");
    const mangled_sibling_fn = try modules.functionSignatureForImportedMangledName(main_module.path, "sibling__imported_a");
    try std.testing.expect(mangled_dep_fn != null);
    try std.testing.expect(mangled_sibling_fn != null);
    try std.testing.expect(std.mem.eql(u8, mangled_dep_fn.?.module_path, dep.path));
    try std.testing.expect(std.mem.eql(u8, mangled_sibling_fn.?.module_path, sibling.path));
    try std.testing.expect(try modules.functionSignatureForImportedMangledName(main_module.path, "imported_a") == null);

    // The module table stores the module graph directly, so later traversal
    // does not need to rediscover child imports by rescanning dep's AST.
    var saw_child_import = false;
    for (dep.resolved_imports) |child_resolved| {
        if (std.mem.endsWith(u8, child_resolved.path, "child.sla")) saw_child_import = true;
    }
    try std.testing.expect(saw_child_import);

    // SlaCallableIndex must attribute each callable symbol to its owning
    // module path, which is the namespace-qualified resolution primitive the
    // future lazy traversal needs to avoid re-flattening every imported body.
    var callable_index = SlaCallableIndex.init(allocator);
    defer callable_index.deinit();
    try callable_index.addDeclsFromModule(dep.program.program.decls, dep);
    try callable_index.addDeclsFromModule(sibling.program.program.decls, sibling);

    const dep_a_source = callable_index.moduleSource("imported_a");
    const dep_helper_source = callable_index.moduleSource("imported_helper");
    const dep_unreachable_source = callable_index.moduleSource("unreachable_import");
    const dep_alias_source = callable_index.moduleSource("dep__imported_a");
    const sibling_alias_source = callable_index.moduleSource("sibling__imported_a");
    try std.testing.expect(dep_a_source != null);
    try std.testing.expect(dep_helper_source != null);
    try std.testing.expect(dep_unreachable_source != null);
    try std.testing.expect(dep_alias_source != null);
    try std.testing.expect(sibling_alias_source != null);
    try std.testing.expect(std.mem.eql(u8, dep_a_source.?, dep.path));
    try std.testing.expect(std.mem.eql(u8, dep_helper_source.?, dep.path));
    try std.testing.expect(std.mem.eql(u8, dep_unreachable_source.?, dep.path));
    try std.testing.expect(std.mem.eql(u8, dep_alias_source.?, dep.path));
    try std.testing.expect(std.mem.eql(u8, sibling_alias_source.?, sibling.path));
    const dep_alias_decl = callable_index.decls.get("dep__imported_a");
    const sibling_alias_decl = callable_index.decls.get("sibling__imported_a");
    try std.testing.expect(dep_alias_decl != null);
    try std.testing.expect(sibling_alias_decl != null);
    try std.testing.expect(std.mem.eql(u8, dep_alias_decl.?.body[0].return_stmt.value.?.call_expr.func_name, "imported_helper"));
    try std.testing.expectEqual(@as(i64, 100), sibling_alias_decl.?.body[0].return_stmt.value.?.literal.int_val);

    // Inherent method `ImportedTag_tag_method` should also attribute its owning
    // module path through the associated-method registration path.
    const tag_method_source = callable_index.moduleSource("ImportedTag_tag_method");
    try std.testing.expect(tag_method_source != null);
    try std.testing.expect(std.mem.eql(u8, tag_method_source.?, dep.path));
}

test "sla module table resolves imported function bodies by module and namespace" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    try tdir.writeFile(.{
        .sub_path = "dep.sla",
        .data =
        \\trait Label {
        \\    fn label(self) -> i32;
        \\}
        \\
        \\struct ImportedThing {
        \\    value: i32,
        \\}
        \\
        \\fn imported_value() -> i32 {
        \\    return 41;
        \\}
        \\
        \\impl ImportedThing {
        \\    fn inherent(self) -> i32 {
        \\        return self.value;
        \\    }
        \\}
        \\
        \\impl Label for ImportedThing {
        \\    fn label(self) -> i32 {
        \\        return self.value + 1;
        \\    }
        \\}
        ,
    });
    try tdir.writeFile(.{
        .sub_path = "sibling.sla",
        .data =
        \\fn imported_value() -> i32 {
        \\    return 100;
        \\}
        ,
    });
    try tdir.writeFile(.{
        .sub_path = "main.sla",
        .data =
        \\@import "dep.sla"
        \\@import "sibling.sla"
        \\
        \\fn main() -> i32 {
        \\    return dep::imported_value();
        \\}
        ,
    });

    const dep_source = try tdir.readFileAlloc(allocator, "dep.sla", 1024 * 1024);
    const sibling_source = try tdir.readFileAlloc(allocator, "sibling.sla", 1024 * 1024);
    const main_source = try tdir.readFileAlloc(allocator, "main.sla", 1024 * 1024);
    const cwd = try sio.cwd().realpathAlloc(allocator, ".");
    const dep_path = try tdir.realpathAlloc(allocator, "dep.sla");
    const sibling_path = try tdir.realpathAlloc(allocator, "sibling.sla");
    const main_path = try tdir.realpathAlloc(allocator, "main.sla");
    const main_dir = std.fs.path.dirname(main_path) orelse cwd;

    const expanded_main = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_main, main_dir);
    const main_prog = try parser.parseProgram();

    var modules = SlaModuleTable.init(allocator);
    defer modules.deinit();
    const dep_module = try modules.getOrParse(.{
        .path = dep_path,
        .output_path = "dep.sla",
        .source = dep_source,
    });
    const sibling_module = try modules.getOrParse(.{
        .path = sibling_path,
        .output_path = "sibling.sla",
        .source = sibling_source,
    });
    _ = try modules.getOrParse(.{
        .path = main_path,
        .output_path = "main.sla",
        .source = main_source,
    });

    const top_body = modules.functionBody(dep_module.path, "imported_value");
    try std.testing.expect(top_body != null);
    try std.testing.expect(!top_body.?.is_decl_only);
    try std.testing.expectEqual(@as(usize, 1), top_body.?.body.len);

    const inherent_symbol = try lowering_rules.mangleMethodName(allocator, "ImportedThing", "inherent");
    const inherent_body = modules.associatedFunctionBody(dep_module.path, inherent_symbol);
    try std.testing.expect(inherent_body != null);
    try std.testing.expect(!inherent_body.?.is_decl_only);
    try std.testing.expectEqual(@as(usize, 1), inherent_body.?.body.len);

    const trait_symbol = try lowering_rules.mangleTraitMethodName(allocator, "ImportedThing", "Label", "label");
    const trait_body = modules.associatedFunctionBody(dep_module.path, trait_symbol);
    try std.testing.expect(trait_body != null);
    try std.testing.expect(!trait_body.?.is_decl_only);
    try std.testing.expectEqual(@as(usize, 1), trait_body.?.body.len);

    const namespace_body = try modules.functionBodyForImportNamespace(main_path, "dep", "imported_value");
    try std.testing.expect(namespace_body != null);
    try std.testing.expect(std.mem.eql(u8, namespace_body.?.name, "imported_value"));

    const imported_symbol_body = try modules.functionBodyForImportedMangledName(main_path, "dep__imported_value");
    try std.testing.expect(imported_symbol_body != null);
    try std.testing.expect(std.mem.eql(u8, imported_symbol_body.?.name, "imported_value"));

    var reachable = std.StringHashMap(void).init(allocator);
    var referenced_types = std.StringHashMap(void).init(allocator);
    var emitted = std.StringHashMap(void).init(allocator);
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    var out_decls = std.array_list.Managed(*ast.Node).init(allocator);
    try reachable.put("sibling__imported_value", {});
    try appendModuleDeclsSelective(allocator, &modules, sibling_module, &emitted, &primary_decls, &out_decls, &reachable, &referenced_types, .{}, null);

    var saw_sibling_body = false;
    var saw_dep_body = false;
    for (out_decls.items) |decl| {
        if (decl.* != .func_decl) continue;
        if (std.mem.eql(u8, decl.func_decl.name, "sibling__imported_value")) {
            const ret = decl.func_decl.body[0].return_stmt.value.?;
            if (ret.* == .literal and ret.literal == .int_val and ret.literal.int_val == 100) saw_sibling_body = true;
            if (ret.* == .literal and ret.literal == .int_val and ret.literal.int_val == 41) saw_dep_body = true;
        }
    }
    try std.testing.expect(saw_sibling_body);
    try std.testing.expect(!saw_dep_body);

    try std.testing.expect(try modules.functionBodyForImportNamespace(main_path, "missing", "imported_value") == null);
    try std.testing.expect(try modules.functionBodyForImportedMangledName(main_path, "imported_value") == null);
    try std.testing.expect(modules.functionBody(dep_module.path, "missing") == null);
    try std.testing.expect(modules.associatedFunctionBody(dep_module.path, "ImportedThing_missing") == null);
    try std.testing.expect(main_prog.* == .program);
}

test "sla module table skips imported test body parsing" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    try tdir.writeFile(.{
        .sub_path = "dep.sla",
        .data =
        \\@test "imported test body is not parsed"() {
        \\    let = ;
        \\}
        \\
        \\fn imported_value() -> i32 {
        \\    return 42;
        \\}
        ,
    });
    try tdir.writeFile(.{
        .sub_path = "main.sla",
        .data =
        \\@import "dep.sla"
        \\
        \\fn main() -> i32 {
        \\    return dep::imported_value();
        \\}
        ,
    });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const main_source = try sio.cwd().readFileAlloc(allocator, "main.sla", 1024 * 1024);
    const expanded_main = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_main, ".");
    const prog = try parser.parseProgram();

    var import_modules = SlaModuleTable.init(allocator);
    defer import_modules.deinit();
    var root_import_groups = std.array_list.Managed(SlaResolvedImportGroup).init(allocator);
    defer root_import_groups.deinit();
    var contract_imports = std.array_list.Managed(ResolvedImport).init(allocator);
    defer contract_imports.deinit();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const expanded_prog = try expandSlaImportsWithModuleTable(allocator, prog, "main.sla", &primary_decls, .{}, &import_modules, &root_import_groups, &contract_imports);

    var saw_test_decl = false;
    var saw_imported_value = false;
    for (expanded_prog.program.decls) |decl| {
        if (decl.* == .test_decl) saw_test_decl = true;
        if (decl.* == .func_decl and std.mem.eql(u8, decl.func_decl.name, "dep__imported_value")) saw_imported_value = true;
    }
    try std.testing.expect(!saw_test_decl);
    try std.testing.expect(saw_imported_value);
}

test "sla module table skips non contributing imported module bodies" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const used_source =
        \\fn used_value() -> i32 {
        \\    return used_helper();
        \\};
        \\
        \\fn used_helper() -> i32 {
        \\    return 42;
        \\};
    ;
    const unused_source =
        \\struct UnusedTag {
        \\    value: i32,
        \\}
        \\
        \\fn unused_bad() -> MissingType {
        \\    return nope();
        \\};
    ;
    const main_source =
        \\@import "used.sla"
        \\@import "unused.sla"
        \\
        \\@test "selective modules"() {
        \\    let got = used_value();
        \\    if got != 42 { panic(24011); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "used.sla", .data = used_source });
    try tdir.writeFile(.{ .sub_path = "unused.sla", .data = unused_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const expanded_prog = try expandSlaImports(allocator, prog, "main.sla", &primary_decls, .{
        .prune_for_test_codegen = true,
    });

    var saw_used = false;
    var saw_helper = false;
    var saw_unused_fn = false;
    var saw_unused_type = false;
    for (expanded_prog.program.decls) |decl| {
        switch (decl.*) {
            .func_decl => |fd| {
                if (std.mem.eql(u8, fd.name, "used_value")) saw_used = true;
                if (std.mem.eql(u8, fd.name, "used_helper")) saw_helper = true;
                if (std.mem.eql(u8, fd.name, "unused_bad")) saw_unused_fn = true;
            },
            .struct_decl => |sd| {
                if (std.mem.eql(u8, sd.name, "UnusedTag")) saw_unused_type = true;
            },
            else => {},
        }
    }
    try std.testing.expect(saw_used);
    try std.testing.expect(saw_helper);
    try std.testing.expect(!saw_unused_fn);
    try std.testing.expect(!saw_unused_type);

    var compile_arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer compile_arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(compile_arena.allocator());
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const compiled = try compileSlaSaTestInput(
        compile_arena.allocator(),
        "main.sla",
        stderr_fw.writer(),
        &.{},
        false,
        false,
    );
    if (compiled) |result| {
        if (result.delete_after) sio.cwd().deleteFile(result.path) catch {};
    }
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla module table selective flatten in non test compile path" {
    // Non-test compile path (prune_for_test_codegen = false): the root program
    // has a function that calls into used.sla, but unused.sla contains a broken
    // function referencing MissingType. Selective flattening must omit unused.sla's
    // body so the broken function never reaches TypeChecker, while used.sla's
    // reachable functions are flattened normally.
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const used_source =
        \\fn used_value() -> i32 {
        \\    return used_helper();
        \\};
        \\
        \\fn used_helper() -> i32 {
        \\    return 42;
        \\};
    ;
    const unused_source =
        \\fn unused_bad() -> MissingType {
        \\    return nope();
        \\};
    ;
    const main_source =
        \\@import "used.sla"
        \\@import "unused.sla"
        \\
        \\fn entry() -> i32 {
        \\    return used_value();
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "used.sla", .data = used_source });
    try tdir.writeFile(.{ .sub_path = "unused.sla", .data = unused_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const expanded_prog = try expandSlaImports(allocator, prog, "main.sla", &primary_decls, .{
        .prune_for_test_codegen = false,
    });

    var saw_entry = false;
    var saw_used = false;
    var saw_helper = false;
    var saw_unused = false;
    for (expanded_prog.program.decls) |decl| {
        if (decl.* != .func_decl) continue;
        const name = decl.func_decl.name;
        if (std.mem.eql(u8, name, "entry")) saw_entry = true;
        if (std.mem.eql(u8, name, "used_value")) saw_used = true;
        if (std.mem.eql(u8, name, "used_helper")) saw_helper = true;
        if (std.mem.eql(u8, name, "unused_bad")) saw_unused = true;
    }
    try std.testing.expect(saw_entry);
    try std.testing.expect(saw_used);
    try std.testing.expect(saw_helper);
    // unused.sla is non-contributing: its broken function must NOT be flattened.
    try std.testing.expect(!saw_unused);
}

test "sla build codegen uses registry loaded imported bodies" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\trait Label {
        \\    fn label(self) -> i32;
        \\    fn unused_trait(self) -> i32;
        \\}
        \\
        \\struct ImportedThing {
        \\    value: i32,
        \\}
        \\
        \\fn imported_value() -> i32 {
        \\    return 69;
        \\}
        \\
        \\fn unused_bad() -> MissingType {
        \\    return nope();
        \\}
        \\
        \\impl ImportedThing {
        \\    fn used(self) -> i32 {
        \\        return self.value;
        \\    }
        \\}
        \\
        \\impl Label for ImportedThing {
        \\    fn label(self) -> i32 {
        \\        return self.value + 1;
        \\    }
        \\
        \\    fn unused_trait(self) -> i32 {
        \\        return missing_trait_body();
        \\    }
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\fn entry() -> i32 {
        \\    let item = ImportedThing { value: imported_value() };
        \\    return item.used() + item.label();
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var sa_stderr = std.array_list.Managed(u8).init(std.testing.allocator);
    defer sa_stderr.deinit();
    var sa_stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&sa_stderr));
    const sa_code = (try compileSlaToSaString(allocator, "main.sla", "main.sa", sa_stderr_fw.writer())) orelse {
        try sa_stderr_fw.writer().flush();
        std.debug.print("{s}", .{sa_stderr.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__imported_value") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "ImportedThing_used") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "ImportedThing__Label_label") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "unused_bad") == null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "missing_trait_body") == null);
    try sa_stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), sa_stderr.items.len);

    var sab_stderr = std.array_list.Managed(u8).init(std.testing.allocator);
    defer sab_stderr.deinit();
    var sab_stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&sab_stderr));
    const sab_bytes = (try compileSlaFileToSab(allocator, "main.sla", ".sla-cache/sab/main.sab", sab_stderr_fw.writer())) orelse {
        try sab_stderr_fw.writer().flush();
        std.debug.print("{s}", .{sab_stderr.items});
        return error.TestUnexpectedResult;
    };
    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_value = false;
    var saw_used = false;
    var saw_label = false;
    var saw_unused_bad = false;
    var saw_unused_trait = false;
    for (module.function_sigs) |fsig| {
        if (std.mem.indexOf(u8, fsig.name, "imported_value") != null) saw_value = true;
        if (std.mem.indexOf(u8, fsig.name, "ImportedThing_used") != null) saw_used = true;
        if (std.mem.indexOf(u8, fsig.name, "ImportedThing__Label_label") != null) saw_label = true;
        if (std.mem.indexOf(u8, fsig.name, "unused_bad") != null) saw_unused_bad = true;
        if (std.mem.indexOf(u8, fsig.name, "unused_trait") != null) saw_unused_trait = true;
    }
    try std.testing.expect(saw_value);
    try std.testing.expect(saw_used);
    try std.testing.expect(saw_label);
    try std.testing.expect(!saw_unused_bad);
    try std.testing.expect(!saw_unused_trait);
    try sab_stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), sab_stderr.items.len);
}

test "sla build codegen keeps imported dyn trait impl bodies from registry" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\trait Identified {
        \\    fn get_id(&self) -> i32;
        \\    fn unused_dyn(&self) -> i32;
        \\}
        \\
        \\struct ImportedThing {
        \\    id: i32,
        \\}
        \\
        \\impl Identified for ImportedThing {
        \\    fn get_id(&self) -> i32 {
        \\        return self.id;
        \\    }
        \\
        \\    fn unused_dyn(&self) -> i32 {
        \\        return missing_dyn_body();
        \\    }
        \\}
    ;
    const main_source =
        \\@import "sa_std/core/box.sa"
        \\@import "sa_std/core/trait_object.sa"
        \\@import "dep.sla"
        \\
        \\fn entry() -> i32 {
        \\    let obj: Box<dyn Identified> = Box::new(ImportedThing { id: 74 });
        \\    return obj.get_id();
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var sa_stderr = std.array_list.Managed(u8).init(std.testing.allocator);
    defer sa_stderr.deinit();
    var sa_stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&sa_stderr));
    const sa_code = (try compileSlaToSaString(allocator, "main.sla", "main.sa", sa_stderr_fw.writer())) orelse {
        try sa_stderr_fw.writer().flush();
        std.debug.print("{s}", .{sa_stderr.items});
        return error.TestUnexpectedResult;
    };
    // SAB-direct resolves associated calls (Box::new) through the std
    // surface rules, which the loader finds via SLA_STD_DIR or the
    // cwd-relative "sla_std/std_surface.sla_meta" candidate. Stage the
    // package's real rules file into the tmp dir so this test is hermetic
    // and does not depend on ambient SLA_STD_DIR.
    const surface_meta = try original_cwd.readFileAlloc(allocator, "sla_std/std_surface.sla_meta", 1024 * 1024);
    try tdir.makeDir("sla_std");
    try tdir.writeFile(.{ .sub_path = "sla_std/std_surface.sla_meta", .data = surface_meta });
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "ImportedThing__Identified_get_id") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "missing_dyn_body") == null);
    try sa_stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), sa_stderr.items.len);

    var sab_stderr = std.array_list.Managed(u8).init(std.testing.allocator);
    defer sab_stderr.deinit();
    var sab_stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&sab_stderr));
    const sab_bytes = (try compileSlaFileToSab(allocator, "main.sla", ".sla-cache/sab/main.sab", sab_stderr_fw.writer())) orelse {
        try sab_stderr_fw.writer().flush();
        std.debug.print("{s}", .{sab_stderr.items});
        return error.TestUnexpectedResult;
    };
    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_get_id = false;
    var saw_unused_dyn = false;
    for (module.function_sigs) |fsig| {
        if (std.mem.indexOf(u8, fsig.name, "ImportedThing__Identified_get_id") != null) saw_get_id = true;
        if (std.mem.indexOf(u8, fsig.name, "unused_dyn") != null) saw_unused_dyn = true;
    }
    try std.testing.expect(saw_get_id);
    try std.testing.expect(!saw_unused_dyn);
    try sab_stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), sab_stderr.items.len);
}

test "sla build codegen skips parsing non contributing imported function bodies" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const used_source =
        \\fn used_value() -> i32 {
        \\    return 42;
        \\}
    ;
    const dead_source =
        \\fn unused_bad() -> i32 {
        \\    let = ;
        \\}
    ;
    const main_source =
        \\@import "used.sla"
        \\@import "dead.sla"
        \\
        \\fn entry() -> i32 {
        \\    return used::used_value();
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "used.sla", .data = used_source });
    try tdir.writeFile(.{ .sub_path = "dead.sla", .data = dead_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const sa_code = (try compileSlaToSaString(allocator, "main.sla", "main.sa", stderr_fw.writer())) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__used__used_value") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "unused_bad") == null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test codegen materializes reachable bodies in contributing module" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\fn selected_value() -> i32 {
        \\    return selected_helper();
        \\}
        \\
        \\fn selected_helper() -> i32 {
        \\    return 42;
        \\}
        \\
        \\fn unused_invalid() -> i32 {
        \\    let = ;
        \\}
        \\
        \\struct ImportedThing {
        \\    value: i32,
        \\}
        \\
        \\impl ImportedThing {
        \\    fn selected(self) -> i32 {
        \\        return self.value;
        \\    }
        \\
        \\    fn unused_method_invalid(self) -> i32 {
        \\        let = ;
        \\    }
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\@test "selected imported bodies"() {
        \\    let item = ImportedThing { value: 42 };
        \\    if dep::selected_value() != 42 { panic(42042); };
        \\    if item.selected() != 42 { panic(42043); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const sa_code = (try compileSlaToSaStringWithOptions(
        allocator,
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
        .{
            .test_filter = "selected imported bodies",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__dep__selected_value") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__dep__selected_helper") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "ImportedThing_selected") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "unused_invalid") == null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "unused_method_invalid") == null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab test codegen materializes reachable bodies in contributing module" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\fn selected_value() -> i32 {
        \\    return selected_helper();
        \\}
        \\
        \\fn selected_helper() -> i32 {
        \\    return 42;
        \\}
        \\
        \\fn unused_invalid() -> i32 {
        \\    let = ;
        \\}
        \\
        \\struct ImportedThing {
        \\    value: i32,
        \\}
        \\
        \\impl ImportedThing {
        \\    fn selected(self) -> i32 {
        \\        return self.value;
        \\    }
        \\
        \\    fn unused_method_invalid(self) -> i32 {
        \\        let = ;
        \\    }
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\@test "selected imported bodies"() {
        \\    let item = ImportedThing { value: 42 };
        \\    if dep::selected_value() != 42 { panic(42042); };
        \\    if item.selected() != 42 { panic(42043); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const sab_bytes = (try compileSlaFileToSabWithOptions(
        allocator,
        "main.sla",
        ".sla-cache/sab/selective_imported_bodies.sab",
        stderr_fw.writer(),
        .{
            .test_filter = "selected imported bodies",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    var sab_module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer sab_module.deinit(std.testing.allocator);
    var saw_selected_value = false;
    var saw_selected_method = false;
    var saw_unused_body = false;
    for (sab_module.function_sigs) |sig| {
        if (std.mem.indexOf(u8, sig.name, "dep__selected_value") != null) saw_selected_value = true;
        if (std.mem.indexOf(u8, sig.name, "ImportedThing_selected") != null) saw_selected_method = true;
        if (std.mem.indexOf(u8, sig.name, "unused_invalid") != null or
            std.mem.indexOf(u8, sig.name, "unused_method_invalid") != null) saw_unused_body = true;
    }
    try std.testing.expect(saw_selected_value);
    try std.testing.expect(saw_selected_method);
    try std.testing.expect(!saw_unused_body);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test codegen materializes reachable macro bodies in contributing module" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\macro ADD_ONE(value) {
        \\    value = value + 1;
        \\}
        \\
        \\macro UNUSED_BAD(value) {
        \\    let = ;
        \\}
        \\
        \\fn selected_value() -> i32 {
        \\    let value = 41;
        \\    ADD_ONE(value);
        \\    return value;
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\@test "selected imported macro body"() {
        \\    if dep::selected_value() != 42 { panic(42045); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const sa_code = (try compileSlaToSaStringWithOptions(
        allocator,
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
        .{
            .test_filter = "selected imported macro body",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__dep__selected_value") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "add value,") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "UNUSED_BAD") == null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla reachability incrementally extends newly materialized body chains" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\fn first() -> i32 {
        \\    return second();
        \\}
        \\fn second() -> i32 {
        \\    return third();
        \\}
        \\fn third() -> i32 {
        \\    return 42;
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\@test "incremental materialized chain"() {
        \\    if dep::first() != 42 { panic(42048); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();

    var modules = SlaModuleTable.initWithParserOptions(allocator, .{
        .parse_function_bodies = false,
        .parse_macro_bodies = false,
        .parse_test_bodies = false,
    });
    defer modules.deinit();
    const resolved_imports = try resolveImportFiles(allocator, ".", "dep.sla", "main.sla");
    const module = try modules.getOrParse(resolved_imports[0]);
    var reachable = std.StringHashMap(void).init(allocator);
    defer reachable.deinit();
    var referenced_types = std.StringHashMap(void).init(allocator);
    defer referenced_types.deinit();

    const stats = try buildAndMaterializeReachableImportedModuleBodies(
        allocator,
        prog,
        &.{module},
        &modules,
        .{
            .prune_for_test_codegen = true,
            .test_filter = "incremental materialized chain",
            .imported_bodies_decl_only = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
        null,
        &reachable,
        &referenced_types,
    );
    try std.testing.expectEqual(@as(usize, 3), stats.reparses);
    try std.testing.expectEqual(@as(usize, 3), stats.incremental_extensions);
    try std.testing.expectEqual(@as(usize, 4), stats.passes);
    try std.testing.expect(module.parsed_function_bodies.contains("first"));
    try std.testing.expect(module.parsed_function_bodies.contains("second"));
    try std.testing.expect(module.parsed_function_bodies.contains("third"));
    try std.testing.expect(reachable.contains("dep__first"));
    try std.testing.expect(reachable.contains("dep__second"));
    try std.testing.expect(reachable.contains("dep__third"));
}

test "sla module table reparses with cached imported type names" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const child_source =
        \\struct ImportedThing { value: i32 }
    ;
    const dep_source =
        \\@import "child.sla"
        \\fn make_imported() -> ImportedThing {
        \\    return ImportedThing { value: 42 };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "child.sla", .data = child_source });
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var modules = SlaModuleTable.initWithParserOptions(allocator, .{
        .parse_function_bodies = false,
        .parse_macro_bodies = false,
        .parse_test_bodies = false,
    });
    defer modules.deinit();
    const imports = try resolveImportFiles(allocator, ".", "dep.sla", "main.sla");
    const dep = try modules.getOrParse(imports[0]);
    try std.testing.expect(dep.known_types.len != 0);

    // A selected-body reparse must consume the type names cached by the first
    // module parse, not read and recursively prescan the import again.
    try tdir.deleteFile("child.sla");
    var selected_functions = std.StringHashMap(void).init(allocator);
    defer selected_functions.deinit();
    try selected_functions.put("make_imported", {});
    _ = try modules.reparseModuleWithSelectedBodies(dep, &selected_functions, null);

    const make_decl = dep.exports.function_decls.get("make_imported") orelse return error.TestUnexpectedResult;
    try std.testing.expect(!make_decl.func_decl.is_decl_only);
    try std.testing.expect(make_decl.func_decl.body.len != 0);
}

test "sla module table shares imported type scan surfaces across modules" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const common_source =
        \\struct SharedThing { value: i32 }
    ;
    const left_source =
        \\@import "common.sla"
        \\fn left_value() -> i32 {
        \\    let item = SharedThing { value: 41 };
        \\    return item.value;
        \\}
    ;
    const right_source =
        \\@import "common.sla"
        \\fn right_value() -> i32 {
        \\    let item = SharedThing { value: 42 };
        \\    return item.value;
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "common.sla", .data = common_source });
    try tdir.writeFile(.{ .sub_path = "left.sla", .data = left_source });
    try tdir.writeFile(.{ .sub_path = "right.sla", .data = right_source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var modules = SlaModuleTable.initWithParserOptions(allocator, .{
        .parse_function_bodies = false,
        .parse_macro_bodies = false,
        .parse_test_bodies = false,
    });
    defer modules.deinit();

    const left_imports = try resolveImportFiles(allocator, ".", "left.sla", "main.sla");
    const left = try modules.getOrParse(left_imports[0]);
    // getOrParse publishes each completed module surface into the shared scan cache
    // (left + common). Count is therefore 2, not only the imported dependency.
    try std.testing.expectEqual(@as(usize, 2), modules.importTypeScanCacheCount());
    try std.testing.expectEqual(@as(usize, 1), modules.resolvedImportSourceCacheHitCount());
    var left_has_shared = false;
    for (left.known_types) |name| left_has_shared = left_has_shared or std.mem.eql(u8, name, "SharedThing");
    try std.testing.expect(left_has_shared);

    const right_imports = try resolveImportFiles(allocator, ".", "right.sla", "main.sla");
    const right = try modules.getOrParse(right_imports[0]);
    // right reuses common's cached surface (hit) and publishes itself => 3 entries.
    try std.testing.expectEqual(@as(usize, 3), modules.importTypeScanCacheCount());
    try std.testing.expectEqual(@as(usize, 1), modules.importTypeScanCacheHitCount());
    try std.testing.expectEqual(@as(usize, 2), modules.resolvedImportSourceCacheHitCount());
    var right_has_shared = false;
    for (right.known_types) |name| right_has_shared = right_has_shared or std.mem.eql(u8, name, "SharedThing");
    try std.testing.expect(right_has_shared);

    _ = try modules.getOrParse(left.resolved_imports[0]);
    try std.testing.expectEqual(@as(usize, 1), modules.expandedSourceCacheHitCount());
}

test "sla module table materializes function bodies from cached spans" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\struct Holder { value: i32 }
        \\fn first() -> i32 {
        \\    return 11;
        \\}
        \\fn second() -> i32 {
        \\    return first() + 20;
        \\}
        \\impl Holder {
        \\    fn method(self) -> i32 {
        \\        return self.value + first();
        \\    }
        \\}
        \\fn invalid_unselected() -> i32 {
        \\    let = ;
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var modules = SlaModuleTable.initWithParserOptions(allocator, .{
        .parse_function_bodies = false,
        .parse_macro_bodies = false,
        .parse_test_bodies = false,
    });
    defer modules.deinit();
    const imports = try resolveImportFiles(allocator, ".", "dep.sla", "main.sla");
    const dep = try modules.getOrParse(imports[0]);

    try std.testing.expect(dep.function_body_spans.contains("first"));
    try std.testing.expect(dep.function_body_spans.contains("second"));
    try std.testing.expect(dep.function_body_spans.contains("Holder_method"));
    try std.testing.expect(dep.function_body_spans.contains("invalid_unselected"));

    // After the initial decl-only parse, the expanded source may become
    // unavailable/invalid. In-place materialization must use cached spans only.
    const corrupt =
        \\this is no longer valid sla source {
    ;
    const owned_corrupt = try allocator.dupe(u8, corrupt);
    dep.expanded_source = owned_corrupt;
    dep.source = owned_corrupt;
    try tdir.deleteFile("dep.sla");

    const first_decl = dep.exports.function_decls.get("first") orelse return error.TestUnexpectedResult;
    const second_decl = dep.exports.function_decls.get("second") orelse return error.TestUnexpectedResult;
    const method_decl = dep.exports.associated_function_decls.get("Holder_method") orelse return error.TestUnexpectedResult;
    const invalid_decl = dep.exports.function_decls.get("invalid_unselected") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(usize, 0), first_decl.func_decl.body.len);
    try std.testing.expectEqual(@as(usize, 0), second_decl.func_decl.body.len);
    try std.testing.expectEqual(@as(usize, 0), method_decl.func_decl.body.len);
    try std.testing.expectEqual(@as(usize, 0), invalid_decl.func_decl.body.len);

    var selected_first = std.StringHashMap(void).init(allocator);
    defer selected_first.deinit();
    try selected_first.put("first", {});
    _ = try modules.reparseModuleWithSelectedBodies(dep, &selected_first, null);
    try std.testing.expect(dep.parsed_function_bodies.contains("first"));
    try std.testing.expectEqual(@as(usize, 1), first_decl.func_decl.body.len);
    try std.testing.expect(first_decl.func_decl.body[0].* == .return_stmt);
    // Existing AST nodes must be updated in place.
    try std.testing.expect(dep.exports.function_decls.get("first").? == first_decl);
    try std.testing.expectEqual(@as(usize, 0), second_decl.func_decl.body.len);
    try std.testing.expectEqual(@as(usize, 0), method_decl.func_decl.body.len);
    try std.testing.expectEqual(@as(usize, 0), invalid_decl.func_decl.body.len);

    var selected_more = std.StringHashMap(void).init(allocator);
    defer selected_more.deinit();
    try selected_more.put("first", {});
    try selected_more.put("second", {});
    try selected_more.put("Holder_method", {});
    _ = try modules.reparseModuleWithSelectedBodies(dep, &selected_more, null);
    try std.testing.expectEqual(@as(usize, 1), first_decl.func_decl.body.len);
    try std.testing.expect(second_decl.func_decl.body.len != 0);
    try std.testing.expect(method_decl.func_decl.body.len != 0);
    try std.testing.expectEqual(@as(usize, 0), invalid_decl.func_decl.body.len);
    try std.testing.expect(dep.exports.associated_function_decls.get("Holder_method").? == method_decl);
}

test "sla reachability session retries only unresolved callable roots" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const mid_source =
        \\@import "leaf.sla"
        \\fn unused() -> i32 { return 0; }
    ;
    const leaf_source =
        \\fn leaf_identity<T>(value: T) -> T { return value; }
        \\fn TypeOnlyCollision() -> i32 { return 99; }
        \\impl RemoteThing {
        \\    fn selected(self) -> i32 { return self.value; }
        \\}
    ;
    const main_source =
        \\@import "mid.sla"
        \\struct TypeOnlyCollision { value: i32 }
        \\struct RemoteThing { value: i32 }
        \\fn apply(f: fn(i32) -> i32, value: i32) -> i32 { return f(value); }
        \\@test "exact lazy callable root"() {
        \\    let marker = TypeOnlyCollision { value: 1 };
        \\    if marker.value != 1 { panic(42049); };
        \\    if apply(leaf_identity<i32>, 42) != 42 { panic(42050); };
        \\    let item = RemoteThing { value: 43 };
        \\    if item.selected() != 43 { panic(42051); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "mid.sla", .data = mid_source });
    try tdir.writeFile(.{ .sub_path = "leaf.sla", .data = leaf_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();
    var modules = SlaModuleTable.initWithParserOptions(allocator, .{
        .parse_function_bodies = false,
        .parse_macro_bodies = false,
        .parse_test_bodies = false,
    });
    defer modules.deinit();
    const root_imports = try resolveImportFiles(allocator, ".", "mid.sla", "main.sla");
    const mid = try modules.getOrParse(root_imports[0]);
    var reachable = std.StringHashMap(void).init(allocator);
    defer reachable.deinit();
    var referenced_types = std.StringHashMap(void).init(allocator);
    defer referenced_types.deinit();
    const options = SlaImportExpansionOptions{
        .prune_for_test_codegen = true,
        .test_filter = "exact lazy callable root",
        .imported_bodies_decl_only = true,
        .load_reachable_imported_bodies_from_registry = true,
        .lazy_transitive_sla_imports = true,
    };
    var session = try ReachabilitySession.init(allocator, prog, &.{mid}, &modules, options, null, &reachable, &referenced_types);
    defer session.deinit();
    const initial_stats = try session.materialize(&.{mid});
    try std.testing.expectEqual(@as(usize, 0), initial_stats.reparses);
    try std.testing.expect(referenced_types.contains("leaf_identity"));
    try std.testing.expect(referenced_types.contains("TypeOnlyCollision"));

    const leaf = try modules.getOrParse(mid.resolved_imports[0]);
    try session.addModules(&.{leaf}, &.{ mid, leaf });
    const extended_stats = try session.materialize(&.{ mid, leaf });
    try std.testing.expectEqual(@as(usize, 1), extended_stats.reparses);
    try std.testing.expect(reachable.contains("leaf_identity"));
    try std.testing.expect(reachable.contains("RemoteThing_selected"));
    try std.testing.expect(!reachable.contains("TypeOnlyCollision"));
    try std.testing.expect(leaf.parsed_function_bodies.contains("leaf_identity"));
    try std.testing.expect(leaf.parsed_function_bodies.contains("RemoteThing_selected"));
    try std.testing.expect(!leaf.parsed_function_bodies.contains("TypeOnlyCollision"));
}

test "sla reachability session refreshes exact imported macro callers" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\fn use_late_macro() -> i32 {
        \\    let value = 41;
        \\    LATE_HELPER(value);
        \\    return value;
        \\}
        \\fn LATE_HELPER(value: i32) -> i32 { return value; }
        \\fn macro_helper(value: i32) -> i32 { return value + 1; }
    ;
    const main_source =
        \\@import "dep.sla"
        \\@test "late imported macro caller"() {
        \\    if dep::use_late_macro() != 41 { panic(42052); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();
    var modules = SlaModuleTable.initWithParserOptions(allocator, .{
        .parse_function_bodies = false,
        .parse_macro_bodies = false,
        .parse_test_bodies = false,
    });
    defer modules.deinit();
    const root_imports = try resolveImportFiles(allocator, ".", "dep.sla", "main.sla");
    const dep = try modules.getOrParse(root_imports[0]);
    var reachable = std.StringHashMap(void).init(allocator);
    defer reachable.deinit();
    var referenced_types = std.StringHashMap(void).init(allocator);
    defer referenced_types.deinit();
    var imported_macros = std.StringHashMap(type_checker_mod.ImportedMacro).init(allocator);
    defer imported_macros.deinit();
    const options = SlaImportExpansionOptions{
        .prune_for_test_codegen = true,
        .test_filter = "late imported macro caller",
        .imported_bodies_decl_only = true,
        .load_reachable_imported_bodies_from_registry = true,
        .lazy_transitive_sla_imports = true,
    };
    var session = try ReachabilitySession.init(allocator, prog, &.{dep}, &modules, options, &imported_macros, &reachable, &referenced_types);
    defer session.deinit();
    const initial_stats = try session.materialize(&.{dep});
    try std.testing.expectEqual(@as(usize, 2), initial_stats.reparses);
    try std.testing.expect(reachable.contains("dep__use_late_macro"));
    try std.testing.expect(reachable.contains("dep__LATE_HELPER"));
    try std.testing.expect(!reachable.contains("dep__macro_helper"));
    try std.testing.expect(!dep.parsed_function_bodies.contains("macro_helper"));

    const macro_callees = [_][]const u8{"macro_helper"};
    try imported_macros.put("LATE_HELPER", .{
        .arity = 1,
        .leading_outputs = 0,
        .direct_callees = &macro_callees,
    });
    try std.testing.expect(try session.refreshImportedMacros(&.{dep}));
    const refreshed_stats = try session.materialize(&.{dep});
    try std.testing.expectEqual(@as(usize, 1), refreshed_stats.reparses);
    try std.testing.expect(reachable.contains("dep__macro_helper"));
    try std.testing.expect(dep.parsed_function_bodies.contains("macro_helper"));
    try std.testing.expect(!try session.refreshImportedMacros(&.{dep}));
}

test "sla test codegen narrows same named imported methods by symbol" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\struct UsedBox {
        \\    value: i32,
        \\}
        \\
        \\struct DeadBox {
        \\    value: i32,
        \\}
        \\
        \\impl UsedBox {
        \\    fn value(self) -> i32 {
        \\        return self.value;
        \\    }
        \\}
        \\
        \\impl DeadBox {
        \\    fn value(self) -> i32 {
        \\        let = ;
        \\    }
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\@test "selected same named imported method"() {
        \\    let item = UsedBox { value: 42 };
        \\    if item.value() != 42 { panic(42046); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const sa_code = (try compileSlaToSaStringWithOptions(
        allocator,
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
        .{
            .test_filter = "selected same named imported method",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "UsedBox_value") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "DeadBox_value") == null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test codegen skips parsing non contributing transitive sla imports" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const used_source =
        \\fn value() -> i32 {
        \\    return 42;
        \\}
    ;
    const dead_parent_source =
        \\@import "bad_child.sla"
        \\
        \\fn unused() -> i32 {
        \\    return 0;
        \\}
    ;
    const bad_child_source =
        \\fn = ;
    ;
    const main_source =
        \\@import "used.sla"
        \\@import "dead_parent.sla"
        \\
        \\@test "selected skips dead transitive import"() {
        \\    if used::value() != 42 { panic(42047); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "used.sla", .data = used_source });
    try tdir.writeFile(.{ .sub_path = "dead_parent.sla", .data = dead_parent_source });
    try tdir.writeFile(.{ .sub_path = "bad_child.sla", .data = bad_child_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const sa_code = (try compileSlaToSaStringWithOptions(
        allocator,
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
        .{
            .test_filter = "selected skips dead transitive import",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__used__value") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "bad_child") == null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test codegen lazily parses reachable transitive sla imports" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const child_source =
        \\fn value() -> i32 {
        \\    return 42;
        \\}
    ;
    const parent_source =
        \\@import "child.sla"
        \\
        \\fn entry() -> i32 {
        \\    return child::value();
        \\}
    ;
    const main_source =
        \\@import "parent.sla"
        \\
        \\@test "selected reaches transitive import"() {
        \\    if parent::entry() != 42 { panic(42048); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "child.sla", .data = child_source });
    try tdir.writeFile(.{ .sub_path = "parent.sla", .data = parent_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const sa_code = (try compileSlaToSaStringWithOptions(
        allocator,
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
        .{
            .test_filter = "selected reaches transitive import",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__parent__entry") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__child__value") != null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test codegen skips unreferenced child imports of contributing modules" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const child_source =
        \\@import "dead_grandchild.sla"
        \\
        \\fn value() -> i32 {
        \\    return 42;
        \\}
    ;
    const parent_source =
        \\@import "child.sla"
        \\
        \\fn entry() -> i32 {
        \\    return child::value();
        \\}
    ;
    const dead_grandchild_source =
        \\fn = ;
    ;
    const main_source =
        \\@import "parent.sla"
        \\
        \\@test "selected skips dead child import"() {
        \\    if parent::entry() != 42 { panic(42049); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "child.sla", .data = child_source });
    try tdir.writeFile(.{ .sub_path = "parent.sla", .data = parent_source });
    try tdir.writeFile(.{ .sub_path = "dead_grandchild.sla", .data = dead_grandchild_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const sa_code = (try compileSlaToSaStringWithOptions(
        allocator,
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
        .{
            .test_filter = "selected skips dead child import",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__parent__entry") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__child__value") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "dead_grandchild") == null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test codegen qualifies same named imported helper reachability" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\fn entry() -> i32 {
        \\    return helper();
        \\}
        \\
        \\fn helper() -> i32 {
        \\    return 11;
        \\}
    ;
    const sibling_source =
        \\fn entry() -> i32 {
        \\    return helper();
        \\}
        \\
        \\fn helper() -> i32 {
        \\    return 31;
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\@import "sibling.sla"
        \\
        \\@test "same named imported helpers"() {
        \\    if dep::entry() + sibling::entry() != 42 { panic(42044); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "sibling.sla", .data = sibling_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
        .{
            .test_filter = "same named imported helpers",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__dep__entry") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__dep__helper") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__sibling__entry") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sla__sibling__helper") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "call @sla__dep__helper") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "call @sla__sibling__helper") != null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla module table loads reachable imported bodies from registry while stubbing others" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\trait Label {
        \\    fn label(self) -> i32;
        \\    fn unused_trait(self) -> i32;
        \\}
        \\
        \\struct ImportedThing {
        \\    value: i32,
        \\}
        \\
        \\fn imported_value() -> i32 {
        \\    return imported_helper();
        \\}
        \\
        \\fn imported_helper() -> i32 {
        \\    return 67;
        \\}
        \\
        \\fn unused_bad() -> MissingType {
        \\    return nope();
        \\}
        \\
        \\impl ImportedThing {
        \\    fn inherent(self) -> i32 {
        \\        return self.value;
        \\    }
        \\}
        \\
        \\impl Label for ImportedThing {
        \\    fn label(self) -> i32 {
        \\        return self.value + 1;
        \\    }
        \\
        \\    fn unused_trait(self) -> i32 {
        \\        return missing_trait_body();
        \\    }
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\fn entry() -> i32 {
        \\    let item = ImportedThing { value: imported_value() };
        \\    return item.inherent() + item.label();
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const expanded_prog = try expandSlaImports(allocator, prog, "main.sla", &primary_decls, .{
        .imported_bodies_decl_only = true,
        .load_reachable_imported_bodies_from_registry = true,
    });

    var saw_value_body = false;
    var saw_helper_body = false;
    var saw_unused_bad = false;
    var saw_inherent_body = false;
    var saw_label_body = false;
    var saw_unused_trait_stub = false;
    for (expanded_prog.program.decls) |decl| {
        switch (decl.*) {
            .func_decl => |fd| {
                if (std.mem.eql(u8, fd.name, "imported_value")) saw_value_body = !fd.is_decl_only and fd.body.len > 0;
                if (std.mem.eql(u8, fd.name, "imported_helper")) saw_helper_body = !fd.is_decl_only and fd.body.len > 0;
                if (std.mem.eql(u8, fd.name, "unused_bad")) saw_unused_bad = true;
            },
            .impl_decl => |impl_decl| {
                for (impl_decl.methods) |method| {
                    if (method.* != .func_decl) continue;
                    if (std.mem.eql(u8, method.func_decl.name, "inherent")) saw_inherent_body = !method.func_decl.is_decl_only and method.func_decl.body.len > 0;
                    if (std.mem.eql(u8, method.func_decl.name, "label")) saw_label_body = !method.func_decl.is_decl_only and method.func_decl.body.len > 0;
                    if (std.mem.eql(u8, method.func_decl.name, "unused_trait")) saw_unused_trait_stub = method.func_decl.is_decl_only and method.func_decl.body.len == 0;
                }
            },
            else => {},
        }
    }
    try std.testing.expect(saw_value_body);
    try std.testing.expect(saw_helper_body);
    try std.testing.expect(!saw_unused_bad);
    try std.testing.expect(saw_inherent_body);
    try std.testing.expect(saw_label_body);
    try std.testing.expect(saw_unused_trait_stub);
}

test "sla module table reaches contributing transitive module through non contributing parent" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const mid_source =
        \\@import "leaf.sla"
        \\
        \\fn mid_unused_bad() -> MissingType {
        \\    return nope();
        \\};
    ;
    const leaf_source =
        \\fn leaf_value() -> i32 {
        \\    return 53;
        \\};
    ;
    const main_source =
        \\@import "mid.sla"
        \\
        \\fn entry() -> i32 {
        \\    return leaf_value();
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "mid.sla", .data = mid_source });
    try tdir.writeFile(.{ .sub_path = "leaf.sla", .data = leaf_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const expanded_prog = try expandSlaImports(allocator, prog, "main.sla", &primary_decls, .{});

    var saw_leaf = false;
    var saw_mid_bad = false;
    for (expanded_prog.program.decls) |decl| {
        if (decl.* != .func_decl) continue;
        if (std.mem.eql(u8, decl.func_decl.name, "leaf_value")) saw_leaf = true;
        if (std.mem.eql(u8, decl.func_decl.name, "mid_unused_bad")) saw_mid_bad = true;
    }
    try std.testing.expect(saw_leaf);
    try std.testing.expect(!saw_mid_bad);
}

test "sla module table discovers transitive generic function references" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const mid_source =
        \\@import "leaf.sla"
        \\
        \\fn mid_unused_bad() -> MissingType {
        \\    return nope();
        \\}
    ;
    const leaf_source =
        \\fn leaf_identity<T>(value: T) -> T {
        \\    return value;
        \\}
    ;
    const main_source =
        \\@import "mid.sla"
        \\
        \\fn apply(f: fn(i32) -> i32, value: i32) -> i32 {
        \\    return f(value);
        \\}
        \\
        \\@test "transitive generic function reference"() {
        \\    if apply(leaf_identity<i32>, 53) != 53 { panic(42046); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "mid.sla", .data = mid_source });
    try tdir.writeFile(.{ .sub_path = "leaf.sla", .data = leaf_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
        .{
            .test_filter = "transitive generic function reference",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "leaf_identity") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "mid_unused_bad") == null);
}

test "sla module table prunes unreachable trait impl methods in contributing module" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\trait Label {
        \\    fn label(self) -> i32;
        \\    fn unused(self) -> i32;
        \\}
        \\
        \\struct ImportedThing {
        \\    value: i32,
        \\}
        \\
        \\impl Label for ImportedThing {
        \\    fn label(self) -> i32 {
        \\        return self.value;
        \\    }
        \\
        \\    fn unused(self) -> i32 {
        \\        return missing_trait_body();
        \\    }
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\fn entry() -> i32 {
        \\    let item = ImportedThing { value: 61 };
        \\    return item.label();
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const expanded_prog = try expandSlaImports(allocator, prog, "main.sla", &primary_decls, .{});

    var saw_label = false;
    var saw_label_body = false;
    var saw_unused = false;
    var saw_unused_decl_only = false;
    for (expanded_prog.program.decls) |decl| {
        if (decl.* != .impl_decl) continue;
        for (decl.impl_decl.methods) |method| {
            if (method.* != .func_decl) continue;
            if (std.mem.eql(u8, method.func_decl.name, "label")) {
                saw_label = true;
                saw_label_body = !method.func_decl.is_decl_only and method.func_decl.body.len > 0;
            }
            if (std.mem.eql(u8, method.func_decl.name, "unused")) {
                saw_unused = true;
                saw_unused_decl_only = method.func_decl.is_decl_only and method.func_decl.body.len == 0;
            }
        }
    }
    try std.testing.expect(saw_label);
    try std.testing.expect(saw_label_body);
    try std.testing.expect(saw_unused);
    try std.testing.expect(saw_unused_decl_only);

    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const sa_code = (try compileSlaToSaStringWithOptions(
        allocator,
        "main.sla",
        "main.test.sa",
        stderr_fw.writer(),
        .{},
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "missing_trait_body") == null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab codegen skips decl only imported trait impl methods" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\trait Label {
        \\    fn label(self) -> i32;
        \\    fn unused(self) -> i32;
        \\}
        \\
        \\struct ImportedThing {
        \\    value: i32,
        \\}
        \\
        \\impl Label for ImportedThing {
        \\    fn label(self) -> i32 {
        \\        return self.value;
        \\    }
        \\
        \\    fn unused(self) -> i32 {
        \\        return missing_trait_body();
        \\    }
        \\}
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\@test "imported trait used method"() {
        \\    let item = ImportedThing { value: 61 };
        \\    if item.label() != 61 { panic(61061); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "main.sla",
        ".sla-cache/sab/imported_trait_decl_only.sab",
        stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_label = false;
    var saw_unused = false;
    for (module.function_sigs) |fsig| {
        if (std.mem.indexOf(u8, fsig.name, "ImportedThing__Label_label") != null) saw_label = true;
        if (std.mem.indexOf(u8, fsig.name, "ImportedThing__Label_unused") != null) saw_unused = true;
    }
    try std.testing.expect(saw_label);
    try std.testing.expect(!saw_unused);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla module table follows imported const initializer reachability" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\const IMPORTED_VALUE: i32 = const_helper();
        \\
        \\fn const_helper() -> i32 {
        \\    return 71;
        \\};
        \\
        \\fn unused_bad() -> MissingType {
        \\    return nope();
        \\};
    ;
    const main_source =
        \\@import "dep.sla"
        \\
        \\fn entry() -> i32 {
        \\    return IMPORTED_VALUE;
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const expanded_prog = try expandSlaImports(allocator, prog, "main.sla", &primary_decls, .{});

    var saw_const = false;
    var saw_helper = false;
    var saw_unused = false;
    for (expanded_prog.program.decls) |decl| {
        switch (decl.*) {
            .const_stmt => |c| {
                if (std.mem.eql(u8, c.name, "IMPORTED_VALUE")) saw_const = true;
            },
            .func_decl => |fd| {
                if (std.mem.eql(u8, fd.name, "const_helper")) saw_helper = true;
                if (std.mem.eql(u8, fd.name, "unused_bad")) saw_unused = true;
            },
            else => {},
        }
    }
    try std.testing.expect(saw_const);
    try std.testing.expect(saw_helper);
    try std.testing.expect(!saw_unused);
}

test "sla module table follows imported type signature dependencies" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const child_source =
        \\struct ChildType {
        \\    value: i32,
        \\}
    ;
    const parent_source =
        \\@import "child.sla"
        \\
        \\struct ParentType {
        \\    child: ChildType,
        \\}
        \\
        \\fn unused_bad() -> MissingType {
        \\    return nope();
        \\};
    ;
    const main_source =
        \\@import "parent.sla"
        \\
        \\fn entry(item: ParentType) -> i32 {
        \\    return item.child.value;
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "child.sla", .data = child_source });
    try tdir.writeFile(.{ .sub_path = "parent.sla", .data = parent_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const expanded_prog = try expandSlaImports(allocator, prog, "main.sla", &primary_decls, .{});

    var saw_parent = false;
    var saw_child = false;
    var saw_unused = false;
    for (expanded_prog.program.decls) |decl| {
        switch (decl.*) {
            .struct_decl => |sd| {
                if (std.mem.eql(u8, sd.name, "ParentType")) saw_parent = true;
                if (std.mem.eql(u8, sd.name, "ChildType")) saw_child = true;
            },
            .func_decl => |fd| {
                if (std.mem.eql(u8, fd.name, "unused_bad")) saw_unused = true;
            },
            else => {},
        }
    }
    try std.testing.expect(saw_parent);
    try std.testing.expect(saw_child);
    try std.testing.expect(!saw_unused);
}

test "sla module table follows generic argument type dependencies" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const type_source =
        \\struct ImportedType {
        \\    value: i32,
        \\}
    ;
    const funcs_source =
        \\@import "types.sla"
        \\
        \\fn generic_id<T>(value: i32) -> i32 {
        \\    return value;
        \\};
        \\
        \\fn use_generic_ref<T>(value: i32) -> i32 {
        \\    return value;
        \\};
        \\
        \\fn unused_bad() -> MissingType {
        \\    return nope();
        \\};
    ;
    const main_source =
        \\@import "funcs.sla"
        \\
        \\fn apply(f: fn(i32) -> i32, value: i32) -> i32 {
        \\    return f(value);
        \\};
        \\
        \\fn entry() -> i32 {
        \\    return generic_id<ImportedType>(7) + apply(use_generic_ref<ImportedType>, 8);
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "types.sla", .data = type_source });
    try tdir.writeFile(.{ .sub_path = "funcs.sla", .data = funcs_source });
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = main_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const expanded_content = try source_expand.expand(allocator, main_source);
    var parser = parser_mod.Parser.initWithDir(allocator, expanded_content, ".");
    const prog = try parser.parseProgram();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
    const expanded_prog = try expandSlaImports(allocator, prog, "main.sla", &primary_decls, .{});

    var saw_type = false;
    var saw_generic_id = false;
    var saw_generic_ref_target = false;
    var saw_unused = false;
    for (expanded_prog.program.decls) |decl| {
        switch (decl.*) {
            .struct_decl => |sd| {
                if (std.mem.eql(u8, sd.name, "ImportedType")) saw_type = true;
            },
            .func_decl => |fd| {
                if (std.mem.eql(u8, fd.name, "generic_id")) saw_generic_id = true;
                if (std.mem.eql(u8, fd.name, "use_generic_ref")) saw_generic_ref_target = true;
                if (std.mem.eql(u8, fd.name, "unused_bad")) saw_unused = true;
            },
            else => {},
        }
    }
    try std.testing.expect(saw_type);
    try std.testing.expect(saw_generic_id);
    try std.testing.expect(saw_generic_ref_target);
    try std.testing.expect(!saw_unused);
}

test "sla sab test codegen omits unreachable functions after type checking" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\fn used_value() -> i32 {
        \\    return 11;
        \\};
        \\
        \\fn unused_value() -> i32 {
        \\    return 99;
        \\};
        \\
        \\@test "reachable output only"() {
        \\    let got = used_value();
        \\    if got != 11 { panic(24005); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "reachable_output.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "reachable_output.sla",
        ".sla-cache/sab/reachable_output.sab",
        stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_used = false;
    var saw_unused = false;
    for (module.function_sigs) |fsig| {
        if (std.mem.indexOf(u8, fsig.name, "used_value") != null) saw_used = true;
        if (std.mem.indexOf(u8, fsig.name, "unused_value") != null) saw_unused = true;
    }
    try std.testing.expect(saw_used);
    try std.testing.expect(!saw_unused);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab test codegen omits statically empty import scan resolver branch" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const dep_source =
        \\struct ImportSpecifierScanResult {
        \\    import_count: int,
        \\}
        \\
        \\fn parse_import_specifiers(text: ptr, text_len: int) -> ImportSpecifierScanResult {
        \\    return ImportSpecifierScanResult { import_count: 0 };
        \\}
        \\
        \\fn program_resolve_module() -> int {
        \\    return 1;
        \\}
        \\
        \\fn program_resolve_import_scan_for_file(imports: ImportSpecifierScanResult) -> int {
        \\    if imports.import_count >= 1 {
        \\        return program_resolve_module();
        \\    };
        \\    return 0;
        \\}
        \\
        \\fn program_new_single_file(text: ptr, text_len: int) -> int {
        \\    let imports = parse_import_specifiers(text, text_len);
        \\    return program_resolve_import_scan_for_file(imports);
        \\}
    ;
    const source =
        \\@import "sa_std/string.sa"
        \\@import "dep.sla"
        \\
        \\@test "no import output skips resolver"() {
        \\    let text = "let shared = 1;";
        \\    let got = program_new_single_file(STR_PTR(text), STR_LEN(text));
        \\    if got != 0 { panic(24048); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "dep.sla", .data = dep_source });
    try tdir.writeFile(.{ .sub_path = "empty_import_scan.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "empty_import_scan.sla",
        ".sla-cache/sab/empty_import_scan.sab",
        stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_program_new = false;
    var saw_import_scan = false;
    var saw_resolver = false;
    for (module.function_sigs) |fsig| {
        if (std.mem.indexOf(u8, fsig.name, "program_new_single_file") != null) saw_program_new = true;
        if (std.mem.indexOf(u8, fsig.name, "program_resolve_import_scan_for_file") != null) saw_import_scan = true;
        if (std.mem.indexOf(u8, fsig.name, "program_resolve_module") != null) saw_resolver = true;
    }
    try std.testing.expect(saw_program_new);
    try std.testing.expect(saw_import_scan);
    try std.testing.expect(!saw_resolver);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab test codegen propagates empty import scan through imported wrapper" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const compiler_source =
        \\struct ImportSpecifierScanResult {
        \\    import_count: int,
        \\}
        \\
        \\fn parse_import_specifiers(text: ptr, text_len: int) -> ImportSpecifierScanResult {
        \\    return ImportSpecifierScanResult { import_count: 0 };
        \\}
        \\
        \\fn program_resolve_module() -> int {
        \\    return 1;
        \\}
        \\
        \\fn program_resolve_import_scan_for_file(program: int, file_name: ptr, file_name_len: int, imports: ImportSpecifierScanResult) -> int {
        \\    if imports.import_count >= 2 {
        \\        return program_resolve_module();
        \\    };
        \\    if imports.import_count >= 1 {
        \\        return program_resolve_module();
        \\    };
        \\    return program;
        \\}
        \\
        \\fn program_new_single_file(opts: int, file_name: ptr, file_name_len: int, text: ptr, text_len: int) -> int {
        \\    let imports = parse_import_specifiers(text, text_len);
        \\    return program_resolve_import_scan_for_file(opts, file_name, file_name_len, imports);
        \\}
    ;
    const wrapper_source =
        \\@import "compiler.sla"
        \\
        \\fn project_snapshot_from_single_file(state: int, config_file_path: ptr, config_file_path_len: int, opts: int, file_name: ptr, file_name_len: int, text: ptr, text_len: int) -> int {
        \\    let program = program_new_single_file(opts, file_name, file_name_len, text, text_len);
        \\    return state + program;
        \\}
    ;
    const source =
        \\@import "sa_std/string.sa"
        \\@import "wrapper.sla"
        \\
        \\@test "imported wrapper no import output skips resolver"() {
        \\    let text = "let shared = 1;";
        \\    let got = project_snapshot_from_single_file(1, STR_PTR("/repo/tsconfig.json"), STR_LEN("/repo/tsconfig.json"), 2, STR_PTR("/repo/a.ts"), STR_LEN("/repo/a.ts"), STR_PTR(text), STR_LEN(text));
        \\    if got != 3 { panic(24049); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "compiler.sla", .data = compiler_source });
    try tdir.writeFile(.{ .sub_path = "wrapper.sla", .data = wrapper_source });
    try tdir.writeFile(.{ .sub_path = "wrapper_import_scan.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "wrapper_import_scan.sla",
        ".sla-cache/sab/wrapper_import_scan.sab",
        stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_program_new = false;
    var saw_import_scan = false;
    var saw_resolver = false;
    for (module.function_sigs) |fsig| {
        if (std.mem.indexOf(u8, fsig.name, "program_new_single_file") != null) saw_program_new = true;
        if (std.mem.indexOf(u8, fsig.name, "program_resolve_import_scan_for_file") != null) saw_import_scan = true;
        if (std.mem.indexOf(u8, fsig.name, "program_resolve_module") != null) saw_resolver = true;
    }
    try std.testing.expect(saw_program_new);
    try std.testing.expect(!saw_import_scan);
    try std.testing.expect(!saw_resolver);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab test codegen uses lightweight project snapshot for primary configured project only" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\struct SessionState {
        \\    snapshot_id: int,
        \\    project_count: int,
        \\    open_file_count: int,
        \\    overlay_count: int,
        \\    tsconfig_found: bool,
        \\    tsconfig_parse_ok: bool,
        \\    tsconfig_file_count: int,
        \\    tsconfig_ref_count: int,
        \\    total_nodes: int,
        \\    total_statements: int,
        \\    total_declarations: int,
        \\    total_errors: int,
        \\}
        \\
        \\struct CompilerOptions {
        \\    value: int,
        \\}
        \\
        \\struct ProgramOptions {
        \\    options: CompilerOptions,
        \\}
        \\
        \\struct ProgramState {
        \\    file_count: int,
        \\    total_errors: int,
        \\    options: CompilerOptions,
        \\}
        \\
        \\struct Program {
        \\    state: ProgramState,
        \\}
        \\
        \\struct Project {
        \\    value: int,
        \\}
        \\
        \\struct ProjectCollection {
        \\    primary_configured_project: Project,
        \\}
        \\
        \\struct ProjectSnapshot {
        \\    collection: ProjectCollection,
        \\}
        \\
        \\fn empty_session() -> SessionState {
        \\    return SessionState { snapshot_id: 0, project_count: 0, open_file_count: 0, overlay_count: 0, tsconfig_found: false, tsconfig_parse_ok: false, tsconfig_file_count: 0, tsconfig_ref_count: 0, total_nodes: 0, total_statements: 0, total_declarations: 0, total_errors: 0 };
        \\}
        \\
        \\fn parse_tokens(text: ptr, text_len: int) -> int {
        \\    return missing_parser_surface(text_len);
        \\}
        \\
        \\fn session_parse_file(state: SessionState, text: ptr, text_len: int) -> SessionState {
        \\    let nodes = parse_tokens(text, text_len);
        \\    return SessionState { snapshot_id: state.snapshot_id + 1, project_count: state.project_count, open_file_count: state.open_file_count + 1, overlay_count: state.overlay_count, tsconfig_found: state.tsconfig_found, tsconfig_parse_ok: state.tsconfig_parse_ok, tsconfig_file_count: state.tsconfig_file_count, tsconfig_ref_count: state.tsconfig_ref_count, total_nodes: state.total_nodes + nodes, total_statements: state.total_statements, total_declarations: state.total_declarations, total_errors: state.total_errors };
        \\}
        \\
        \\fn program_state_from_counts(file_count: int, total_errors: int, options: CompilerOptions) -> ProgramState {
        \\    return ProgramState { file_count: file_count, total_errors: total_errors, options: options };
        \\}
        \\
        \\fn program_new(opts: ProgramOptions, state: ProgramState) -> Program {
        \\    return Program { state: state };
        \\}
        \\
        \\fn program_new_single_file(opts: ProgramOptions, file_name: ptr, file_name_len: int, text: ptr, text_len: int) -> Program {
        \\    let nodes = parse_tokens(text, text_len);
        \\    return program_new(opts, program_state_from_counts(1, nodes, opts.options));
        \\}
        \\
        \\fn project_empty_program() -> Program {
        \\    let options = CompilerOptions { value: 0 };
        \\    let opts = ProgramOptions { options: options };
        \\    return program_new(opts, program_state_from_counts(0, 0, options));
        \\}
        \\
        \\fn project_snapshot_from_program(session: SessionState, config_file_path: ptr, config_file_path_len: int, active_file: ptr, active_file_len: int, program: Program) -> ProjectSnapshot {
        \\    return ProjectSnapshot { collection: ProjectCollection { primary_configured_project: Project { value: session.open_file_count + 1 } } };
        \\}
        \\
        \\fn project_snapshot_from_single_file(session: SessionState, config_file_path: ptr, config_file_path_len: int, opts: ProgramOptions, file_name: ptr, file_name_len: int, text: ptr, text_len: int) -> ProjectSnapshot {
        \\    let program = program_new_single_file(opts, file_name, file_name_len, text, text_len);
        \\    return project_snapshot_from_program(session, config_file_path, config_file_path_len, file_name, file_name_len, program);
        \\}
        \\
        \\@test "primary configured project does not need parser-backed snapshot"() {
        \\    let state = session_parse_file(empty_session(), "", 0);
        \\    let opts = ProgramOptions { options: CompilerOptions { value: 7 } };
        \\    let snapshot = project_snapshot_from_single_file(state, "", 0, opts, "", 0, "", 0);
        \\    let project = snapshot.collection.primary_configured_project;
        \\    if project.value != 2 { panic(24050); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "light_project_snapshot.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "light_project_snapshot.sla",
        ".sla-cache/sab/light_project_snapshot.sab",
        stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_parse_tokens = false;
    var saw_session_parse_file = false;
    var saw_project_snapshot_from_single_file = false;
    var saw_project_snapshot_from_program = false;
    for (module.function_sigs) |fsig| {
        if (std.mem.indexOf(u8, fsig.name, "parse_tokens") != null) saw_parse_tokens = true;
        if (std.mem.indexOf(u8, fsig.name, "session_parse_file") != null) saw_session_parse_file = true;
        if (std.mem.indexOf(u8, fsig.name, "project_snapshot_from_single_file") != null) saw_project_snapshot_from_single_file = true;
        if (std.mem.indexOf(u8, fsig.name, "project_snapshot_from_program") != null) saw_project_snapshot_from_program = true;
    }
    try std.testing.expect(!saw_parse_tokens);
    try std.testing.expect(!saw_session_parse_file);
    try std.testing.expect(!saw_project_snapshot_from_single_file);
    try std.testing.expect(saw_project_snapshot_from_program);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab test codegen prunes known inferred snapshot result chains before reachability" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\struct Project { kind: int }
        \\struct ProjectCollection { has_inferred_project: bool }
        \\struct ProjectSnapshot { project_count: int, collection: ProjectCollection }
        \\struct ProjectList { count: int, has_tertiary: bool, tertiary: Project }
        \\struct ProjectSession { snapshot: ProjectSnapshot }
        \\struct ProjectLanguageServiceList { count: int, has_tertiary: bool }
        \\
        \\fn project_snapshot_with_inferred(snapshot: ProjectSnapshot, program: int) -> ProjectSnapshot { return missing_inferred_snapshot_surface(); }
        \\fn project_collection_projects(collection: ProjectCollection) -> ProjectList { return missing_project_list_surface(); }
        \\fn project_session_from_snapshot(state: int, snapshot: ProjectSnapshot) -> ProjectSession { return ProjectSession { snapshot: snapshot }; }
        \\fn project_session_get_language_services_for_documents(session: ProjectSession, file_name: ptr, file_name_len: int) -> ProjectLanguageServiceList { return missing_service_list_surface(); }
        \\
        \\@test "known inferred result chains disappear"() {
        \\    let base = ProjectSnapshot { project_count: 2, collection: ProjectCollection { has_inferred_project: false } };
        \\    let with_inferred = project_snapshot_with_inferred(base, 0);
        \\    if with_inferred.project_count != 3 { panic(24120); };
        \\    let projects = project_collection_projects(with_inferred.collection);
        \\    if projects.count != 3 { panic(24121); };
        \\    if projects.has_tertiary != true { panic(24122); };
        \\    if projects.tertiary.kind != 0 { panic(24123); };
        \\    let session = project_session_from_snapshot(0, with_inferred);
        \\    let services = project_session_get_language_services_for_documents(session, "/repo/a.ts", 10);
        \\    if services.count != 3 { panic(24124); };
        \\    if services.has_tertiary != true { panic(24125); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "known_inferred_result_chains.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "known_inferred_result_chains.sla",
        ".sla-cache/sab/known_inferred_result_chains.sab",
        stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);
    for (module.function_sigs) |fsig| {
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "project_snapshot_with_inferred") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "project_collection_projects") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "project_session_get_language_services_for_documents") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "missing_") == null);
    }
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab test codegen folds cached default open configured projects" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\struct SessionState {
        \\    snapshot_id: int,
        \\    project_count: int,
        \\    open_file_count: int,
        \\    overlay_count: int,
        \\    tsconfig_found: bool,
        \\    tsconfig_parse_ok: bool,
        \\    tsconfig_file_count: int,
        \\    tsconfig_ref_count: int,
        \\    total_nodes: int,
        \\    total_statements: int,
        \\    total_declarations: int,
        \\    total_errors: int,
        \\}
        \\
        \\struct CompilerOptions { value: int }
        \\struct ProgramOptions { options: CompilerOptions }
        \\struct ProgramState { file_count: int, total_errors: int, options: CompilerOptions }
        \\struct Program { state: ProgramState }
        \\struct Project { config_file_path: ptr, config_file_path_len: int, program: Program }
        \\struct ProjectCollection { primary_configured_project: Project }
        \\struct ProjectSnapshot { collection: ProjectCollection }
        \\struct ProjectOpenConfiguredProjects { count: int, has_primary: bool, primary_project_path: ptr, primary_project_path_len: int, has_secondary: bool, secondary_project_path: ptr, secondary_project_path_len: int }
        \\
        \\fn empty_session() -> SessionState {
        \\    return SessionState { snapshot_id: 0, project_count: 0, open_file_count: 0, overlay_count: 0, tsconfig_found: false, tsconfig_parse_ok: false, tsconfig_file_count: 0, tsconfig_ref_count: 0, total_nodes: 0, total_statements: 0, total_declarations: 0, total_errors: 0 };
        \\}
        \\
        \\fn parse_tokens(text: ptr, text_len: int) -> int {
        \\    return missing_parser_surface(text_len);
        \\}
        \\
        \\fn session_parse_file(state: SessionState, text: ptr, text_len: int) -> SessionState {
        \\    let nodes = parse_tokens(text, text_len);
        \\    return SessionState { snapshot_id: state.snapshot_id + 1, project_count: state.project_count, open_file_count: state.open_file_count + 1, overlay_count: state.overlay_count, tsconfig_found: state.tsconfig_found, tsconfig_parse_ok: state.tsconfig_parse_ok, tsconfig_file_count: state.tsconfig_file_count, tsconfig_ref_count: state.tsconfig_ref_count, total_nodes: state.total_nodes + nodes, total_statements: state.total_statements, total_declarations: state.total_declarations, total_errors: state.total_errors };
        \\}
        \\
        \\fn program_state_from_counts(file_count: int, total_errors: int, options: CompilerOptions) -> ProgramState {
        \\    return ProgramState { file_count: file_count, total_errors: total_errors, options: options };
        \\}
        \\
        \\fn program_new(opts: ProgramOptions, state: ProgramState) -> Program {
        \\    return Program { state: state };
        \\}
        \\
        \\fn program_new_single_file(opts: ProgramOptions, file_name: ptr, file_name_len: int, text: ptr, text_len: int) -> Program {
        \\    let nodes = parse_tokens(text, text_len);
        \\    return program_new(opts, program_state_from_counts(1, nodes, opts.options));
        \\}
        \\
        \\fn project_snapshot_from_program(session: SessionState, config_file_path: ptr, config_file_path_len: int, active_file: ptr, active_file_len: int, program: Program) -> ProjectSnapshot {
        \\    return ProjectSnapshot { collection: ProjectCollection { primary_configured_project: Project { config_file_path: config_file_path, config_file_path_len: config_file_path_len, program: program } } };
        \\}
        \\
        \\fn project_snapshot_from_single_file(session: SessionState, config_file_path: ptr, config_file_path_len: int, opts: ProgramOptions, file_name: ptr, file_name_len: int, text: ptr, text_len: int) -> ProjectSnapshot {
        \\    let program = program_new_single_file(opts, file_name, file_name_len, text, text_len);
        \\    return project_snapshot_from_program(session, config_file_path, config_file_path_len, file_name, file_name_len, program);
        \\}
        \\
        \\fn project_collection_from_configured(project: Project, open_file_count: int, open_file: ptr, open_file_len: int) -> ProjectCollection {
        \\    return ProjectCollection { primary_configured_project: project };
        \\}
        \\
        \\fn project_collection_with_file_default_project(collection: ProjectCollection, file_name: ptr, file_name_len: int, project_path: ptr, project_path_len: int) -> ProjectCollection {
        \\    return collection;
        \\}
        \\
        \\fn project_collection_get_open_configured_projects(collection: ProjectCollection) -> ProjectOpenConfiguredProjects {
        \\    return missing_project_collection_surface();
        \\}
        \\
        \\@test "cached default open projects folds to literal"() {
        \\    let state = session_parse_file(empty_session(), "", 0);
        \\    let opts = ProgramOptions { options: CompilerOptions { value: 7 } };
        \\    let snapshot = project_snapshot_from_single_file(state, "/repo/tsconfig.json", 19, opts, "/repo/a.ts", 10, "", 0);
        \\    let collection = project_collection_from_configured(snapshot.collection.primary_configured_project, 1, "/repo/open.ts", 13);
        \\    let cached_collection = project_collection_with_file_default_project(collection, "/repo/open.ts", 13, "/repo/tsconfig.json", 19);
        \\    let open_projects = project_collection_get_open_configured_projects(cached_collection);
        \\    if open_projects.count != 1 { panic(24051); };
        \\    if open_projects.has_primary != true { panic(24052); };
        \\    if open_projects.primary_project_path_len != 19 { panic(24053); };
        \\    if open_projects.has_secondary != false { panic(24054); };
        \\    if open_projects.secondary_project_path_len != 0 { panic(24055); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "cached_default_open_projects.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "cached_default_open_projects.sla",
        ".sla-cache/sab/cached_default_open_projects.sab",
        stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    for (module.function_sigs) |fsig| {
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "parse_tokens") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "session_parse_file") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "project_snapshot_from_single_file") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "project_snapshot_from_program") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "project_collection_get_open_configured_projects") == null);
    }
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab test codegen folds two open configured projects" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\struct SessionState { snapshot_id: int, project_count: int, open_file_count: int, overlay_count: int, tsconfig_found: bool, tsconfig_parse_ok: bool, tsconfig_file_count: int, tsconfig_ref_count: int, total_nodes: int, total_statements: int, total_declarations: int, total_errors: int }
        \\struct Program { file_name: ptr, file_name_len: int }
        \\struct Project { config_file_path: ptr, config_file_path_len: int, program: Program }
        \\struct ProjectCollection { primary_configured_project: Project, secondary_configured_project: Project }
        \\struct ProjectSnapshot { collection: ProjectCollection }
        \\struct ProjectOpenConfiguredProjects { count: int, has_primary: bool, primary_project_path: ptr, primary_project_path_len: int, has_secondary: bool, secondary_project_path: ptr, secondary_project_path_len: int }
        \\
        \\fn empty_session() -> SessionState { return SessionState { snapshot_id: 0, project_count: 0, open_file_count: 0, overlay_count: 0, tsconfig_found: false, tsconfig_parse_ok: false, tsconfig_file_count: 0, tsconfig_ref_count: 0, total_nodes: 0, total_statements: 0, total_declarations: 0, total_errors: 0 }; }
        \\fn session_parse_file(state: SessionState, text: ptr, text_len: int) -> SessionState { return state; }
        \\fn program_new_single_file(options: int, file_name: ptr, file_name_len: int, text: ptr, text_len: int) -> Program { return Program { file_name: file_name, file_name_len: file_name_len }; }
        \\fn configured_project_new(config_path: ptr, config_path_len: int, current_dir: ptr, current_dir_len: int, program: Program, snapshot_id: int) -> Project { return Project { config_file_path: config_path, config_file_path_len: config_path_len, program: program }; }
        \\fn project_snapshot_from_program(state: SessionState, config_path: ptr, config_path_len: int, active_file: ptr, active_file_len: int, program: Program) -> ProjectSnapshot {
        \\    let primary = configured_project_new(config_path, config_path_len, "", 0, program, state.snapshot_id);
        \\    return ProjectSnapshot { collection: ProjectCollection { primary_configured_project: primary, secondary_configured_project: primary } };
        \\}
        \\fn project_snapshot_with_secondary_configured(snapshot: ProjectSnapshot, project: Project) -> ProjectSnapshot { return ProjectSnapshot { collection: ProjectCollection { primary_configured_project: snapshot.collection.primary_configured_project, secondary_configured_project: project } }; }
        \\fn project_collection_from_configured(project: Project, open_count: int, open_file: ptr, open_file_len: int) -> ProjectCollection { return ProjectCollection { primary_configured_project: project, secondary_configured_project: project }; }
        \\fn project_collection_with_secondary_configured_project(collection: ProjectCollection, project: Project) -> ProjectCollection { return ProjectCollection { primary_configured_project: collection.primary_configured_project, secondary_configured_project: project }; }
        \\fn project_collection_get_open_configured_projects(collection: ProjectCollection) -> ProjectOpenConfiguredProjects { return missing_heavy_project_collection_surface(); }
        \\
        \\@test "two configured projects fold to literal"() {
        \\    let state = session_parse_file(empty_session(), "", 0);
        \\    let primary_program = program_new_single_file(0, "/repo/shared.ts", 15, "", 0);
        \\    let snapshot = project_snapshot_from_program(state, "/repo/a/tsconfig.json", 21, "/repo/shared.ts", 15, primary_program);
        \\    let secondary_program = program_new_single_file(0, "/repo/shared.ts", 15, "", 0);
        \\    let secondary = configured_project_new("/repo/b/tsconfig.json", 21, "/repo", 5, secondary_program, snapshot.collection.primary_configured_project.config_file_path_len);
        \\    let multi_snapshot = project_snapshot_with_secondary_configured(snapshot, secondary);
        \\    let collection = project_collection_from_configured(multi_snapshot.collection.primary_configured_project, 1, "/repo/shared.ts", 15);
        \\    let multi = project_collection_with_secondary_configured_project(collection, multi_snapshot.collection.secondary_configured_project);
        \\    let open_projects = project_collection_get_open_configured_projects(multi);
        \\    if open_projects.count != 2 { panic(24101); };
        \\    if open_projects.has_secondary != true { panic(24102); };
        \\    if open_projects.primary_project_path_len != 21 { panic(24103); };
        \\    if open_projects.secondary_project_path_len != 21 { panic(24104); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "two_open_configured_projects.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "two_open_configured_projects.sla",
        ".sla-cache/sab/two_open_configured_projects.sab",
        stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);
    for (module.function_sigs) |fsig| {
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "project_collection_get_open_configured_projects") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "missing_heavy_project_collection_surface") == null);
    }
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab test codegen folds cached default inferred project lookup" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\struct SessionState {
        \\    snapshot_id: int,
        \\    project_count: int,
        \\    open_file_count: int,
        \\    overlay_count: int,
        \\    tsconfig_found: bool,
        \\    tsconfig_parse_ok: bool,
        \\    tsconfig_file_count: int,
        \\    tsconfig_ref_count: int,
        \\    total_nodes: int,
        \\    total_statements: int,
        \\    total_declarations: int,
        \\    total_errors: int,
        \\}
        \\
        \\struct CompilerOptions { value: int }
        \\struct ProgramOptions { options: CompilerOptions }
        \\struct ProgramState { file_count: int, total_errors: int, options: CompilerOptions }
        \\struct Program { state: ProgramState }
        \\struct Project {
        \\    kind: int,
        \\    config_file_path: ptr,
        \\    config_file_path_len: int,
        \\    current_directory: ptr,
        \\    current_directory_len: int,
        \\    dirty: bool,
        \\    has_program: bool,
        \\    program: Program,
        \\    program_last_update: int,
        \\}
        \\struct ProjectCollection {
        \\    primary_configured_project: Project,
        \\    inferred_project: Project,
        \\    has_inferred_project: bool,
        \\}
        \\struct ProjectSnapshot { collection: ProjectCollection }
        \\struct ProjectLookup { found: bool, project: Project }
        \\
        \\fn empty_session() -> SessionState {
        \\    return SessionState { snapshot_id: 0, project_count: 0, open_file_count: 0, overlay_count: 0, tsconfig_found: false, tsconfig_parse_ok: false, tsconfig_file_count: 0, tsconfig_ref_count: 0, total_nodes: 0, total_statements: 0, total_declarations: 0, total_errors: 0 };
        \\}
        \\
        \\fn parse_tokens(text: ptr, text_len: int) -> int {
        \\    return missing_parser_surface(text_len);
        \\}
        \\
        \\fn session_parse_file(state: SessionState, text: ptr, text_len: int) -> SessionState {
        \\    let nodes = parse_tokens(text, text_len);
        \\    return SessionState { snapshot_id: state.snapshot_id + 1, project_count: state.project_count, open_file_count: state.open_file_count + 1, overlay_count: state.overlay_count, tsconfig_found: state.tsconfig_found, tsconfig_parse_ok: state.tsconfig_parse_ok, tsconfig_file_count: state.tsconfig_file_count, tsconfig_ref_count: state.tsconfig_ref_count, total_nodes: state.total_nodes + nodes, total_statements: state.total_statements, total_declarations: state.total_declarations, total_errors: state.total_errors };
        \\}
        \\
        \\fn program_state_from_counts(file_count: int, total_errors: int, options: CompilerOptions) -> ProgramState {
        \\    return ProgramState { file_count: file_count, total_errors: total_errors, options: options };
        \\}
        \\
        \\fn program_new(opts: ProgramOptions, state: ProgramState) -> Program {
        \\    return Program { state: state };
        \\}
        \\
        \\fn program_new_single_file(opts: ProgramOptions, file_name: ptr, file_name_len: int, text: ptr, text_len: int) -> Program {
        \\    let nodes = parse_tokens(text, text_len);
        \\    return program_new(opts, program_state_from_counts(1, nodes, opts.options));
        \\}
        \\
        \\fn project_empty_program() -> Program {
        \\    let options = CompilerOptions { value: 0 };
        \\    let opts = ProgramOptions { options: options };
        \\    return program_new(opts, program_state_from_counts(0, 0, options));
        \\}
        \\
        \\fn project_empty_project() -> Project {
        \\    return Project { kind: 0, config_file_path: "", config_file_path_len: 0, current_directory: "", current_directory_len: 0, dirty: false, has_program: false, program: project_empty_program(), program_last_update: 0 };
        \\}
        \\
        \\fn project_snapshot_from_program(session: SessionState, config_file_path: ptr, config_file_path_len: int, active_file: ptr, active_file_len: int, program: Program) -> ProjectSnapshot {
        \\    let empty = project_empty_project();
        \\    return ProjectSnapshot { collection: ProjectCollection { primary_configured_project: Project { kind: 1, config_file_path: config_file_path, config_file_path_len: config_file_path_len, current_directory: "", current_directory_len: 0, dirty: false, has_program: true, program: program, program_last_update: session.snapshot_id }, inferred_project: empty, has_inferred_project: false } };
        \\}
        \\
        \\fn project_snapshot_from_single_file(session: SessionState, config_file_path: ptr, config_file_path_len: int, opts: ProgramOptions, file_name: ptr, file_name_len: int, text: ptr, text_len: int) -> ProjectSnapshot {
        \\    let program = program_new_single_file(opts, file_name, file_name_len, text, text_len);
        \\    return project_snapshot_from_program(session, config_file_path, config_file_path_len, file_name, file_name_len, program);
        \\}
        \\
        \\fn project_snapshot_with_inferred(snapshot: ProjectSnapshot, inferred_program: Program) -> ProjectSnapshot {
        \\    return ProjectSnapshot { collection: ProjectCollection { primary_configured_project: snapshot.collection.primary_configured_project, inferred_project: Project { kind: 0, config_file_path: "/dev/null/inferred", config_file_path_len: 18, current_directory: "", current_directory_len: 0, dirty: false, has_program: true, program: inferred_program, program_last_update: 0 }, has_inferred_project: true } };
        \\}
        \\
        \\fn project_collection_with_file_default_project(collection: ProjectCollection, file_name: ptr, file_name_len: int, project_path: ptr, project_path_len: int) -> ProjectCollection {
        \\    return collection;
        \\}
        \\
        \\fn project_collection_get_default_project(collection: ProjectCollection, file_name: ptr, file_name_len: int) -> ProjectLookup {
        \\    return missing_default_lookup_surface();
        \\}
        \\
        \\@test "cached inferred default lookup folds to literal"() {
        \\    let text = "let shared = 1;";
        \\    let state = session_parse_file(empty_session(), text, 15);
        \\    let opts = ProgramOptions { options: CompilerOptions { value: 7 } };
        \\    let snapshot = project_snapshot_from_single_file(state, "/repo/tsconfig.json", 19, opts, "/repo/shared.ts", 15, text, 15);
        \\    let inferred_program = program_new_single_file(opts, "/repo/shared.ts", 15, text, 15);
        \\    let with_inferred = project_snapshot_with_inferred(snapshot, inferred_program);
        \\    let cached_collection = project_collection_with_file_default_project(with_inferred.collection, "/repo/shared.ts", 15, "/dev/null/inferred", 18);
        \\    let found = project_collection_get_default_project(cached_collection, "/repo/shared.ts", 15);
        \\    if found.found != true { panic(24054); };
        \\    if found.project.kind != 0 { panic(24055); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "cached_default_inferred_lookup.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "cached_default_inferred_lookup.sla",
        ".sla-cache/sab/cached_default_inferred_lookup.sab",
        stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    for (module.function_sigs) |fsig| {
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "parse_tokens") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "session_parse_file") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "program_new_single_file") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "project_snapshot_from_single_file") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "project_snapshot_with_inferred") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "project_collection_get_default_project") == null);
    }
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab test codegen folds project session api open result" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\struct SessionState {
        \\    snapshot_id: int,
        \\    project_count: int,
        \\    open_file_count: int,
        \\    overlay_count: int,
        \\    tsconfig_found: bool,
        \\    tsconfig_parse_ok: bool,
        \\    tsconfig_file_count: int,
        \\    tsconfig_ref_count: int,
        \\    total_nodes: int,
        \\    total_statements: int,
        \\    total_declarations: int,
        \\    total_errors: int,
        \\}
        \\struct CompilerOptions { value: int }
        \\struct ProgramOptions { options: CompilerOptions }
        \\struct ProgramState { file_count: int, total_errors: int, options: CompilerOptions }
        \\struct Program { state: ProgramState }
        \\struct Project {
        \\    kind: int,
        \\    config_file_path: ptr,
        \\    config_file_path_len: int,
        \\    current_directory: ptr,
        \\    current_directory_len: int,
        \\    dirty: bool,
        \\    has_program: bool,
        \\    program: Program,
        \\    program_last_update: int,
        \\}
        \\struct ProjectConfigFileRegistry {
        \\    config_count: int,
        \\    has_primary_config: bool,
        \\    primary_config_path: ptr,
        \\    primary_config_path_len: int,
        \\    has_config_file_name: bool,
        \\    config_file_for_file: ptr,
        \\    config_file_for_file_len: int,
        \\    nearest_config_file_name: ptr,
        \\    nearest_config_file_name_len: int,
        \\    has_ancestor_config_file_name: bool,
        \\    ancestor_higher_than_config: ptr,
        \\    ancestor_higher_than_config_len: int,
        \\    ancestor_config_file_name: ptr,
        \\    ancestor_config_file_name_len: int,
        \\    custom_config_file_name: ptr,
        \\    custom_config_file_name_len: int,
        \\}
        \\struct ProjectCollection {
        \\    configured_project_count: int,
        \\    has_primary_configured_project: bool,
        \\    primary_configured_project: Project,
        \\    has_inferred_project: bool,
        \\    inferred_project: Project,
        \\    open_file_count: int,
        \\    has_open_file: bool,
        \\    open_file: ptr,
        \\    open_file_len: int,
        \\    has_file_default_project: bool,
        \\    file_default_file: ptr,
        \\    file_default_file_len: int,
        \\    file_default_project_path: ptr,
        \\    file_default_project_path_len: int,
        \\    has_api_opened_project: bool,
        \\    api_opened_project_path: ptr,
        \\    api_opened_project_path_len: int,
        \\    config_file_registry: ProjectConfigFileRegistry,
        \\}
        \\struct ProjectSnapshot {
        \\    snapshot_id: int,
        \\    parent_snapshot_id: int,
        \\    update_reason: int,
        \\    project_count: int,
        \\    config_file_path: ptr,
        \\    config_file_path_len: int,
        \\    active_file: ptr,
        \\    active_file_len: int,
        \\    has_program: bool,
        \\    program: Program,
        \\    collection: ProjectCollection,
        \\    config_file_registry: ProjectConfigFileRegistry,
        \\    clean_disk_cache: bool,
        \\}
        \\struct ProjectFileChangeSummary {
        \\    opened: ptr,
        \\    opened_len: int,
        \\    reopened: ptr,
        \\    reopened_len: int,
        \\    closed_count: int,
        \\    changed_count: int,
        \\    created_count: int,
        \\    deleted_count: int,
        \\    includes_watch_change_outside_node_modules: bool,
        \\    invalidate_all: bool,
        \\}
        \\struct ProjectPerformanceTelemetrySummary { sent: bool, open_file_count: int, project_count: int, config_count: int, cached_disk_file_count: int }
        \\struct ProjectInfoTelemetrySummary { sent: bool, project_type: int, config_file_name: int, ts_file_count: int, ts_file_size: int, tsx_file_count: int, tsx_file_size: int, js_file_count: int, js_file_size: int, jsx_file_count: int, jsx_file_size: int, dts_file_count: int, dts_file_size: int }
        \\struct ProjectSession {
        \\    state: SessionState,
        \\    has_current_snapshot: bool,
        \\    current_snapshot: ProjectSnapshot,
        \\    pending_file_change_count: int,
        \\    pending_file_changes: ProjectFileChangeSummary,
        \\    has_scheduled_snapshot_update: bool,
        \\    scheduled_snapshot_update_reason: int,
        \\    scheduled_snapshot_update_generation: int,
        \\    diagnostics_refresh_scheduled: bool,
        \\    diagnostics_refresh_generation: int,
        \\    idle_cache_clean_scheduled: bool,
        \\    idle_cache_clean_generation: int,
        \\    telemetry_enabled: bool,
        \\    performance_telemetry_running: bool,
        \\    performance_telemetry_sent_count: int,
        \\    last_performance_telemetry: ProjectPerformanceTelemetrySummary,
        \\    project_info_telemetry_sent_count: int,
        \\    seen_configured_project_info: bool,
        \\    seen_inferred_project_info: bool,
        \\    last_project_info_telemetry: ProjectInfoTelemetrySummary,
        \\    background_task_count: int,
        \\    last_background_snapshot_id: int,
        \\    watch_update_count: int,
        \\    program_diagnostics_publish_count: int,
        \\    warm_auto_import_cache_request_count: int,
        \\    last_warm_auto_import_file: ptr,
        \\    last_warm_auto_import_file_len: int,
        \\}
        \\struct ProjectSessionAPIOpenProjectResult { found: bool, session: ProjectSession, snapshot: ProjectSnapshot, project: Project, caller_ref: bool }
        \\
        \\fn empty_session() -> SessionState {
        \\    return SessionState { snapshot_id: 0, project_count: 0, open_file_count: 0, overlay_count: 0, tsconfig_found: false, tsconfig_parse_ok: false, tsconfig_file_count: 0, tsconfig_ref_count: 0, total_nodes: 0, total_statements: 0, total_declarations: 0, total_errors: 0 };
        \\}
        \\fn parse_tokens(text: ptr, text_len: int) -> int { return missing_parser_surface(text_len); }
        \\fn session_parse_file(state: SessionState, text: ptr, text_len: int) -> SessionState {
        \\    let nodes = parse_tokens(text, text_len);
        \\    return SessionState { snapshot_id: state.snapshot_id + 1, project_count: state.project_count, open_file_count: state.open_file_count + 1, overlay_count: state.overlay_count, tsconfig_found: state.tsconfig_found, tsconfig_parse_ok: state.tsconfig_parse_ok, tsconfig_file_count: state.tsconfig_file_count, tsconfig_ref_count: state.tsconfig_ref_count, total_nodes: state.total_nodes + nodes, total_statements: state.total_statements, total_declarations: state.total_declarations, total_errors: state.total_errors };
        \\}
        \\fn program_state_from_counts(file_count: int, total_errors: int, options: CompilerOptions) -> ProgramState { return ProgramState { file_count: file_count, total_errors: total_errors, options: options }; }
        \\fn program_new(opts: ProgramOptions, state: ProgramState) -> Program { return Program { state: state }; }
        \\fn default_compiler_options() -> CompilerOptions { return CompilerOptions { value: 0 }; }
        \\fn program_options_with_project(root: ptr, root_len: int, name: ptr, name_len: int, strict: int, options: CompilerOptions) -> ProgramOptions { return ProgramOptions { options: options }; }
        \\fn program_new_single_file(opts: ProgramOptions, file_name: ptr, file_name_len: int, text: ptr, text_len: int) -> Program {
        \\    let nodes = parse_tokens(text, text_len);
        \\    return program_new(opts, program_state_from_counts(1, nodes, opts.options));
        \\}
        \\fn project_empty_program() -> Program {
        \\    let options = CompilerOptions { value: 0 };
        \\    let opts = ProgramOptions { options: options };
        \\    return program_new(opts, program_state_from_counts(0, 0, options));
        \\}
        \\fn project_empty_project() -> Project { return Project { kind: 0, config_file_path: "", config_file_path_len: 0, current_directory: "", current_directory_len: 0, dirty: false, has_program: false, program: project_empty_program(), program_last_update: 0 }; }
        \\fn project_config_file_registry_from_config(config_path: ptr, config_path_len: int) -> ProjectConfigFileRegistry {
        \\    return ProjectConfigFileRegistry { config_count: 1, has_primary_config: true, primary_config_path: config_path, primary_config_path_len: config_path_len, has_config_file_name: false, config_file_for_file: "", config_file_for_file_len: 0, nearest_config_file_name: "", nearest_config_file_name_len: 0, has_ancestor_config_file_name: false, ancestor_higher_than_config: "", ancestor_higher_than_config_len: 0, ancestor_config_file_name: "", ancestor_config_file_name_len: 0, custom_config_file_name: "", custom_config_file_name_len: 0 };
        \\}
        \\fn project_file_change_summary_empty() -> ProjectFileChangeSummary { return ProjectFileChangeSummary { opened: "", opened_len: 0, reopened: "", reopened_len: 0, closed_count: 0, changed_count: 0, created_count: 0, deleted_count: 0, includes_watch_change_outside_node_modules: false, invalidate_all: false }; }
        \\fn project_file_change_summary_change(summary: ProjectFileChangeSummary) -> ProjectFileChangeSummary { return ProjectFileChangeSummary { opened: summary.opened, opened_len: summary.opened_len, reopened: summary.reopened, reopened_len: summary.reopened_len, closed_count: summary.closed_count, changed_count: summary.changed_count + 1, created_count: summary.created_count, deleted_count: summary.deleted_count, includes_watch_change_outside_node_modules: summary.includes_watch_change_outside_node_modules, invalidate_all: summary.invalidate_all }; }
        \\fn project_performance_telemetry_empty() -> ProjectPerformanceTelemetrySummary { return ProjectPerformanceTelemetrySummary { sent: false, open_file_count: 0, project_count: 0, config_count: 0, cached_disk_file_count: 0 }; }
        \\fn project_info_telemetry_empty() -> ProjectInfoTelemetrySummary { return ProjectInfoTelemetrySummary { sent: false, project_type: 0, config_file_name: 0, ts_file_count: 0, ts_file_size: 0, tsx_file_count: 0, tsx_file_size: 0, js_file_count: 0, js_file_size: 0, jsx_file_count: 0, jsx_file_size: 0, dts_file_count: 0, dts_file_size: 0 }; }
        \\fn project_snapshot_from_single_file(session: SessionState, config_file_path: ptr, config_file_path_len: int, opts: ProgramOptions, file_name: ptr, file_name_len: int, text: ptr, text_len: int) -> ProjectSnapshot { return missing_snapshot_surface(); }
        \\fn project_session_from_snapshot(state: SessionState, snapshot: ProjectSnapshot) -> ProjectSession { return missing_session_surface(); }
        \\fn project_session_schedule_snapshot_update(session: ProjectSession, reason: int) -> ProjectSession { return missing_schedule_surface(); }
        \\fn project_session_did_change_file(session: ProjectSession, uri: ptr, uri_len: int) -> ProjectSession { return missing_change_surface(); }
        \\fn project_session_api_open_project(session: ProjectSession, config_path: ptr, config_path_len: int, api_file_changes: ProjectFileChangeSummary) -> ProjectSessionAPIOpenProjectResult { return missing_api_open_surface(); }
        \\fn project_collection_has_api_opened_project(collection: ProjectCollection, project_path: ptr, project_path_len: int) -> bool { return collection.has_api_opened_project; }
        \\
        \\@test "api open result folds to literal"() {
        \\    let text = "let configured = 1;";
        \\    let state = session_parse_file(empty_session(), text, 19);
        \\    let opts = program_options_with_project("/repo", 5, "proj", 4, 1, default_compiler_options());
        \\    let snapshot = project_snapshot_from_single_file(state, "/repo/tsconfig.json", 19, opts, "/repo/a.ts", 10, text, 19);
        \\    let session = project_session_from_snapshot(state, snapshot);
        \\    let scheduled = project_session_schedule_snapshot_update(session, 2);
        \\    let pending = project_session_did_change_file(scheduled, "/repo/a.ts", 10);
        \\    let opened = project_session_api_open_project(pending, "/repo/tsconfig.json", 19, project_file_change_summary_empty());
        \\    let keep_program = project_empty_program();
        \\    if keep_program.state.file_count != 0 { panic(24063); };
        \\    if opened.found != true { panic(24056); };
        \\    if opened.caller_ref != true { panic(24057); };
        \\    if opened.session.has_scheduled_snapshot_update { panic(24058); };
        \\    if opened.session.pending_file_change_count != 0 { panic(24059); };
        \\    if opened.snapshot.update_reason != 11 { panic(24060); };
        \\    if project_collection_has_api_opened_project(opened.snapshot.collection, "/repo/tsconfig.json", 19) != true { panic(24061); };
        \\    if opened.project.program_last_update != opened.snapshot.snapshot_id { panic(24062); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "api_open_literal.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "api_open_literal.sla",
        ".sla-cache/sab/api_open_literal.sab",
        stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    for (module.function_sigs) |fsig| {
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "parse_tokens") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "session_parse_file") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "program_new_single_file") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "project_snapshot_from_single_file") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "project_session_from_snapshot") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "project_session_schedule_snapshot_update") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "project_session_did_change_file") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "project_session_api_open_project") == null);
    }
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab test codegen omits unreachable trait impls after type checking" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\trait UnusedTrait {
        \\    fn value(&self) -> i32;
        \\}
        \\
        \\struct UnusedType {
        \\    value: i32,
        \\}
        \\
        \\impl UnusedTrait for UnusedType {
        \\    fn value(&self) -> i32 {
        \\        return self.value;
        \\    }
        \\}
        \\
        \\@test "trait impl output pruning"() {
        \\    let item = UnusedType { value: 7 };
        \\    if item.value != 7 { panic(24007); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "trait_impl_output.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "trait_impl_output.sla",
        ".sla-cache/sab/trait_impl_output.sab",
        stderr_fw.writer(),
        .{ .prune_for_test_codegen = true },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    for (module.function_sigs) |fsig| {
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "UnusedTrait") == null);
        try std.testing.expect(std.mem.indexOf(u8, fsig.name, "UnusedType_value") == null);
    }
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test empty filter skips sab compilation" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\fn helper() -> i32 {
        \\    return 1;
        \\};
        \\
        \\@test "kept only by another filter"() {
        \\    missing_symbol();
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "empty_filter.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{
        "sa",
        "sla",
        "test",
        "empty_filter.sla",
        "--test-backend",
        "sab",
        "--filter",
        "definitely no such test",
    };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try stderr_fw.writer().flush();
    if (code != @as(?u8, 0)) std.debug.print("{s}", .{stderr_buf.items});
    try std.testing.expectEqual(@as(?u8, 0), code);
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "0 passed; 0 failed; 0 skipped"));
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);

    const sab_path = try managedSabTestPath(std.testing.allocator, "empty_filter.sla", &.{ "--filter", "definitely no such test" });
    defer std.testing.allocator.free(sab_path);
    try std.testing.expectError(error.FileNotFound, tdir.access(sab_path, .{}));
}

// Single-field struct element field-store segfault (task 170, Muse DM
// 47740): a field store through an array/slice element of a
// single-field struct segfaulted the built binary (signal 11) because
// the array branch of the field-assign arm loaded the element slot
// word as a record pointer, while an inline-POD element lives in its
// slot as the packed record image. The four store cases below failed
// with signal 11 at the c6e85c54 baseline; the three controls passed.
// The SA text backend is pinned explicitly: it is the production path
// where the defect lived. The child `sa test` resolves via SA_EXE /
// PATH like any host-side run; see host_paths.resolveSaExecutable.
test "sla test single-field struct element field store" {
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{
        "sa",
        "sla",
        "test",
        "tests/test_singlefield_elem_field_store.sla",
        "--test-backend",
        "sa",
    };
    // NOTE: the per-test [PASS] lines and the "7 passed" summary are
    // written by the spawned `sa test` child straight to the host
    // stdout, not through the writers below, so there is no captured
    // summary string to assert on. rc 0 alone is the verdict: it means
    // all 7 @test blocks passed (at the c6e85c54 baseline the four
    // store blocks died with signal 11 and the command returned 1).
    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try stderr_fw.writer().flush();
    if (code != @as(?u8, 0)) std.debug.print("{s}", .{stderr_buf.items});
    try std.testing.expectEqual(@as(?u8, 0), code);
}

test "sla sab backend lowers plain structs directly" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const struct_source =
        \\struct SabPair {
        \\    x: i32,
        \\    y: i32,
        \\}
        \\
        \\fn make_pair(x: i32, y: i32) -> SabPair {
        \\    return SabPair { x: x, y: y };
        \\};
        \\
        \\fn sum_pair(pair: SabPair) -> i32 {
        \\    return pair.x + pair.y;
        \\};
        \\
        \\@test "sab struct fallback"() {
        \\    let pair = make_pair(2, 3);
        \\    let got = sum_pair(pair);
        \\    if got != 5 { panic(25005); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "struct_sab.sla", .data = struct_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "struct_sab.sla",
        ".sla-cache/sab/struct_sab.sab",
        stderr_fw.writer(),
        .{ .test_filter = "sab struct fallback" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    try std.testing.expectError(error.FileNotFound, tdir.access("struct_sab.test.sa", .{}));
    try std.testing.expect(std.mem.startsWith(u8, sab_bytes, sci_bridge.sab.magic));

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);
    var test_count: usize = 0;
    var saw_alloc = false;
    var saw_store = false;
    var saw_load = false;
    for (module.function_sigs) |fsig| {
        if (fsig.kind == .test_func) test_count += 1;
    }
    for (module.instructions) |item| {
        if (item.kind == .alloc) saw_alloc = true;
        if (item.kind == .store) saw_store = true;
        if (item.kind == .load) saw_load = true;
    }
    try std.testing.expectEqual(@as(usize, 1), test_count);
    try std.testing.expect(saw_alloc);
    try std.testing.expect(saw_store);
    try std.testing.expect(saw_load);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers function pointers directly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_fn_ptr_value.sla",
        ".sla-cache/sab/fn_ptr_value.sab",
        stderr_fw.writer(),
        .{ .test_filter = "function pointer can be passed as argument" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var test_count: usize = 0;
    var saw_fnptr_vtable = false;
    var saw_borrow = false;
    var saw_call_indirect = false;
    for (module.function_sigs) |fsig| {
        if (fsig.kind == .test_func) test_count += 1;
    }
    for (module.const_decls) |decl| {
        if (std.mem.eql(u8, decl.name, "SLA_FNPTR_VT_fn_ptr_inc") and decl.value == .vtable) {
            saw_fnptr_vtable = true;
        }
    }
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .borrow) saw_borrow = true;
        if (item.kind == .call_indirect) saw_call_indirect = true;
    }
    try std.testing.expectEqual(@as(usize, 1), test_count);
    try std.testing.expect(saw_fnptr_vtable);
    try std.testing.expect(saw_borrow);
    try std.testing.expect(saw_call_indirect);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab fn value materializes callable address for extern ptr param" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_fn_ptr_extern.sla",
        ".sla-cache/sab/fn_ptr_extern.sab",
        stderr_fw.writer(),
        .{ .test_filter = "fn name passed directly to extern ptr param" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    // The fn value's bits are the SLA_FNPTR_VT_fp_ext_worker_a address;
    // the extern argument must be the callable address loaded out of
    // vtable slot 0, detached from the vtable's interior-pointer state
    // by a ptr bitcast before the call. Before the fix the vtable bits
    // were passed directly (no slot-0 load, no bitcast).
    var saw_fnptr_vtable = false;
    var saw_load = false;
    var saw_ptr_bitcast = false;
    var saw_call = false;
    for (module.const_decls) |decl| {
        if (std.mem.eql(u8, decl.name, "SLA_FNPTR_VT_fp_ext_worker_a") and decl.value == .vtable) {
            saw_fnptr_vtable = true;
        }
    }
    for (module.instructions) |item| {
        if (item.kind == .load) saw_load = true;
        if (item.kind == .op and item.op_kind == .bitcast) saw_ptr_bitcast = true;
        if (item.kind == .call) saw_call = true;
    }
    try std.testing.expect(saw_fnptr_vtable);
    try std.testing.expect(saw_load);
    try std.testing.expect(saw_ptr_bitcast);
    try std.testing.expect(saw_call);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla text fn value materializes callable address for extern ptr param" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_text = (try compileSlaToSaString(
        arena.allocator(),
        "tests/test_unit_fn_ptr_extern.sla",
        null,
        stderr_fw.writer(),
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    // Slot-0 load of the vtable, and the extern call carrying the SA
    // raw-capability (`*`) prefix the `*entry` contract requires.
    try std.testing.expect(std.mem.indexOf(u8, sa_text, "+0 as ptr") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_text, "call @pthread_spawn_detached(*") != null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla checker rejects closure literal for extern ptr param" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const contract_source =
        \\@extern spawn_like(*entry: ptr, *arg: ptr) -> i32
    ;
    const source =
        \\@import "spawn_like.sai"
        \\
        \\fn spawn_it() -> i32 {
        \\    let dummy: u64 = 0;
        \\    return spawn_like(|a: ptr| a, &dummy);
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "spawn_like.sai", .data = contract_source });
    try tdir.writeFile(.{ .sub_path = "closure_extern.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    // A closure has no callable trampoline address: the checker must
    // reject it explicitly instead of letting a wrong value through.
    const sa_text = try compileSlaToSaString(
        arena.allocator(),
        "closure_extern.sla",
        null,
        stderr_fw.writer(),
    );
    try std.testing.expect(sa_text == null);
    try stderr_fw.writer().flush();
    try std.testing.expect(std.mem.indexOf(u8, stderr_buf.items, "no callable trampoline address") != null);
}

test "sla B3 let-bound closure passed to thread::spawn lowers a helper" {
    // (lxxiv) DEF-SLA-CODEGEN-LET-CLOSURE-SPAWN: a let-bound closure
    // passed to thread::spawn failed codegen with error.CodegenError
    // because plan-time helper collection only recognised inline
    // closure literals. This is a codegen-level regression test: it
    // compiles the corpus file to SA text and asserts the spawn helpers
    // and worker functions were emitted. (The corpus @test fns cannot
    // run under `sa sla test` yet: (lxxv) — let-bound closure lowering
    // emits `f = ^tmp_N`, which the assembler rejects.)
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_text = (try compileSlaToSaString(
        arena.allocator(),
        "tests/test_unit_b3_let_closure_spawn.sla",
        null,
        stderr_fw.writer(),
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("B3 compile failed: {s}\n", .{stderr_buf.items});
        return error.TestExpectedEqual;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_text, "sla_thread_spawn_") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_text, "sla_thread_worker_") != null);
}

test "sla LXXVI top-level const min-int expression folds for codegen" {
    // (lxxvi) DEF-SLA-CODEGEN-CONST-MIN-INT: a top-level const whose
    // value is a binary expression with a binary sub-tree operand --
    // `-9223372036854775807 - 1` (i64::MIN), whose left operand is the
    // parser's `(0 - MAX)` unary-minus lowering -- failed codegen with
    // a bare error.CodegenError, because the top-level binary fold only
    // resolved literal/identifier operands and never recursed. This is
    // a codegen-level regression test: it compiles the corpus file to
    // SA text and asserts the folded i64::MIN literal reaches the use
    // sites (the corpus @test also runs under `sa sla test`).
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_text = (try compileSlaToSaString(
        arena.allocator(),
        "tests/test_unit_toplevel_const_min_int.sla",
        null,
        stderr_fw.writer(),
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("LXXVI compile failed: {s}\n", .{stderr_buf.items});
        return error.TestExpectedEqual;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_text, "-9223372036854775808") != null);
}

test "sla LXXVIII A-1 struct-literal clones vec reused by two direct calls" {
    // (lxxviii) A-1: a struct literal whose two fields each call a function
    // with the same by-value Vec. The liveness gate must see the second
    // field when the first is generated, so the first call takes a clone
    // (VEC_CLONE) and the original stays live for the second call.
    // Without the clone the verifier traps UseAfterMove 1009 on the
    // second call. This is a codegen-level regression test: it compiles
    // the corpus file to SA text and asserts the clone is emitted.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_text = (try compileSlaToSaString(
        arena.allocator(),
        "tests/test_unit_a1_structlit_vec_reuse.sla",
        null,
        stderr_fw.writer(),
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("LXXVIII structlit compile failed: {s}\n", .{stderr_buf.items});
        return error.TestExpectedEqual;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_text, "VEC_CLONE") != null);
}

test "sla LXXVIII A-1 if-condition clones vec reused in branches" {
    // (lxxviii) A-1 form 2: an if-condition calls a predicate with a
    // by-value Vec and both branches return the same Vec. The liveness
    // gate must see the branch bodies when the condition is generated,
    // so the condition call takes a clone (VEC_CLONE) and the original
    // stays live for the branch return. Without the clone the verifier
    // traps UseAfterMove 1009 on the return. Same shape as the struct
    // literal test, asserted on the emitted SA text.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_text = (try compileSlaToSaString(
        arena.allocator(),
        "tests/test_unit_a1_ifcond_vec_reuse.sla",
        null,
        stderr_fw.writer(),
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("LXXVIII ifcond compile failed: {s}\n", .{stderr_buf.items});
        return error.TestExpectedEqual;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_text, "VEC_CLONE") != null);
}

test "sla B3 spawn of a non-closure argument stays a TypeMismatch" {
    try expectSlaCheckNamedDiagnostic("tests/test_error_b3_spawn_int_arg.sla", "TypeMismatch");
}

test "sla B3 spawn of an opaque fn-pointer stays a TypeMismatch" {
    try expectSlaCheckNamedDiagnostic("tests/test_error_b3_spawn_fn_ptr_arg.sla", "TypeMismatch");
}

test "sla sab backend lowers escaped thread closure function pointer callee directly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_fn_ptr_value.sla",
        ".sla-cache/sab/fn_ptr_thread_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "thread closure captures function pointer callee" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_thread_vtable = false;
    var saw_spawn_wrapper = false;
    var saw_worker = false;
    var saw_raw_cast = false;
    var saw_assume_safe = false;
    var saw_call_indirect = false;
    for (module.const_decls) |decl| {
        if (std.mem.startsWith(u8, decl.name, "SLA_THREAD_VT_") and decl.value == .vtable) saw_thread_vtable = true;
    }
    for (module.function_sigs) |fsig| {
        if (std.mem.startsWith(u8, fsig.name, "sla_thread_spawn_") and fsig.is_ffi_wrapper) saw_spawn_wrapper = true;
        if (std.mem.startsWith(u8, fsig.name, "sla_thread_worker_")) saw_worker = true;
    }
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .raw_cast) saw_raw_cast = true;
        if (item.kind == .assume_safe) saw_assume_safe = true;
        if (item.kind == .call_indirect) saw_call_indirect = true;
    }
    try std.testing.expect(saw_thread_vtable);
    try std.testing.expect(saw_spawn_wrapper);
    try std.testing.expect(saw_worker);
    try std.testing.expect(saw_raw_cast);
    try std.testing.expect(saw_assume_safe);
    try std.testing.expect(saw_call_indirect);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab escaped loop closure loads stack slot scalar capture" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_fn_ptr_value.sla",
        ".sla-cache/sab/fn_ptr_thread_loop_capture_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "loop thread closures capture bool function pointer callee" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);
    var start: ?usize = null;
    var end = module.instructions.len;
    for (module.function_sigs, 0..) |fsig, idx| {
        if (!std.mem.eql(u8, fsig.name, "sla__fn_ptr_thread_bool_loop_pair")) continue;
        start = fsig.entry_inst_idx;
        if (idx + 1 < module.function_sigs.len) end = module.function_sigs[idx + 1].entry_inst_idx;
        break;
    }

    var stack_regs = std.AutoHashMap(u32, void).init(std.testing.allocator);
    defer stack_regs.deinit();
    var saw_capture_store = false;
    for (module.instructions[start orelse return error.TestUnexpectedResult .. end]) |item| {
        if (item.kind == .stack_alloc and item.operands[0] == .reg) try stack_regs.put(item.operands[0].reg, {});
        if (item.kind != .store or item.operands[1] != .imm_u64 or item.operands[1].imm_u64 != 24 or item.operands[2] != .reg) continue;
        saw_capture_store = true;
        try std.testing.expect(!stack_regs.contains(item.operands[2].reg));
    }
    try std.testing.expect(saw_capture_store);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers paired escaped thread function pointer callees directly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_fn_ptr_thread_pair_direct.sla",
        ".sla-cache/sab/fn_ptr_thread_pair_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "thread closures capture function pointer pair" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var worker_count: usize = 0;
    var indirect_count: usize = 0;
    for (module.function_sigs) |fsig| {
        if (std.mem.startsWith(u8, fsig.name, "sla_thread_worker_")) worker_count += 1;
    }
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .call_indirect) indirect_count += 1;
    }
    try std.testing.expectEqual(@as(usize, 2), worker_count);
    try std.testing.expect(indirect_count >= 2);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers multi-argument calls directly" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\fn add3(a: i32, b: i32, c: i32) -> i32 {
        \\    return a + b + c;
        \\};
        \\
        \\@test "direct sab add3"() {
        \\    let got = add3(2, 3, 4);
        \\    if got != 9 { panic(27009); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "add3.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "add3.sla",
        ".sla-cache/sab/add3.sab",
        stderr_fw.writer(),
        .{ .test_filter = "direct sab add3" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_three_arg_call = false;
    for (module.instructions) |item| {
        if (item.kind == .call and item.operands[1] == .text and std.mem.indexOf(u8, item.operands[1].text, ", tmp_") != null) {
            if (std.mem.count(u8, item.operands[1].text, ",") == 2) saw_three_arg_call = true;
        }
    }
    try std.testing.expect(saw_three_arg_call);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers imported std surface metadata directly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_fn_ptr_value.sla",
        ".sla-cache/sab/fn_ptr_vec_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "function pointer survives vec push through function" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_vec_push = false;
    var saw_vec_new = false;
    // F-perf-2 designed semantics: the owned Vec local in this corpus is
    // deep-released via @sa_vec_free at scope exit, so sa_vec_free is an
    // expected (related) symbol here, not an unrelated dependency.
    var saw_vec_free = false;
    var saw_call_indirect = false;
    for (module.function_sigs) |fsig| {
        if (std.mem.eql(u8, fsig.name, "sa_vec_push")) saw_vec_push = true;
        if (std.mem.eql(u8, fsig.name, "sa_vec_new")) saw_vec_new = true;
        if (std.mem.eql(u8, fsig.name, "sa_vec_free")) saw_vec_free = true;
    }
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .call_indirect) saw_call_indirect = true;
    }
    try std.testing.expect(saw_vec_push);
    try std.testing.expect(saw_vec_new);
    try std.testing.expect(saw_vec_free);
    try std.testing.expect(saw_call_indirect);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers std surface function metadata directly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_vec_len_direct.sla",
        ".sla-cache/sab/vec_len_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "direct vec len metadata" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_vec_len = false;
    for (module.function_sigs) |fsig| {
        if (std.mem.eql(u8, fsig.name, "sa_vec_len")) saw_vec_len = true;
    }
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
    }
    const disasm = try sci_bridge.disasmSabAlloc(arena.allocator(), sab_bytes);
    const test_start = std.mem.indexOf(u8, disasm, "test_decl $\"direct vec len metadata\"") orelse return error.TestUnexpectedResult;
    const test_body = disasm[test_start..];
    try std.testing.expect(saw_vec_len);
    try std.testing.expect(std.mem.indexOf(u8, test_body, "    load ") != null);
    try std.testing.expect(std.mem.indexOf(u8, test_body, "@sa_vec_len") == null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers typed vec index directly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_vec_index_direct.sla",
        ".sla-cache/sab/vec_index_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "direct vec i32 index uses element width" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_i32_load = false;
    var saw_i32_storage_stride = false;
    var saw_raw_i32_width_stride = false;
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .load and item.operands[3] == .ty and item.operands[3].ty == @intFromEnum(sci_bridge.sab.signature.PrimType.i32)) {
            saw_i32_load = true;
        }
        if (item.kind == .op and item.op_kind == .mul and item.operands[2] == .imm_i64) {
            if (item.operands[2].imm_i64 == 8) saw_i32_storage_stride = true;
            if (item.operands[2].imm_i64 == 4) saw_raw_i32_width_stride = true;
        }
    }
    try std.testing.expect(saw_i32_load);
    try std.testing.expect(saw_i32_storage_stride);
    try std.testing.expect(!saw_raw_i32_width_stride);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers fallible std surface metadata directly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_vec_remove_direct.sla",
        ".sla-cache/sab/vec_remove_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "direct vec remove metadata" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_vec_try_remove = false;
    var saw_remove_call = false;
    var saw_fallible_branch = false;
    var saw_panic_86 = false;
    for (module.function_sigs) |fsig| {
        if (std.mem.eql(u8, fsig.name, "sa_vec_try_remove")) saw_vec_try_remove = true;
    }
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .call and item.operands[1] == .text and std.mem.indexOf(u8, item.operands[1].text, "@sa_vec_try_remove") != null) {
            saw_remove_call = true;
        }
        if (item.kind == .br) saw_fallible_branch = true;
        if (item.kind == .panic and item.operands[0] == .text and std.mem.eql(u8, item.operands[0].text, "86")) {
            saw_panic_86 = true;
        }
    }
    try std.testing.expect(saw_vec_try_remove);
    try std.testing.expect(saw_remove_call);
    try std.testing.expect(saw_fallible_branch);
    try std.testing.expect(saw_panic_86);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers option std surface metadata directly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_option_direct.sla",
        ".sla-cache/sab/option_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "direct option constructors and query methods" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_alloc = false;
    var saw_store = false;
    var saw_load = false;
    var saw_unwrap_panic_const = false;
    var saw_panic_msg = false;
    for (module.const_decls) |decl| {
        if (std.mem.eql(u8, decl.name, "OPTION_UNWRAP_PANIC")) saw_unwrap_panic_const = true;
    }
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .alloc) saw_alloc = true;
        if (item.kind == .store) saw_store = true;
        if (item.kind == .load) saw_load = true;
        if (item.kind == .panic_msg) saw_panic_msg = true;
    }
    try std.testing.expect(saw_alloc);
    try std.testing.expect(saw_store);
    try std.testing.expect(saw_load);
    try std.testing.expect(saw_unwrap_panic_const);
    try std.testing.expect(saw_panic_msg);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers result std surface metadata directly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_result_direct.sla",
        ".sla-cache/sab/result_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "direct result constructors and query methods" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_alloc = false;
    var saw_store = false;
    var saw_load = false;
    var saw_unwrap_panic_const = false;
    for (module.const_decls) |decl| {
        if (std.mem.eql(u8, decl.name, "RESULT_UNWRAP_PANIC")) saw_unwrap_panic_const = true;
    }
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .alloc) saw_alloc = true;
        if (item.kind == .store) saw_store = true;
        if (item.kind == .load) saw_load = true;
    }
    try std.testing.expect(saw_alloc);
    try std.testing.expect(saw_store);
    try std.testing.expect(saw_load);
    try std.testing.expect(saw_unwrap_panic_const);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers closure calls directly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_closures.sla",
        ".sla-cache/sab/closures_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "closure supports multiple params" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_closure_func = false;
    for (module.function_sigs) |fsig| {
        if (std.mem.eql(u8, fsig.name, "sla__closure_two_args")) saw_closure_func = true;
    }
    for (module.instructions) |item| try std.testing.expectEqualStrings("", item.raw_text);
    try std.testing.expect(saw_closure_func);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers var scalar slots directly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_var_phase1.sla",
        ".sla-cache/sab/var_phase1_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "var initialized before loop remains readable" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_stack_alloc = false;
    var saw_loop_jump = false;
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .stack_alloc) saw_stack_alloc = true;
        if (item.kind == .jmp) saw_loop_jump = true;
    }
    try std.testing.expect(saw_stack_alloc);
    try std.testing.expect(saw_loop_jump);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend treats ptr stack slot temps as non owning" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_ptr_byte_add_read_type_sa.sla",
        ".sla-cache/sab/ptr_byte_add_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "direct sab ptr byte add stack slot temps are non owning" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var ptr_add_results = std.AutoHashMap(u32, void).init(std.testing.allocator);
    defer ptr_add_results.deinit();
    var ptr_stack_slot_sources = std.AutoHashMap(u32, void).init(std.testing.allocator);
    defer ptr_stack_slot_sources.deinit();

    const function_idx = for (module.function_sigs, 0..) |fsig, idx| {
        if (std.mem.eql(u8, fsig.name, "sla__ptr_byte_add_compare_loop")) break idx;
    } else return error.TestUnexpectedResult;
    const function_start: usize = @intCast(module.function_sigs[function_idx].entry_inst_idx);
    const function_end: usize = if (function_idx + 1 < module.function_sigs.len)
        @intCast(module.function_sigs[function_idx + 1].entry_inst_idx)
    else
        module.instructions.len;

    for (module.instructions[function_start..function_end]) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .ptr_add and item.operands[0] == .reg) {
            try ptr_add_results.put(item.operands[0].reg, {});
            continue;
        }
        if (item.kind == .store and
            item.operands[2] == .reg and
            item.operands[3] == .ty and
            item.operands[3].ty == @intFromEnum(sci_bridge.sab.signature.PrimType.ptr) and
            ptr_add_results.contains(item.operands[2].reg))
        {
            try ptr_stack_slot_sources.put(item.operands[2].reg, {});
            continue;
        }
        if (item.kind == .release and item.operands[0] == .reg) {
            try std.testing.expect(!ptr_stack_slot_sources.contains(item.operands[0].reg));
        }
    }

    try std.testing.expect(ptr_stack_slot_sources.count() >= 2);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend imported ptr add macro output does not redefine input param" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_ptr_add_macro_output_direct.sla",
        ".sla-cache/sab/ptr_add_macro_output_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "direct sab ptr add macro writes local output without redefining input param" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    const function_idx = for (module.function_sigs, 0..) |fsig, idx| {
        if (std.mem.eql(u8, fsig.name, "sla__source_map_base_name")) break idx;
    } else return error.TestUnexpectedResult;
    const function_start: usize = @intCast(module.function_sigs[function_idx].entry_inst_idx);
    const function_end: usize = if (function_idx + 1 < module.function_sigs.len)
        @intCast(module.function_sigs[function_idx + 1].entry_inst_idx)
    else
        module.instructions.len;

    const source_param_id = for (module.symbols, 0..) |name, idx| {
        if (std.mem.eql(u8, name, "sla__source_map_base_name__param_0_source")) break @as(u32, @intCast(idx));
    } else return error.TestUnexpectedResult;
    var saw_ptr_add = false;
    for (module.instructions[function_start..function_end]) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind != .ptr_add) continue;
        if (item.operands[1] != .reg or item.operands[1].reg != source_param_id) continue;
        saw_ptr_add = true;
        try std.testing.expect(item.operands[0] == .reg);
        try std.testing.expect(item.operands[0].reg != source_param_id);
    }
    try std.testing.expect(saw_ptr_add);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend stores imported scalar macro outputs into stack slots" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_checked_add_macro_output_direct.sla",
        ".sla-cache/sab/checked_add_macro_output_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "direct sab checked add macro writes scalar slot outputs" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    const function_idx = for (module.function_sigs, 0..) |fsig, idx| {
        if (std.mem.eql(u8, fsig.name, "sla__checked_add_slot")) break idx;
    } else return error.TestUnexpectedResult;
    const function_start: usize = @intCast(module.function_sigs[function_idx].entry_inst_idx);
    const function_end: usize = if (function_idx + 1 < module.function_sigs.len)
        @intCast(module.function_sigs[function_idx + 1].entry_inst_idx)
    else
        module.instructions.len;

    var stack_slots = std.AutoHashMap(u32, void).init(std.testing.allocator);
    defer stack_slots.deinit();
    var saw_slot_store = false;
    for (module.instructions[function_start..function_end]) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .stack_alloc and item.operands[0] == .reg) {
            try stack_slots.put(item.operands[0].reg, {});
            continue;
        }
        if (item.kind == .op and item.operands[0] == .reg) {
            try std.testing.expect(!stack_slots.contains(item.operands[0].reg));
            continue;
        }
        if (item.kind == .store and item.operands[0] == .reg and stack_slots.contains(item.operands[0].reg)) {
            saw_slot_store = true;
        }
    }

    try std.testing.expect(saw_slot_store);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers tuple literals and destructuring directly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_tuples.sla",
        ".sla-cache/sab/tuples_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "tuple destructuring" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    var saw_alloc = false;
    var saw_load = false;
    var saw_store = false;
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .alloc) saw_alloc = true;
        if (item.kind == .load) saw_load = true;
        if (item.kind == .store) saw_store = true;
    }
    try std.testing.expect(saw_alloc);
    try std.testing.expect(saw_load);
    try std.testing.expect(saw_store);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers scalar if expressions directly" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\fn pick(cond: bool) -> i32 {
        \\    return if cond { 3 } else { 4 };
        \\};
        \\
        \\@test "if value"() {
        \\    if pick(true) != 3 { panic(30101); };
        \\    if pick(false) != 4 { panic(30102); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "if_value.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "if_value.sla",
        ".sla-cache/sab/if_value.sab",
        stderr_fw.writer(),
        .{ .test_filter = "if value" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);
    for (module.instructions) |item| try std.testing.expectEqualStrings("", item.raw_text);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers typed if bindings and var assignments directly" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\fn typed_pick(cond: bool) -> i32 {
        \\    let value: i32 = if cond { 1 } else { 2 };
        \\    return value;
        \\};
        \\
        \\fn var_pick(cond: bool) -> i32 {
        \\    var x: i32;
        \\    x = if cond { 8 } else { 9 };
        \\    return x;
        \\};
        \\
        \\fn bool_pick(cond: bool) -> bool {
        \\    return if cond { true } else { false };
        \\};
        \\
        \\fn float_pick(cond: bool) -> f64 {
        \\    return if cond { 1.5 } else { 2.5 };
        \\};
        \\
        \\@test "if binding variants"() {
        \\    if typed_pick(true) != 1 { panic(30301); };
        \\    if typed_pick(false) != 2 { panic(30302); };
        \\    if var_pick(true) != 8 { panic(30303); };
        \\    if var_pick(false) != 9 { panic(30304); };
        \\    if bool_pick(true) != true { panic(30305); };
        \\    if bool_pick(false) { panic(30306); };
        \\    if float_pick(true) != 1.5 { panic(30307); };
        \\    if float_pick(false) != 2.5 { panic(30308); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "if_binding_variants.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "if_binding_variants.sla",
        ".sla-cache/sab/if_binding_variants.sab",
        stderr_fw.writer(),
        .{ .test_filter = "if binding variants" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);
    for (module.instructions) |item| try std.testing.expectEqualStrings("", item.raw_text);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers nested if assignments directly" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\fn nested(a: bool, b: bool) -> i32 {
        \\    var x: i32;
        \\    if a {
        \\        x = if b { 11 } else { 12 };
        \\    } else {
        \\        x = if b { 13 } else { 14 };
        \\    };
        \\    return x;
        \\};
        \\
        \\fn reassign_let(cond: bool) -> i32 {
        \\    let x: i32 = 0;
        \\    if cond {
        \\        x = 21;
        \\    } else {
        \\        x = 22;
        \\    };
        \\    return x;
        \\};
        \\
        \\@test "nested if assignments"() {
        \\    if nested(true, true) != 11 { panic(30401); };
        \\    if nested(true, false) != 12 { panic(30402); };
        \\    if nested(false, true) != 13 { panic(30403); };
        \\    if nested(false, false) != 14 { panic(30404); };
        \\    if reassign_let(true) != 21 { panic(30405); };
        \\    if reassign_let(false) != 22 { panic(30406); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "nested_if_assignments.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "nested_if_assignments.sla",
        ".sla-cache/sab/nested_if_assignments.sab",
        stderr_fw.writer(),
        .{ .test_filter = "nested if assignments" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);
    for (module.instructions) |item| try std.testing.expectEqualStrings("", item.raw_text);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers float arithmetic directly" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\@test "float add"() {
        \\    let sum = 1.5 + 2.25;
        \\    if sum != 3.75 { panic(30201); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "float_add.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "float_add.sla",
        ".sla-cache/sab/float_add.sab",
        stderr_fw.writer(),
        .{ .test_filter = "float add" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);
    var saw_fadd = false;
    var saw_fcmp = false;
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .op and item.op_kind == .fadd) saw_fadd = true;
        if (item.kind == .op and item.op_kind == .fcmp_ne) saw_fcmp = true;
    }
    try std.testing.expect(saw_fadd);
    try std.testing.expect(saw_fcmp);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers boolean logic directly" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\fn both(a: bool, b: bool) -> bool {
        \\    return a && b;
        \\};
        \\
        \\fn either(a: bool, b: bool) -> bool {
        \\    return a || b;
        \\};
        \\
        \\@test "boolean logic"() {
        \\    if both(true, true) != true { panic(30501); };
        \\    if both(true, false) { panic(30502); };
        \\    if either(false, true) != true { panic(30503); };
        \\    if either(false, false) { panic(30504); };
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "boolean_logic.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "boolean_logic.sla",
        ".sla-cache/sab/boolean_logic.sab",
        stderr_fw.writer(),
        .{ .test_filter = "boolean logic" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);
    var saw_and = false;
    var saw_or = false;
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .op and item.op_kind == .@"and") saw_and = true;
        if (item.kind == .op and item.op_kind == .@"or") saw_or = true;
    }
    try std.testing.expect(saw_and);
    try std.testing.expect(saw_or);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers numeric casts directly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_numeric_casts.sla",
        ".sla-cache/sab/numeric_casts_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "numeric casts direct" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);
    var saw_trunc = false;
    var saw_zext = false;
    var saw_sext = false;
    var saw_sitofp = false;
    var saw_fptosi = false;
    var saw_fptrunc = false;
    var saw_fpext = false;
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .op and item.operands[2] == .ty) {
            if (item.op_kind == .trunc) saw_trunc = true;
            if (item.op_kind == .zext) saw_zext = true;
            if (item.op_kind == .sext) saw_sext = true;
            if (item.op_kind == .sitofp) saw_sitofp = true;
            if (item.op_kind == .fptosi) saw_fptosi = true;
            if (item.op_kind == .fptrunc) saw_fptrunc = true;
            if (item.op_kind == .fpext) saw_fpext = true;
        }
    }
    try std.testing.expect(saw_trunc);
    try std.testing.expect(saw_zext);
    try std.testing.expect(saw_sext);
    try std.testing.expect(saw_sitofp);
    try std.testing.expect(saw_fptosi);
    try std.testing.expect(saw_fptrunc);
    try std.testing.expect(saw_fpext);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers borrow and deref directly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_borrow_direct.sla",
        ".sla-cache/sab/borrow_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "direct borrow deref" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);
    var saw_borrow = false;
    var saw_load = false;
    var saw_stack_alloc = false;
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .borrow) saw_borrow = true;
        if (item.kind == .load) saw_load = true;
        if (item.kind == .stack_alloc) saw_stack_alloc = true;
    }
    try std.testing.expect(saw_borrow);
    try std.testing.expect(saw_load);
    try std.testing.expect(saw_stack_alloc);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend loads pointer-backed field for standalone borrow" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_standalone_borrow_pointer_field.sla",
        ".sla-cache/sab/standalone_borrow_pointer_field.sab",
        stderr_fw.writer(),
        .{ .test_filter = "standalone borrow of pointer-backed field" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);
    var saw_borrow = false;
    var saw_load_before_borrow = false;
    for (module.instructions, 0..) |item, idx| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .borrow) {
            saw_borrow = true;
            // A standalone `&holder.values` over a pointer-backed Vec field must
            // materialize the stored buffer pointer (load) immediately before
            // borrowing it, matching the SA-text backend. Borrowing the field
            // slot address instead would hand the callee a different pointer.
            if (idx > 0 and module.instructions[idx - 1].kind == .load) saw_load_before_borrow = true;
        }
    }
    try std.testing.expect(saw_borrow);
    try std.testing.expect(saw_load_before_borrow);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sa-text loads pointer-backed field for standalone borrow" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "tests/test_unit_standalone_borrow_pointer_field.sla",
        "standalone_borrow_pointer_field.test.sa",
        stderr_fw.writer(),
        .{ .test_filter = "standalone borrow of pointer-backed field" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    try std.testing.expect(std.mem.indexOf(u8, sa_code, "standalone borrow of pointer-backed field") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "load ") != null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers array literals dynamic indexes and range for directly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_array_direct.sla",
        ".sla-cache/sab/array_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "direct array literal repeat dynamic index range for" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);
    var saw_alloc = false;
    var saw_store = false;
    var saw_load = false;
    var saw_ptr_add = false;
    var saw_stack_alloc = false;
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .alloc) saw_alloc = true;
        if (item.kind == .store) saw_store = true;
        if (item.kind == .load) saw_load = true;
        if (item.kind == .ptr_add) saw_ptr_add = true;
        if (item.kind == .stack_alloc) saw_stack_alloc = true;
    }
    try std.testing.expect(saw_alloc);
    try std.testing.expect(saw_store);
    try std.testing.expect(saw_load);
    try std.testing.expect(saw_ptr_add);
    try std.testing.expect(saw_stack_alloc);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab backend lowers move arguments through fresh temps" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_move_direct.sla",
        ".sla-cache/sab/move_direct.sab",
        stderr_fw.writer(),
        .{ .test_filter = "direct move struct argument" },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);
    var saw_fresh_move_call = false;
    var saw_direct_binding_move_call = false;
    for (module.instructions) |item| {
        try std.testing.expectEqualStrings("", item.raw_text);
        if (item.kind == .call and item.operands[1] == .text) {
            if (std.mem.indexOf(u8, item.operands[1].text, "^tmp_") != null) saw_fresh_move_call = true;
            if (std.mem.indexOf(u8, item.operands[1].text, "^item") != null) saw_direct_binding_move_call = true;
        }
    }
    try std.testing.expect(saw_fresh_move_call);
    try std.testing.expect(!saw_direct_binding_move_call);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab build emits direct SAB without SA source output" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const direct_source =
        \\fn add(a: i32, b: i32) -> i32 {
        \\    let c = a + b;
        \\    return c;
        \\};
        \\
        \\fn main() -> i32 {
        \\    let x = add(2, 3);
        \\    return x;
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "direct.sla", .data = direct_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "sab", "build", "direct.sla", "--out", "direct.sab" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try stderr_fw.writer().flush();
    if (code != @as(?u8, 0)) std.debug.print("{s}", .{stderr_buf.items});
    try std.testing.expectEqual(@as(?u8, 0), code);
    try tdir.access("direct.sab", .{});
    try std.testing.expectError(error.FileNotFound, tdir.access("direct.sa", .{}));

    const sab_bytes = try tdir.readFileAlloc(std.testing.allocator, "direct.sab", 1024 * 1024);
    defer std.testing.allocator.free(sab_bytes);
    try std.testing.expect(std.mem.startsWith(u8, sab_bytes, sci_bridge.sab.magic));
    try std.testing.expect(std.mem.indexOf(u8, sab_bytes, "tmp_0 = add") == null);
    try std.testing.expect(std.mem.indexOf(u8, sab_bytes, "return tmp_") == null);

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    try std.testing.expect(module.function_sigs.len >= 2);
    var saw_func_decl = false;
    var saw_add_op = false;
    var saw_call = false;
    var saw_return = false;
    for (module.instructions) |item| {
        switch (item.kind) {
            .func_decl => saw_func_decl = true,
            .op => {
                if (item.op_kind == .add) saw_add_op = true;
            },
            .call => saw_call = true,
            .return_ => saw_return = true,
            else => {},
        }
    }
    try std.testing.expect(saw_func_decl);
    try std.testing.expect(saw_add_op);
    try std.testing.expect(saw_call);
    try std.testing.expect(saw_return);
}

test "sla sab build defaults to managed sla cache" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const direct_source =
        \\fn main() -> i32 {
        \\    return 5;
        \\};
    ;
    try tdir.writeFile(.{ .sub_path = "direct.sla", .data = direct_source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "sab", "build", "direct.sla" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try stderr_fw.writer().flush();
    if (code != @as(?u8, 0)) std.debug.print("{s}", .{stderr_buf.items});
    try std.testing.expectEqual(@as(?u8, 0), code);
    try std.testing.expectError(error.FileNotFound, tdir.access("direct.sab", .{}));
    try std.testing.expectError(error.FileNotFound, tdir.access("direct.sa", .{}));

    const cached_path = try managedSabPath(std.testing.allocator, "direct.sla");
    defer std.testing.allocator.free(cached_path);
    try tdir.access(cached_path, .{});
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, ".sla-cache/sab/"));

    const sab_bytes = try tdir.readFileAlloc(std.testing.allocator, cached_path, 1024 * 1024);
    defer std.testing.allocator.free(sab_bytes);
    try std.testing.expect(std.mem.startsWith(u8, sab_bytes, sci_bridge.sab.magic));
}

fn writeWorkspaceFixture(dir: sio.Dir, default_member: []const u8, tool_source: []const u8) !void {
    try dir.makePath("members/app/src");
    try dir.makePath("members/tool/src");

    const root_manifest = if (std.mem.eql(u8, default_member, "tool"))
        \\workspace {
        \\  members ["members/app", "members/tool"]
        \\  default_member "tool"
        \\}
    else
        \\workspace {
        \\  members ["members/app", "members/tool"]
        \\  default_member "app"
        \\}
    ;
    try dir.writeFile(.{ .sub_path = "sa.mod", .data = root_manifest });
    try dir.writeFile(.{ .sub_path = "members/app/sa.mod", .data = "package \"app\"\n" });
    try dir.writeFile(.{ .sub_path = "members/tool/sa.mod", .data = "package \"tool\"\n" });
    try dir.writeFile(.{ .sub_path = "members/app/src/main.sla", .data = 
        \\fn main() -> i32 {
        \\    return 7;
        \\};
    });
    try dir.writeFile(.{ .sub_path = "members/tool/src/main.sla", .data = tool_source });
}

test "sla build resolves workspace default member when file omitted" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    try writeWorkspaceFixture(tdir, "app",
        \\fn main() -> i32 {
        \\    return 9;
        \\};
    );

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "build" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try std.testing.expectEqual(@as(?u8, 0), code);
    try tdir.access("members/app/src/main.sa", .{});
    try std.testing.expectError(error.FileNotFound, tdir.access("members/tool/src/main.sa", .{}));
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "members/app/src/main.sla"));
}

test "sla check prefers current member over workspace default" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    try writeWorkspaceFixture(tdir, "tool",
        \\fn broken( {
    );

    var member_dir = try tdir.openDir("members/app/src", .{});
    defer member_dir.close();
    try member_dir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "check" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try std.testing.expectEqual(@as(?u8, 0), code);
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "members/app/src/main.sla"));
}

test "sla build selects workspace package with -p when file omitted" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    try writeWorkspaceFixture(tdir, "app",
        \\fn main() -> i32 {
        \\    return 9;
        \\};
    );

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "build", "-p", "tool" };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try std.testing.expectEqual(@as(?u8, 0), code);
    try tdir.access("members/tool/src/main.sa", .{});
    try stdout_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stdout_buf.items, 1, "members/tool/src/main.sla"));
}

test "sla sab backend releases by-value scalar params of functions declared after main" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    // The SA-text emitter consumes by-value params through the type checker's
    // tail cleanups (`!v` right before `return`); the direct SAB emitter must
    // keep the same shape, otherwise the register stays `Active` at function
    // exit and the verifier's exit-leak scan traps MemoryLeak(1012) for any
    // parameter-taking function emitted last (i.e. declared after `@main`).
    const sa_code = (try compileSlaToSaString(
        arena.allocator(),
        "tests/test_unit_param_cleanup_after_main_direct.sla",
        "main.test.sa",
        stderr_fw.writer(),
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "\n    !v\n") != null);

    try stderr_fw.writer().flush();
    stderr_buf.clearRetainingCapacity();
    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_param_cleanup_after_main_direct.sla",
        ".sla-cache/sab/param_cleanup_after_main_direct.sab",
        stderr_fw.writer(),
        .{},
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    const addone_index = for (module.function_sigs, 0..) |fsig, idx| {
        if (std.mem.eql(u8, fsig.name, "sla__addone")) break idx;
    } else return error.TestUnexpectedResult;
    const addone_sig = module.function_sigs[addone_index];
    try std.testing.expect(addone_sig.param_ids.len >= 1);
    const body_end = if (addone_index + 1 < module.function_sigs.len)
        module.function_sigs[addone_index + 1].entry_inst_idx
    else
        module.instructions.len;

    var saw_param_release = false;
    for (module.instructions[addone_sig.entry_inst_idx..body_end]) |item| {
        if (item.kind == .release and item.operands[0] == .reg and item.operands[0].reg == addone_sig.param_ids[0]) {
            saw_param_release = true;
        }
    }
    try std.testing.expect(saw_param_release);

    // End-to-end ownership check: the whole module must pass the verifier's
    // exit-leak scan without a MemoryLeak(1012) trap.
    var verify_arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer verify_arena.deinit();
    const verified = try sci_bridge.verifier.verifyWithOptions(
        verify_arena.allocator(),
        module.instructions,
        module.const_decls,
        .{
            .predecoded_symbol_names = module.symbols,
            .predecoded_function_sigs = module.function_sigs,
        },
    );
    switch (verified) {
        .ok => {},
        .trap => |report| {
            std.debug.print("unexpected SAB verify trap: {s} register={s}\n", .{ report.message, report.register orelse "-" });
            return error.TestUnexpectedResult;
        },
    }
}

test "sla sab backend releases str_eq loaded string data-pointer temps" {
    // Explicit `: ptr` locals still materialize each `str_eq` argument
    // through an 8-byte CSTR view slot (temps must be released); inferred
    // `let s = "lit"` locals are Slices and lower without view slots (#3).
    // Both lowerings must verify cleanly.
    const Fixture = struct { path: []const u8, cache: []const u8, expect_view_temps: bool };
    const fixtures = [_]Fixture{
        .{ .path = "tests/test_unit_streq_stack_local_arg_direct.sla", .cache = ".sla-cache/sab/streq_stack_local_arg_direct.sab", .expect_view_temps = false },
        .{ .path = "tests/test_unit_streq_ptr_local_arg_direct.sla", .cache = ".sla-cache/sab/streq_ptr_local_arg_direct.sab", .expect_view_temps = true },
    };
    for (fixtures) |fixture| {
        try checkStrEqFixtureReleasesTemps(fixture.path, fixture.cache, fixture.expect_view_temps);
    }
}

fn checkStrEqFixtureReleasesTemps(path: []const u8, cache: []const u8, expect_view_temps: bool) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        path,
        cache,
        stderr_fw.writer(),
        .{},
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var module = try sci_bridge.sab.decodeModule(std.testing.allocator, sab_bytes);
    defer module.deinit(std.testing.allocator);

    const main_index = for (module.function_sigs, 0..) |fsig, idx| {
        if (std.mem.eql(u8, fsig.name, "main")) break idx;
    } else return error.TestUnexpectedResult;
    const main_sig = module.function_sigs[main_index];
    const body_end = if (main_index + 1 < module.function_sigs.len)
        module.function_sigs[main_index + 1].entry_inst_idx
    else
        module.instructions.len;

    // `str_eq(a, a)` on a stack-backed string local materializes each argument
    // through an 8-byte view/counter slot; every temp loaded out of those
    // slots is owned by the call sequence and must be released, otherwise it
    // leaks at function exit. (Loads may be u64 counters or pointers
    // depending on the lowering; what matters is full release coverage.)
    var view_slots = std.AutoHashMap(u32, void).init(std.testing.allocator);
    defer view_slots.deinit();
    var released_regs = std.AutoHashMap(u32, void).init(std.testing.allocator);
    defer released_regs.deinit();
    var loaded_ptr_temps = std.array_list.Managed(u32).init(std.testing.allocator);
    defer loaded_ptr_temps.deinit();

    for (module.instructions[main_sig.entry_inst_idx..body_end]) |item| {
        if (item.kind == .stack_alloc and item.operands[0] == .reg and item.operands[1] == .imm_u64 and item.operands[1].imm_u64 == 8) {
            try view_slots.put(item.operands[0].reg, {});
            continue;
        }
        if (item.kind == .load and item.operands[0] == .reg and item.operands[1] == .reg) {
            if (view_slots.contains(item.operands[1].reg)) try loaded_ptr_temps.append(item.operands[0].reg);
            continue;
        }
        if (item.kind == .release and item.operands[0] == .reg) {
            try released_regs.put(item.operands[0].reg, {});
        }
    }

    // One materialized data-pointer temp per `str_eq` argument (CSTR view
    // lowering for genuine `: ptr` locals). Inferred slice locals lower
    // without view slots; whatever temps exist must still be released.
    if (expect_view_temps) {
        try std.testing.expect(loaded_ptr_temps.items.len >= 2);
    }
    for (loaded_ptr_temps.items) |reg| {
        try std.testing.expect(released_regs.contains(reg));
    }

    var verify_arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer verify_arena.deinit();
    const verified = try sci_bridge.verifier.verifyWithOptions(
        verify_arena.allocator(),
        module.instructions,
        module.const_decls,
        .{
            .predecoded_symbol_names = module.symbols,
            .predecoded_function_sigs = module.function_sigs,
        },
    );
    switch (verified) {
        .ok => {},
        .trap => |report| {
            std.debug.print("unexpected SAB verify trap: {s} register={s}\n", .{ report.message, report.register orelse "-" });
            return error.TestUnexpectedResult;
        },
    }
}

test "sla sab backend lowers immediately-invoked closure literal" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_iife_direct.sla",
        ".sla-cache/sab/iife_direct.sab",
        stderr_fw.writer(),
        .{},
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(sab_bytes.len > 0);
}

test "sla sab backend lowers chain assignment" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_chain_assign.sla",
        ".sla-cache/sab/chain_assign.sab",
        stderr_fw.writer(),
        .{},
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(sab_bytes.len > 0);
}

test "sla sab backend lowers bare string println argument" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_println_bare_string.sla",
        ".sla-cache/sab/println_bare_string.sab",
        stderr_fw.writer(),
        .{},
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(sab_bytes.len > 0);
}

test "sla sab backend lowers map get copied unwrap chain" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_map_get_chain.sla",
        ".sla-cache/sab/map_get_chain.sab",
        stderr_fw.writer(),
        .{},
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(sab_bytes.len > 0);
}

test "sla sab backend lowers btree get len chain" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_btree_get_chain.sla",
        ".sla-cache/sab/btree_get_chain.sab",
        stderr_fw.writer(),
        .{},
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(sab_bytes.len > 0);
}

test "sla sab backend lowers map clear" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "tests/test_unit_map_clear.sla",
        ".sla-cache/sab/map_clear.sab",
        stderr_fw.writer(),
        .{},
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(sab_bytes.len > 0);
}

test "sla sa backend ptr byte add stmt output writes back to stack slot" {
    // C3 regression: a statement-form imported-macro output (PTR_BYTE_ADD)
    // bound to a stack-slot ptr local was lowered to a load temp and the
    // expansion's assignment to that temp was never stored back into the
    // slot, so the next PTR_WRITE_U8 stored through the stale NULL. The SA
    // text must contain a store of the expansion's output reg into dp+0.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "tests/test_unit_ptr_byte_add_write_slot.sla",
        "tests/test_unit_ptr_byte_add_write_slot.test.sa",
        stderr_fw.writer(),
        .{
            .test_filter = "ptr byte add stmt output",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var writebacks: usize = 0;
    var search_from: usize = 0;
    while (std.mem.indexOfPos(u8, sa_code, search_from, "EXPAND PTR_BYTE_ADD ")) |hit| {
        const reg_start = hit + "EXPAND PTR_BYTE_ADD ".len;
        const reg_end = std.mem.indexOfPos(u8, sa_code, reg_start, ",") orelse break;
        const reg = sa_code[reg_start..reg_end];
        const store_line = try std.fmt.allocPrint(arena.allocator(), "store dp+0, {s} as ptr", .{reg});
        if (std.mem.indexOf(u8, sa_code, store_line) != null) writebacks += 1;
        search_from = reg_end;
    }
    try std.testing.expect(writebacks >= 2);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sa backend imported macro assigned ptr output writes back to stack slot" {
    // Assigned-output regression (AG6 SS11.1): an imported macro whose
    // leading out param is ASSIGNED in the body (SLA_IMPORTED_ASSIGNED_
    // PTR_NEW: %out_p = alloc 8) previously lost the value for slot-
    // backed ptr locals -- the expansion defined a load temp and no
    // store brought the pointer back into p's slot, so the first load
    // through p dereferenced NULL. The SA text must store the
    // expansion's output reg into p+0 after the EXPAND.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "tests/test_unit_imported_macro_assigned_outputs.sla",
        "tests/test_unit_imported_macro_assigned_outputs.test.sa",
        stderr_fw.writer(),
        .{
            .test_filter = "assigned ptr output",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    var writebacks: usize = 0;
    var search_from: usize = 0;
    while (std.mem.indexOfPos(u8, sa_code, search_from, "EXPAND SLA_IMPORTED_ASSIGNED_PTR_NEW ")) |hit| {
        const reg_start = hit + "EXPAND SLA_IMPORTED_ASSIGNED_PTR_NEW ".len;
        const reg_end = std.mem.indexOfPos(u8, sa_code, reg_start, ",") orelse break;
        const reg = sa_code[reg_start..reg_end];
        const store_line = try std.fmt.allocPrint(arena.allocator(), "store p+0, {s} as ptr", .{reg});
        if (std.mem.indexOf(u8, sa_code, store_line) != null) writebacks += 1;
        search_from = reg_end;
    }
    try std.testing.expect(writebacks >= 2);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sa backend void trailing return emits single epilogue" {
    // C1 regression: void functions ending in an explicit `return;` got a
    // second implicit epilogue `return` in the same block, which the SA
    // verifier rejects as FallthroughForbidden. The generated SA text for
    // the fixture must contain no doubled `return` terminator anywhere.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "tests/test_unit_void_tail_return.sla",
        "tests/test_unit_void_tail_return.test.sa",
        stderr_fw.writer(),
        .{
            .test_filter = "void tail return",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    try std.testing.expect(std.mem.indexOf(u8, sa_code, "@sla__bump_capped") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "    return\n    return\n") == null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "imported macro argv slot scan ignores interpolated synthetic names" {
    // D3 root cause: the address-slot scan matched `%index+` inside the
    // synthetic register name `__process_argv_slot_%argv_%index+Field`
    // in PROCESS_ARGV_SET_PTR's own store lines and misclassified the
    // pure value parameter %index as an address-slot parameter.
    const params = [_][]const u8{ "argv", "index", "data_ptr", "data_len" };
    var mask: u64 = 0;
    try plugin_imported_macros.markDirectAddressSlotMacroParams(
        std.testing.allocator,
        &mask,
        &params,
        "store __process_argv_slot_%argv_%index+SaProcessArgv_data, %data_ptr as ptr",
    );
    try std.testing.expectEqual(@as(u64, 0), mask);
    try plugin_imported_macros.markDirectAddressSlotMacroParams(
        std.testing.allocator,
        &mask,
        &params,
        "store __process_argv_slot_%argv_%index+SaProcessArgv_len, %data_len as u64",
    );
    try std.testing.expectEqual(@as(u64, 0), mask);
    // A genuine address-base use after a synthetic-name match in the
    // same line must still be found.
    try plugin_imported_macros.markDirectAddressSlotMacroParams(
        std.testing.allocator,
        &mask,
        &params,
        "store __s_%index+4, %data_len as u64; store %index+0, %data_len as u64",
    );
    try std.testing.expect((mask & (@as(u64, 1) << 1)) != 0);
    // A genuine address-base use of %argv marks bit 0.
    var mask2: u64 = 0;
    try plugin_imported_macros.markDirectAddressSlotMacroParams(
        std.testing.allocator,
        &mask2,
        &params,
        "store %argv+8, %data_ptr as ptr",
    );
    try std.testing.expect((mask2 & (@as(u64, 1) << 0)) != 0);
}

test "sla sa backend argv set value idx is not slot materialized" {
    // D3 regression (behavioral signature): with %index misclassified as
    // an address-slot parameter, the helper's index binding was forced
    // into a stack slot and the EXPAND received the slot address. The
    // generated SA for the fixture must keep idx/j as plain registers.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "tests/test_unit_process_argv_set_via_ref.sla",
        "tests/test_unit_process_argv_set_via_ref.test.sa",
        stderr_fw.writer(),
        .{
            .test_filter = "process argv set",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    try std.testing.expect(std.mem.indexOf(u8, sa_code, "@sla__set_via_ref") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "idx = stack_alloc") == null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "j = stack_alloc") == null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test codegen keeps callee behind call mutated field guard" {
    // C1 (test path) regression: the syntactic reachability scan folds
    // an `if` condition with facts recorded for a local's fields. In the
    // fixture (the verbatim saVmTool blocked-name closure), `seg` is a
    // struct literal with len == 0 whose len is rewritten inside the
    // loop; the scan used the stale entry fact to fold the nested
    // `if seg.len > 0` to false, never marked sb_lower_ip reachable,
    // and its declaration was pruned before type checking ("Undefined
    // call: sb_lower_ip"; in large closures the same loss surfaced at
    // SAB verification as UnknownRegister). The test compile must keep
    // the callee and its callers.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "tests/test_unit_reachability_call_mutated_field.sla",
        "tests/test_unit_reachability_call_mutated_field.test.sa",
        stderr_fw.writer(),
        .{
            .test_filter = "call mutated field guard",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    try std.testing.expect(std.mem.indexOf(u8, sa_code, "sb_lower_ip") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "blocked_segment") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "isSaVmBlockedToolName") != null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla test codegen single import chain compiles transitive bodies" {
    // C2a regression: with the root importing ONLY module A, the
    // test-compile (decl-only) expansion failed with an unlocated
    // SyntaxError because module B — referenced only from A's bodies —
    // was never loaded into the module table, so the materialization
    // type surface for A's bodies missed B's types. The same compile
    // entry the `sa test` path uses must succeed for the single-import
    // fixture (build-exe already worked).
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaStringWithOptions(
        arena.allocator(),
        "tests/test_unit_import_single_import_chain.sla",
        "tests/test_unit_import_single_import_chain.test.sa",
        stderr_fw.writer(),
        .{
            .test_filter = "single import chain",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };

    try std.testing.expect(std.mem.indexOf(u8, sa_code, "chain_point_sum") != null);
    try std.testing.expect(std.mem.indexOf(u8, sa_code, "chain_policy_checksum") != null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

// Follow-up line helper: slice of `text` covering one SAB disasm
// declaration (from its decl header to the next decl header).
fn followupDeclRange(text: []const u8, header: []const u8) ?[]const u8 {
    const start = std.mem.indexOf(u8, text, header) orelse return null;
    var end = text.len;
    const markers = [_][]const u8{ "\ntest_decl ", "\nfunc_decl ", "\nexport_decl ", "\nextern_decl " };
    for (markers) |marker| {
        if (std.mem.indexOfPos(u8, text, start + header.len, marker)) |idx| {
            if (idx + 1 < end) end = idx + 1;
        }
    }
    return text[start..end];
}

fn followupCountOccurrences(text: []const u8, needle: []const u8) usize {
    var count: usize = 0;
    var pos: usize = 0;
    while (std.mem.indexOfPos(u8, text, pos, needle)) |idx| {
        count += 1;
        pos = idx + needle.len;
    }
    return count;
}

test "sla sab if merge balance drops owned string deeply" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    // Follow-up line (family 1) regression: at an if merge, the
    // compensation for a String consumed on one branch only was a
    // shallow `move_` on the other branch's exit - the struct was
    // freed but the heap buffer leaked. The balancing drop must be
    // the deep @sa_vec_free form.
    const source =
        \\@import "sa_std/string.sa"
        \\@import "sa_std/vec.sa"
        \\
        \\fn fu_take(s: String) -> u64 {
        \\    return len(s);
        \\}
        \\
        \\@test "if merge balance"() {
        \\    let s: String = format("hello world hello!");
        \\    let c: bool = true;
        \\    let n: u64 = 0;
        \\    if c {
        \\        n = fu_take(s);
        \\    };
        \\    if n != 18 { panic(7301); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "main.sla",
        ".sla-cache/sab/if_merge_balance.sab",
        stderr_fw.writer(),
        .{
            .test_filter = "if merge balance",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    const disasm = try sci_bridge.disasmSabAlloc(arena.allocator(), sab_bytes);
    const range = followupDeclRange(disasm, "test_decl $\"if merge balance\"") orelse return error.TestUnexpectedResult;
    try std.testing.expect(std.mem.indexOf(u8, range, "call \"@sa_vec_free\"") != null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla sab match merge balances single-arm string consumption" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    // Follow-up line (family 1) regression: match merges had no
    // compensation at all, so a String consumed on exactly one arm
    // reached the merge Consumed there and Active on the other arm
    // (referee PhiStateConflict 1015 at run time). Fallthrough arms
    // now route through deferred L_MATCH_ARM_EXIT blocks that
    // balance with the deep drop.
    const source =
        \\@import "sa_std/string.sa"
        \\@import "sa_std/vec.sa"
        \\
        \\fn fu_take(s: String) -> u64 {
        \\    return len(s);
        \\}
        \\
        \\@test "match merge balance"() {
        \\    let s: String = format("hello world hello!");
        \\    let n: u64 = 0;
        \\    let r: Result<u64, i32> = Ok(7);
        \\    match r {
        \\        Ok(v) => {
        \\            n = fu_take(s);
        \\        },
        \\        Err(e) => {
        \\            n = 0;
        \\        },
        \\    };
        \\    if n != 18 { panic(7302); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sab_bytes = (try compileSlaFileToSabWithOptions(
        arena.allocator(),
        "main.sla",
        ".sla-cache/sab/match_merge_balance.sab",
        stderr_fw.writer(),
        .{
            .test_filter = "match merge balance",
            .prune_for_test_codegen = true,
            .load_reachable_imported_bodies_from_registry = true,
        },
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    const disasm = try sci_bridge.disasmSabAlloc(arena.allocator(), sab_bytes);
    const range = followupDeclRange(disasm, "test_decl $\"match merge balance\"") orelse return error.TestUnexpectedResult;
    try std.testing.expect(std.mem.indexOf(u8, range, "L_MATCH_ARM_EXIT") != null);
    try std.testing.expect(std.mem.indexOf(u8, range, "call \"@sa_vec_free\"") != null);
    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

test "sla generalized rebind move-out drops the clone in both backends" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    // Follow-up line (item 2) regression: a by-value Vec argument
    // whose binding is wholly reassigned before any read is dead at
    // the call, so both codegens move out instead of deep-cloning.
    // Controls pin the boundary: a genuine later read (a second
    // by-value call, or a borrow read inside a nested branch) keeps
    // the clone at the first call.
    const source =
        \\@import "sa_std/string.sa"
        \\@import "sa_std/vec.sa"
        \\
        \\fn fu_sinkv(v: Vec<u8>) -> u64 {
        \\    return len(v);
        \\}
        \\
        \\fn fu_makev() -> Vec<u8> {
        \\    let out: Vec<u8> = Vec::new();
        \\    return out;
        \\}
        \\
        \\fn fu_touchv(v: &Vec<u8>) -> u64 {
        \\    return len(v);
        \\}
        \\
        \\@test "rebind let value"() {
        \\    let buf: Vec<u8> = Vec::new();
        \\    buf.push(1);
        \\    let n: u64 = fu_sinkv(buf);
        \\    if n != 1 { panic(7303); };
        \\    buf = fu_makev();
        \\    buf.push(2);
        \\    if fu_touchv(&buf) != 1 { panic(7304); };
        \\}
        \\
        \\@test "rebind control by-value read"() {
        \\    let buf: Vec<u8> = Vec::new();
        \\    buf.push(3);
        \\    let n: u64 = fu_sinkv(buf);
        \\    if n != 1 { panic(7305); };
        \\    let m: u64 = fu_sinkv(buf);
        \\    if m != 1 { panic(7306); };
        \\    buf = fu_makev();
        \\    if fu_touchv(&buf) != 0 { panic(7307); };
        \\}
        \\
        \\@test "rebind control nested read"() {
        \\    let buf: Vec<u8> = Vec::new();
        \\    buf.push(5);
        \\    let n: u64 = fu_sinkv(buf);
        \\    if n != 1 { panic(7308); };
        \\    let c: bool = true;
        \\    if c {
        \\        let m: u64 = fu_touchv(&buf);
        \\        if m != 1 { panic(7309); };
        \\    };
        \\    buf = fu_makev();
        \\    if fu_touchv(&buf) != 0 { panic(7310); };
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "main.sla", .data = source });
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    // SAB backend: clone-fragment counts per test range.
    const sab_cases = [_]struct { filter: []const u8, header: []const u8, clones: usize }{
        .{ .filter = "rebind let value", .header = "test_decl $\"rebind let value\"", .clones = 0 },
        .{ .filter = "rebind control by-value read", .header = "test_decl $\"rebind control by-value read\"", .clones = 1 },
        .{ .filter = "rebind control nested read", .header = "test_decl $\"rebind control nested read\"", .clones = 1 },
    };
    for (sab_cases) |sab_case| {
        const sab_bytes = (try compileSlaFileToSabWithOptions(
            arena.allocator(),
            "main.sla",
            ".sla-cache/sab/rebind_move_out.sab",
            stderr_fw.writer(),
            .{
                .test_filter = sab_case.filter,
                .prune_for_test_codegen = true,
                .load_reachable_imported_bodies_from_registry = true,
            },
        )) orelse {
            try stderr_fw.writer().flush();
            std.debug.print("{s}", .{stderr_buf.items});
            return error.TestUnexpectedResult;
        };
        const disasm = try sci_bridge.disasmSabAlloc(arena.allocator(), sab_bytes);
        const range = followupDeclRange(disasm, sab_case.header) orelse return error.TestUnexpectedResult;
        try std.testing.expectEqual(sab_case.clones, followupCountOccurrences(range, "vec_clone"));
    }

    // SA text backend: EXPAND VEC_CLONE counts in the whole compiled
    // output of each filtered test (pruned to the test's reachable
    // code, so std code contributes no clones of its own).
    const sa_cases = [_]struct { filter: []const u8, clones: usize }{
        .{ .filter = "rebind let value", .clones = 0 },
        .{ .filter = "rebind control by-value read", .clones = 1 },
    };
    for (sa_cases) |sa_case| {
        const sa_code = (try compileSlaToSaStringWithOptions(
            arena.allocator(),
            "main.sla",
            "main.test.sa",
            stderr_fw.writer(),
            .{
                .test_filter = sa_case.filter,
                .prune_for_test_codegen = true,
                .load_reachable_imported_bodies_from_registry = true,
            },
        )) orelse {
            try stderr_fw.writer().flush();
            std.debug.print("{s}", .{stderr_buf.items});
            return error.TestUnexpectedResult;
        };
        try std.testing.expectEqual(sa_case.clones, followupCountOccurrences(sa_code, "EXPAND VEC_CLONE"));
    }

    try stderr_fw.writer().flush();
    try std.testing.expectEqual(@as(usize, 0), stderr_buf.items.len);
}

fn expectSlaCheckBorrowConflictDiagnostic(file: []const u8, expected: []const u8) !void {
    var stdout_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stdout_buf.deinit();
    var stdout_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stdout_buf));
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    var ctx = plugin_api.Context{ .allocator = std.testing.allocator };
    const args = [_][]const u8{ "sa", "sla", "check", file };
    const code = try runSlaCommandImpl(&ctx, args[0..], stdout_fw.writer(), stderr_fw.writer());

    try std.testing.expectEqual(@as(?u8, 1), code);
    try stderr_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, "Type Check Error"));
    try stderr_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, "BorrowConflict"));
    try stderr_fw.writer().flush();
    try std.testing.expect(std.mem.containsAtLeast(u8, stderr_buf.items, 1, expected));
}

test "sla check rejects overlapping field borrows (view types stage 1)" {
    try expectSlaCheckBorrowConflictDiagnostic("tests/test_error_view_args_same_field.sla", "`s.a`");
    try expectSlaCheckBorrowConflictDiagnostic("tests/test_error_view_local_same_field.sla", "`s.a`");
    try expectSlaCheckBorrowConflictDiagnostic("tests/test_error_view_local_same_field_offset.sla", "`s.b`");
    try expectSlaCheckBorrowConflictDiagnostic("tests/test_error_view_args_field_and_whole.sla", "`s`");
    try expectSlaCheckBorrowConflictDiagnostic("tests/test_error_view_root_reassign_while_borrowed.sla", "cannot reassign `s`");
    try expectSlaCheckBorrowConflictDiagnostic("tests/test_error_view_args_prefix_overlap.sla", "`o.inner`");
    try expectSlaCheckBorrowConflictDiagnostic("tests/test_error_view_direct_write_borrowed_field.sla", "`s.b`");
    try expectSlaCheckBorrowConflictDiagnostic("tests/test_error_view_direct_write_borrowed_field_offset0.sla", "`s.a`");
}

test "sla deep drop emits element and field drops in sa codegen" {
    // DEF deep-drop regression (DESIGN.md §4): the leak half of the
    // deep-drop contract is an emission property, invisible to
    // functional tests at corpus scale, so it is locked here by
    // counting buffer-free sites in the text codegen output.
    //   nested Vec<Vec<u8>>: the scope-exit drop must free the inner
    //     buffers (element loop) in addition to the outer container:
    //     >= 2 free sites post-fix, exactly 1 pre-fix.
    //   struct field reassign: every overwritten field value must
    //     be dropped at its assignment (the holder sits behind a raw
    //     pointer, so there is no tail drop by design): one free
    //     site per reassign, >= 2 post-fix, 0 pre-fix.
    // SAB-backend verification of the same shapes lives in the
    // corpus cases (tests/test_unit_deep_drop_*.sla) executed via
    // `sa sla test --test-backend sab`: the in-process SAB
    // test-input path (compileSlaSabTestInput) currently rejects
    // these shapes with error.UnsupportedSabDirectFeature on
    // unrelated constructs (method-call expression statements,
    // casts of nested index expressions) -- a pre-existing
    // direct-lowering coverage gap, independent of deep drop.
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const nested_source =
        \\@import "sa_std/vec.sa"
        \\
        \\fn filled_vec(n: u64, seed: u8) -> Vec<u8> {
        \\    let v: Vec<u8> = Vec::new();
        \\    let i: u64 = 0;
        \\    while i < n {
        \\        v.push(seed + (i % 7) as u8);
        \\        i = i + 1;
        \\    }
        \\    return v;
        \\}
        \\
        \\fn build_round() -> u64 {
        \\    let outer: Vec<Vec<u8>> = Vec::new();
        \\    outer.push(filled_vec(8, 1));
        \\    outer.push(filled_vec(8, 2));
        \\    return outer[1][3] as u64;
        \\}
        \\
        \\@test "nested vec drop shape"() {
        \\    if build_round() != 5 { panic(4401); };
        \\}
    ;
    const field_source =
        \\@import "sa_std/vec.sa"
        \\
        \\struct Holder {
        \\    buf: Vec<u8>,
        \\    tag: u64,
        \\}
        \\
        \\fn filled_vec(n: u64, seed: u8) -> Vec<u8> {
        \\    let v: Vec<u8> = Vec::new();
        \\    let i: u64 = 0;
        \\    while i < n {
        \\        v.push(seed + (i % 5) as u8);
        \\        i = i + 1;
        \\    }
        \\    return v;
        \\}
        \\
        \\@test "struct field reassign drop shape"() {
        \\    let h = Box::into_raw(Box::new(Holder { buf: filled_vec(8, 1), tag: 7 }));
        \\    (*h).buf = filled_vec(8, 2);
        \\    (*h).buf = filled_vec(8, 3);
        \\    if (*h).buf[3] != 6 { panic(4402); };
        \\}
    ;

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const cases = [_]struct { file: []const u8, source: []const u8 }{
        .{ .file = "nested.sla", .source = nested_source },
        .{ .file = "field.sla", .source = field_source },
    };
    for (cases) |case| {
        try tdir.writeFile(.{ .sub_path = case.file, .data = case.source });

        var sa_stderr = std.array_list.Managed(u8).init(std.testing.allocator);
        defer sa_stderr.deinit();
        var sa_stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&sa_stderr));
        const sa_compiled = try compileSlaSaTestInput(allocator, case.file, sa_stderr_fw.writer(), &.{}, false, false);
        if (sa_compiled) |compiled| {
            defer if (compiled.delete_after) sio.cwd().deleteFile(compiled.path) catch {};
            const sa_code = try sio.cwd().readFileAlloc(allocator, compiled.path, 10 * 1024 * 1024);
            try std.testing.expect(std.mem.count(u8, sa_code, "EXPAND VEC_FREE") >= 2);
        } else {
            try sa_stderr_fw.writer().flush();
            std.debug.print("{s}", .{sa_stderr.items});
            return error.TestUnexpectedResult;
        }
    }
}

test "sla replace nulls source place after transfer in sa codegen" {
    // DEF deep-drop crash-A (replace semantics, Jev A1): the
    // move-out half of the transfer contract is an emission
    // property -- after storing the transferred handle into the
    // target place, codegen must write a fresh empty handle into
    // the SOURCE place so the value has exactly one owner.
    //   transfer shape: `(*dst).items = (*src).items;` contains no
    //     Vec::new() call, so of the 3 "EXPAND VEC_NEW" in the output
    //     (2 Holder literals in the test + the nulling write) the
    //     nulling is the one beyond the literals: >= 3 post-fix,
    //     exactly 2 pre-fix.
    //   clone counter-example: `z = (*src).items;` (identifier
    //     target, raw-pointer root) stays clone-on-extract: an
    //     "EXPAND VEC_CLONE" must be present for the inner Vec<u8>
    //     elements, plus an L_CLONE_ELEM loop. DEF-CLONE-SHALLOW-SHARE
    //     (cxlvii) builds that extract into a FRESH Vec container, so
    //     the "EXPAND VEC_NEW" count is now 3 (Holder literal + z's
    //     initializer + the clone's own element array) instead of 2;
    //     replace must still not null a clone's source. The
    //     L_CLONE_ELEM marker distinguishes this from the 3-VEC_NEW
    //     transfer shape, which emits no clone loop.
    //   reset counter-example: `(*c).items = Vec::new();` keeps its
    //     2 "EXPAND VEC_NEW" (Holder literal + the constructor) -- a
    //     fresh value is not a place read and earns no nulling write.
    // SAB-backend verification of the same shapes lives in the
    // corpus cases (tests/test_unit_deep_drop_replace_*.sla)
    // executed via `sa sla test --test-backend sab`.
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const transfer_source =
        \\@import "sa_std/vec.sa"
        \\
        \\struct Holder {
        \\    items: Vec<Vec<u8>>,
        \\    tag: u64,
        \\}
        \\
        \\fn transfer(dst: *Holder, src: *Holder) {
        \\    (*dst).items = (*src).items;
        \\}
        \\
        \\@test "transfer shape"() {
        \\    let a = Box::into_raw(Box::new(Holder { items: Vec::new(), tag: 1 }));
        \\    let b = Box::into_raw(Box::new(Holder { items: Vec::new(), tag: 2 }));
        \\    transfer(a, b);
        \\    if len((*b).items) != 0 { panic(4504); };
        \\}
    ;
    const clone_source =
        \\@import "sa_std/vec.sa"
        \\
        \\struct Holder {
        \\    items: Vec<Vec<u8>>,
        \\    tag: u64,
        \\}
        \\
        \\fn via_assign(src: *Holder) -> u64 {
        \\    let z: Vec<Vec<u8>> = Vec::new();
        \\    z = (*src).items;
        \\    return len(z) as u64;
        \\}
        \\
        \\@test "clone shape"() {
        \\    let b = Box::into_raw(Box::new(Holder { items: Vec::new(), tag: 2 }));
        \\    if via_assign(b) != 0 { panic(4801); };
        \\}
    ;
    const reset_source =
        \\@import "sa_std/vec.sa"
        \\
        \\struct Holder {
        \\    items: Vec<Vec<u8>>,
        \\    tag: u64,
        \\}
        \\
        \\fn reset(c: *Holder) {
        \\    (*c).items = Vec::new();
        \\}
        \\
        \\@test "reset shape"() {
        \\    let b = Box::into_raw(Box::new(Holder { items: Vec::new(), tag: 2 }));
        \\    reset(b);
        \\    if len((*b).items) != 0 { panic(4811); };
        \\}
    ;

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const cases = [_]struct { file: []const u8, source: []const u8, min_vec_new: usize, max_vec_new: usize, min_vec_clone: usize, min_clone_elem_loop: usize }{
        .{ .file = "transfer.sla", .source = transfer_source, .min_vec_new = 3, .max_vec_new = std.math.maxInt(usize), .min_vec_clone = 0, .min_clone_elem_loop = 0 },
        .{ .file = "clone.sla", .source = clone_source, .min_vec_new = 3, .max_vec_new = std.math.maxInt(usize), .min_vec_clone = 1, .min_clone_elem_loop = 1 },
        .{ .file = "reset.sla", .source = reset_source, .min_vec_new = 2, .max_vec_new = 2, .min_vec_clone = 0, .min_clone_elem_loop = 0 },
    };
    for (cases) |case| {
        try tdir.writeFile(.{ .sub_path = case.file, .data = case.source });

        var sa_stderr = std.array_list.Managed(u8).init(std.testing.allocator);
        defer sa_stderr.deinit();
        var sa_stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&sa_stderr));
        const sa_compiled = try compileSlaSaTestInput(allocator, case.file, sa_stderr_fw.writer(), &.{}, false, false);
        if (sa_compiled) |compiled| {
            defer if (compiled.delete_after) sio.cwd().deleteFile(compiled.path) catch {};
            const sa_code = try sio.cwd().readFileAlloc(allocator, compiled.path, 10 * 1024 * 1024);
            try std.testing.expect(std.mem.count(u8, sa_code, "EXPAND VEC_NEW") >= case.min_vec_new);
            try std.testing.expect(std.mem.count(u8, sa_code, "EXPAND VEC_NEW") <= case.max_vec_new);
            try std.testing.expect(std.mem.count(u8, sa_code, "EXPAND VEC_CLONE") >= case.min_vec_clone);
            try std.testing.expect(std.mem.count(u8, sa_code, "L_CLONE_ELEM_HEAD") >= case.min_clone_elem_loop);
        } else {
            try sa_stderr_fw.writer().flush();
            std.debug.print("{s}", .{sa_stderr.items});
            return error.TestUnexpectedResult;
        }
    }
}


test "sla check accepts a conditional-declaration corpus file (native target)" {
    // tests/decl_target/pair1_conditional.sla carries a libc size_t
    // extern in conditional form; without front-end materialization
    // the parser would see both variants and reject the duplicate
    // declaration.
    try expectSlaCheckOk("tests/decl_target/pair1_conditional.sla");
}

test "sla conditional declarations materialize per target on text and SAB paths" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\extern "C" {
        \\// @target-begin
        \\// @target native
        \\    fn width_probe(len: u64) -> u64;
        \\// @target wasm32
        \\    fn width_probe(len: u32) -> u32;
        \\// @target-end
        \\}
        \\
        \\fn main() -> i32 {
        \\// @target-begin
        \\// @target native
        \\    let n: u64 = 5;
        \\    let r = width_probe(n);
        \\    if r == 5 { return 16418; };
        \\// @target wasm32
        \\    let n: u32 = 5;
        \\    let r = width_probe(n);
        \\    if r == 5 { return 34; };
        \\// @target-end
        \\    return 0;
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "width_cond.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    // SA text path, native target: the u64 variant and the native flag
    // constant are selected.
    {
        var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
        defer stderr_buf.deinit();
        var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
        const sa_code = (try compileSlaToSaStringWithOptions(allocator, "width_cond.sla", null, stderr_fw.writer(), defaultSlaCompileOptions())) orelse {
            try stderr_fw.writer().flush();
            std.debug.print("{s}", .{stderr_buf.items});
            return error.TestUnexpectedResult;
        };
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "16418") != null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "@target") == null);
    }

    // SA text path, wasm32 target: the u32 variant and the wasi flag
    // constant are selected instead.
    {
        var opts = defaultSlaCompileOptions();
        opts.decl_target = .wasm32;
        var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
        defer stderr_buf.deinit();
        var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
        const sa_code = (try compileSlaToSaStringWithOptions(allocator, "width_cond.sla", null, stderr_fw.writer(), opts)) orelse {
            try stderr_fw.writer().flush();
            std.debug.print("{s}", .{stderr_buf.items});
            return error.TestUnexpectedResult;
        };
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "16418") == null);
        try std.testing.expect(std.mem.indexOf(u8, sa_code, "@target") == null);
    }

    // SAB path, wasm32 target: materialization happens before the
    // SAB/text split, so the direct SAB lowering succeeds as well.
    {
        var opts = defaultSlaCompileOptions();
        opts.decl_target = .wasm32;
        var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
        defer stderr_buf.deinit();
        var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
        const sab_bytes = (try compileSlaFileToSabWithOptions(allocator, "width_cond.sla", "width_cond.sab", stderr_fw.writer(), opts)) orelse {
            try stderr_fw.writer().flush();
            std.debug.print("{s}", .{stderr_buf.items});
            return error.TestUnexpectedResult;
        };
        try std.testing.expect(std.mem.startsWith(u8, sab_bytes, sci_bridge.sab.magic));
    }
}

test "sla conditional declarations fail loudly when the target variant is missing" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const source =
        \\extern "C" {
        \\// @target-begin
        \\// @target native
        \\    fn width_probe(len: u64) -> u64;
        \\// @target-end
        \\}
        \\
        \\fn main() -> i32 {
        \\    return 0;
        \\}
    ;
    try tdir.writeFile(.{ .sub_path = "width_missing.sla", .data = source });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var opts = defaultSlaCompileOptions();
    opts.decl_target = .wasm32;
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));
    const result = try compileSlaToSaStringWithOptions(allocator, "width_missing.sla", null, stderr_fw.writer(), opts);
    try std.testing.expect(result == null);
    try stderr_fw.writer().flush();
    try std.testing.expect(std.mem.indexOf(u8, stderr_buf.items, "Target Declaration Error") != null);
}

test "diag evidence G-2: conflicting const declarations are rejected by the checker as Redeclaration" {
    // Stage-order evidence: the SAB-side ConflictingConstDecl guards
    // the decoded-module merge, but any source-level construction of
    // two same-name consts with different values is rejected by the
    // type checker's declaration pass as Redeclaration, long before
    // SAB generation merges anything.
    const source =
        \\const VALUE: i64 = 1;
        \\const VALUE: i64 = 2;
        \\fn main() -> i32 {
        \\    return 0;
        \\}
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var p = parser_mod.Parser.init(arena.allocator(), source);
    const prog = try p.parseProgram();
    var tc = type_checker_mod.TypeChecker.init(arena.allocator());
    defer tc.deinit();
    try std.testing.expectError(type_checker_mod.TypeError.Redeclaration, tc.checkProgram(prog));
}

test "diag evidence G-3: indexing a cast result is rejected by the checker before SAB typing" {
    // Stage-order evidence (probe shape 1 of the DIAG-CORPUS G-3
    // attempts): the nearest source shapes that would leave an
    // expression untyped for SAB generation are rejected by the type
    // checker, so expr_types is total over every accepted program.
    const source =
        \\fn main() -> i32 {
        \\    let x: i64 = 5;
        \\    let y = (x as i32);
        \\    return y[0];
        \\}
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var p = parser_mod.Parser.init(arena.allocator(), source);
    const prog = try p.parseProgram();
    var tc = type_checker_mod.TypeChecker.init(arena.allocator());
    defer tc.deinit();
    try std.testing.expectError(type_checker_mod.TypeError.TypeMismatch, tc.checkProgram(prog));
}

test "diag evidence G-3: indexing a call result is rejected by the checker before SAB typing" {
    // Stage-order evidence (probe shape 2 of the DIAG-CORPUS G-3
    // attempts): same stage-order claim as the cast shape.
    const source =
        \\fn five() -> i32 {
        \\    return 5;
        \\}
        \\fn main() -> i32 {
        \\    return five()[0];
        \\}
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var p = parser_mod.Parser.init(arena.allocator(), source);
    const prog = try p.parseProgram();
    var tc = type_checker_mod.TypeChecker.init(arena.allocator());
    defer tc.deinit();
    try std.testing.expectError(type_checker_mod.TypeError.TypeMismatch, tc.checkProgram(prog));
}

test "diag evidence G-6: impl of an undeclared trait is rejected by the checker as UndefinedVariable" {
    // Stage-order evidence: an impl naming a trait that was never
    // declared is rejected by the type checker, so SAB vtable
    // emission (which looks the trait up in the checker's trait
    // table) always finds it present for accepted programs.
    const source =
        \\struct Foo {
        \\    a: i32
        \\}
        \\impl NoSuchTrait for Foo {
        \\    fn m(&self) -> i32 { return self.a; }
        \\}
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var p = parser_mod.Parser.init(arena.allocator(), source);
    const prog = try p.parseProgram();
    var tc = type_checker_mod.TypeChecker.init(arena.allocator());
    defer tc.deinit();
    try std.testing.expectError(type_checker_mod.TypeError.UndefinedVariable, tc.checkProgram(prog));
}

test "diag evidence G-2: dual imported conflicting consts are rejected by the checker as Redeclaration" {
    // Stage-order evidence (import form, matching the DIAG-CORPUS
    // witness): two imported modules declaring the same const with
    // different values are merged by the frontend's import expansion
    // and then rejected by the type checker as Redeclaration, before
    // any SAB module merge could raise ConflictingConstDecl.
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };
    try tdir.writeFile(.{ .sub_path = "const_a.sla", .data = "const VALUE: int = 1;\n" });
    try tdir.writeFile(.{ .sub_path = "const_b.sla", .data = "const VALUE: int = 2;\n" });
    const base_dir = try tdir.realpathAlloc(std.testing.allocator, ".");
    defer std.testing.allocator.free(base_dir);

    const source =
        \\@import "const_a.sla"
        \\@import "const_b.sla"
        \\fn main() -> i32 {
        \\    return VALUE;
        \\}
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const main_path = try std.fs.path.join(a, &.{ base_dir, "main.sla" });
    var p = parser_mod.Parser.initWithDir(a, source, base_dir);
    const prog = try p.parseProgram();
    var primary_decls = std.AutoHashMap(*const ast.Node, void).init(a);
    const expanded = try plugin_import_expand.expandSlaImports(a, prog, main_path, &primary_decls, .{});
    var tc = type_checker_mod.TypeChecker.init(a);
    defer tc.deinit();
    try std.testing.expectError(type_checker_mod.TypeError.Redeclaration, tc.checkProgram(expanded));
}

test "diag evidence G-1: handler lowering failure surfaces as CodegenError" {
    // Direct drive of the handler bridge's lowering wrap site
    // (compileHandlerWithSupport): a channel send used as a let
    // initializer parses and type-checks, but syntax lowering fails
    // ("this channel operation produces no value..."), and the bridge
    // wraps that failure as error.CodegenError.
    const fields = [_]handler_bridge.HandlerStateField{
        .{ .name = "count", .ty = .i64, .address = "state+Counter_count" },
    };
    try std.testing.expectError(error.CodegenError, handler_bridge.compileHandler(
        std.testing.allocator,
        "h",
        \\@import "sa_std/task.sai"
        \\fn h() {
        \\    let ch: Chan<u64> = Chan::new(1);
        \\    let x = ch.send(1);
        \\    ch.destroy();
        \\    render();
        \\}
    ,
        fields[0..],
        .{},
    ));
}

test "diag evidence G-1: main frontend surfaces the same lowering failure unwrapped as LoweringFailed" {
    // Stage/path-order evidence: through the standard stage sequence
    // (parse -> desugar -> monomorphize -> check -> lower), the same
    // channel-send let initializer fails with error.LoweringFailed
    // from syntax_lowering itself. CodegenError exists only as the
    // handler bridge's wrapping of this failure; no stage of the main
    // frontend path produces it.
    const defer_desugar = @import("defer_desugar.zig");
    const syntax_lowering = @import("syntax_lowering.zig");
    const source =
        \\@import "sa_std/task.sai"
        \\
        \\fn main() -> i32 {
        \\    let ch: Chan<u64> = Chan::new(1);
        \\    let x = ch.send(1);
        \\    ch.destroy();
        \\    return 0;
        \\}
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var p = parser_mod.Parser.init(a, source);
    const prog = try p.parseProgram();
    var desugarer = defer_desugar.Desugarer.init(a);
    try desugarer.desugarProgram(prog);
    var mono = monomorphizer_mod.Monomorphizer.init(a);
    defer mono.deinit();
    const specialized = try mono.monomorphize(prog, null, null);
    var tc = type_checker_mod.TypeChecker.init(a);
    defer tc.deinit();
    try tc.checkProgram(specialized);
    var lowerer = syntax_lowering.Lowerer.init(a, &tc);
    try std.testing.expectError(error.LoweringFailed, lowerer.lowerProgram(specialized));
}

test "diag evidence G-1: handler output extraction failure raises InvalidHandlerOutput" {
    // Direct drive of extractFunctionParts via compileHandler: the
    // handler compiles cleanly, but the requested handler name is not
    // among the generated functions, so extraction fails with
    // CompileHandlerError.InvalidHandlerOutput.
    const fields = [_]handler_bridge.HandlerStateField{
        .{ .name = "count", .ty = .i64, .address = "state+Counter_count" },
    };
    try std.testing.expectError(error.InvalidHandlerOutput, handler_bridge.compileHandler(
        std.testing.allocator,
        "missing_handler",
        "fn present() { count = count + 1; render(); }",
        fields[0..],
        .{},
    ));
}

test "diag evidence G-1: unreadable sla import in a handler raises InvalidHandlerOutput" {
    // Direct drive of the handler import expander: any read failure of
    // an imported .sla file is mapped to InvalidHandlerOutput.
    const fields = [_]handler_bridge.HandlerStateField{
        .{ .name = "count", .ty = .i64, .address = "state+Counter_count" },
    };
    try std.testing.expectError(error.InvalidHandlerOutput, handler_bridge.compileHandler(
        std.testing.allocator,
        "inc",
        \\@import "definitely_missing_diag_evidence.sla"
        \\fn inc() { count = count + 1; render(); }
    ,
        fields[0..],
        .{},
    ));
}

test "diag evidence G-1: main frontend reports a missing import as FileNotFound, not InvalidHandlerOutput" {
    // Stage/path-order evidence: the main frontend's import resolver
    // surfaces a missing import as error.FileNotFound. The
    // InvalidHandlerOutput wrap exists only inside the handler
    // bridge's private import expander.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(
        error.FileNotFound,
        plugin_imports.resolveImportFile(arena.allocator(), ".", "definitely_missing_diag_evidence.sla"),
    );
}

test "a1 prune drops unreferenced unconditional std imports from generated SA" {
    // A1 form B (R441): generate() used to emit five std imports
    // unconditionally; pruneUnusedStdImports now deletes each line whose
    // marker tokens never occur in the final SA text. The absence
    // assertions below fail on the pre-prune codegen (all five lines
    // always present) and pass after; the presence assertions guard
    // against over-pruning.
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };
    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const string_line = "@import \"sa_std/string.sa\"";
    const format_line = "@import \"sa_std/string_format.sa\"";
    const print_line = "@import \"sa_std/io/print.sai\"";
    const fmt_line = "@import \"sa_std/fmt.sai\"";
    const panic_line = "@import \"sa_std/core/panic.sa\"";
    const all_lines = [_][]const u8{ string_line, format_line, print_line, fmt_line, panic_line };

    const Case = struct {
        source: []const u8,
        present: []const []const u8,
        absent: []const []const u8,
    };
    const cases = [_]Case{
        // Import-free program: every unconditional import is pruned.
        .{
            .source =
            \\fn main() -> i32 {
            \\    return 0;
            \\}
            ,
            .present = &.{},
            .absent = &all_lines,
        },
        // Formatted print of an integer: print + fmt survive, the
        // string macro file does not.
        .{
            .source =
            \\fn main() -> i32 {
            \\    println("{}", 42);
            \\    return 0;
            \\}
            ,
            .present = &.{print_line},
            .absent = &.{string_line},
        },
        // Bare string literal print: codegen constant-folds the
        // literal to @const utf8 + call @sa_print_bytes, so no slice
        // or format machinery is referenced at all and only the
        // print import survives.
        .{
            .source =
            \\fn main() -> i32 {
            \\    println("hi");
            \\    return 0;
            \\}
            ,
            .present = &.{print_line},
            .absent = &.{ string_line, format_line, fmt_line, panic_line },
        },
        // format() builds a String through string_format.sa macros.
        .{
            .source =
            \\fn main() -> i32 {
            \\    let s = format("v={}", 3);
            \\    println(s);
            \\    return 0;
            \\}
            ,
            .present = &.{format_line},
            .absent = &.{},
        },
        // String parameter + str_eq: string.sa markers are emitted, so
        // the string import must survive the prune.
        .{
            .source =
            \\fn echo(s: String) -> String {
            \\    return s;
            \\}
            \\
            \\fn main() -> i32 {
            \\    let r = echo("hi");
            \\    if !str_eq(r, "hi") { panic(1); };
            \\    return 0;
            \\}
            ,
            .present = &.{string_line},
            .absent = &.{},
        },
        // panic with a message lowers to EXPAND PANIC_MSG, which
        // only core/panic.sa provides; a bare panic(code) instead
        // lowers to the SA panic instruction and needs no import.
        .{
            .source =
            \\fn main() -> i32 {
            \\    let x = 7;
            \\    if x == 2 { panic("boom"); };
            \\    return 0;
            \\}
            ,
            .present = &.{panic_line},
            .absent = &.{ string_line, format_line },
        },
        // A u8 repeat-array literal expands SLA_ARRAY_FILL_U8, whose
        // body calls @sa_mem_set (core/mem.sa @export). Among the
        // five, only string_format.sa's vec.sa chain reaches mem.sa,
        // so it stays as the provider while string.sa is pruned.
        // (Gate regression: def_sab_fmt_bool_i1 + the two
        // import-chain tests failed with UnknownRegister before
        // this marker existed.)
        .{
            .source =
            \\fn main() -> i32 {
            \\    let a = [0u8; 16];
            \\    let b = a[0];
            \\    return b as i32;
            \\}
            ,
            .present = &.{format_line},
            .absent = &.{string_line},
        },
    };

    for (cases, 0..) |case, case_idx| {
        try tdir.writeFile(.{ .sub_path = "main.sla", .data = case.source });
        stderr_buf.clearRetainingCapacity();
        const sa_code = (try compileSlaToSaString(
            arena.allocator(),
            "main.sla",
            "main.test.sa",
            stderr_fw.writer(),
        )) orelse {
            try stderr_fw.writer().flush();
            std.debug.print("{s}", .{stderr_buf.items});
            return error.TestUnexpectedResult;
        };
        for (case.present) |line| {
            if (std.mem.indexOf(u8, sa_code, line) == null) {
                std.debug.print("a1 prune case {d}: expected present: {s}\nSA:\n{s}\n", .{ case_idx, line, sa_code });
            }
            try std.testing.expect(std.mem.indexOf(u8, sa_code, line) != null);
        }
        for (case.absent) |line| {
            if (std.mem.indexOf(u8, sa_code, line) != null) {
                std.debug.print("a1 prune case {d}: expected absent: {s}\nSA:\n{s}\n", .{ case_idx, line, sa_code });
            }
            try std.testing.expect(std.mem.indexOf(u8, sa_code, line) == null);
        }
    }
}

test "sla nested contract shim import is retained in generated SA" {
    // Layer-2 regression (shim defect, Muse 7665): a .sai shim imported by a
    // NESTED .sla file was dropped from the emitted .sa, so the declaration
    // never reached the checker (sa check passed via its own recursive
    // contract loading, but the SA-text front-end failed with Undefined
    // call: sa_time_unix_s). On the pre-fix plugin this test fails at the
    // front-end check (no SA is produced); after the fix the SA is
    // produced and retains the shim import line, which the assertion
    // below verifies.
    // Note: cwd is NOT changed to the tmp dir, so sa_std resolves via the
    // repo-root-relative candidates (../sci/sa_std in the standard sibling
    // layout); only the probe files live in the tmp dir.
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };
    try tdir.makeDir("sub");
    try tdir.writeFile(.{ .sub_path = "main.sla", .data =
        \\@import "sub/helper.sla"
        \\fn main() -> i32 { let s: i64 = helper_now(); return 0; }
    });
    try tdir.writeFile(.{ .sub_path = "sub/helper.sla", .data =
        \\@import "sa_std/time.sai"
        \\fn helper_now() -> i64 { return sa_time_unix_s(); }
    });
    const main_path = try tdir.realpathAlloc(std.testing.allocator, "main.sla");
    defer std.testing.allocator.free(main_path);

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const sa_code = (try compileSlaToSaString(
        arena.allocator(),
        main_path,
        "main.test.sa",
        stderr_fw.writer(),
    )) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    const shim_line = "@import \"sa_std/time.sai\"";
    if (std.mem.indexOf(u8, sa_code, shim_line) == null) {
        std.debug.print("nested shim import missing from generated SA:\n{s}\n", .{sa_code});
    }
    try std.testing.expect(std.mem.indexOf(u8, sa_code, shim_line) != null);
}

test "sla --no-cache flag parses before and after the source file" {
    // Before the source file: the pre-source parse consumes it.
    const before = try parseSlaCliOptionsFrom(&.{ "sa", "sla", "build-exe", "--no-cache", "main.sla" }, "build-exe", 3);
    try std.testing.expect(before.no_cache);
    try std.testing.expectEqualStrings("main.sla", before.source_file.?);

    // After the source file: it lands in the passthrough, where the
    // command re-reads it via hasNoCacheArg.
    const after = try parseSlaCliOptionsFrom(&.{ "sa", "sla", "build-exe", "main.sla", "--no-cache" }, "build-exe", 3);
    try std.testing.expect(!after.no_cache);
    try std.testing.expect(hasNoCacheArg(&.{ "main.sla", "--no-cache" }));
    try std.testing.expect(!hasNoCacheArg(&.{"--release-fast"}));

    // Absent everywhere: off.
    const absent = try parseSlaCliOptionsFrom(&.{ "sa", "sla", "build", "main.sla" }, "build", 3);
    try std.testing.expect(!absent.no_cache);

    // The flag is plugin-consumed: it never reaches the host argv.
    var argv = std.array_list.Managed([]const u8).init(std.testing.allocator);
    defer argv.deinit();
    try plugin_cli.appendBackendStrippedPassthrough(&argv, &.{ "--no-cache", "-o", "app" });
    try std.testing.expectEqual(@as(usize, 2), argv.items.len);
    try std.testing.expectEqualStrings("-o", argv.items[0]);
    try std.testing.expectEqualStrings("app", argv.items[1]);
}

test "sla --json / --error-format=json flag parses before and after the source file" {
    // Before the source file: the pre-source parse consumes it.
    const before = try parseSlaCliOptionsFrom(&.{ "sa", "sla", "check", "--json", "main.sla" }, "check", 3);
    try std.testing.expect(before.json);
    try std.testing.expectEqualStrings("main.sla", before.source_file.?);

    const before_ef = try parseSlaCliOptionsFrom(&.{ "sa", "sla", "check", "--error-format=json", "main.sla" }, "check", 3);
    try std.testing.expect(before_ef.error_format_json);

    const before_ef_spaced = try parseSlaCliOptionsFrom(&.{ "sa", "sla", "check", "--error-format", "json", "main.sla" }, "check", 3);
    try std.testing.expect(before_ef_spaced.error_format_json);

    // After the source file: it lands in the passthrough, where the
    // command re-reads it via hasJsonArg / hasErrorFormatJsonArg.
    const after = try parseSlaCliOptionsFrom(&.{ "sa", "sla", "check", "main.sla", "--json" }, "check", 3);
    try std.testing.expect(!after.json);
    try std.testing.expect(hasJsonArg(&.{ "main.sla", "--json" }));
    try std.testing.expect(hasErrorFormatJsonArg(&.{ "main.sla", "--error-format=json" }));
    try std.testing.expect(hasErrorFormatJsonArg(&.{ "main.sla", "--error-format", "json" }));
    try std.testing.expect(!hasJsonArg(&.{"--release-fast"}));
    try std.testing.expect(!hasErrorFormatJsonArg(&.{ "--error-format", "text" }));

    // Absent everywhere: off.
    const absent = try parseSlaCliOptionsFrom(&.{ "sa", "sla", "check", "main.sla" }, "check", 3);
    try std.testing.expect(!absent.json);
    try std.testing.expect(!absent.error_format_json);

    // Other commands do not consume --json: it stays passthrough.
    const build = try parseSlaCliOptionsFrom(&.{ "sa", "sla", "build", "--json", "main.sla" }, "build", 3);
    try std.testing.expect(!build.json);
}

test "sla --no-cache bypasses a poisoned freshness gate entry" {
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const fixture =
        \\fn main() -> i32 {
        \\    return 3;
        \\};
        \\
    ;
    try tdir.writeFile(.{ .sub_path = "poison.sla", .data = fixture });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const out = "poison.sa";
    const first = (try compileSlaToSaStringWithOptions(allocator, "poison.sla", out, stderr_fw.writer(), .{})) orelse {
        try stderr_fw.writer().flush();
        std.debug.print("{s}", .{stderr_buf.items});
        return error.TestUnexpectedResult;
    };
    // A second compile must populate the freshness entry.
    const second = (try compileSlaToSaStringWithOptions(allocator, "poison.sla", out, stderr_fw.writer(), .{})) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings(first, second);

    // Poison every recorded fresh artifact: the gate serves artifact
    // bytes without re-hashing them, so a corrupted entry is served
    // verbatim to a plain compile.
    var fresh_names = std.array_list.Managed([]const u8).init(allocator);
    defer fresh_names.deinit();
    {
        var fresh_dir = try sio.cwd().openDir(".sla-cache/fresh", .{ .iterate = true });
        defer fresh_dir.close();
        var it = fresh_dir.iterate();
        while (try it.next()) |entry| {
            if (entry.kind != .file) continue;
            if (!std.mem.endsWith(u8, entry.name, ".bin")) continue;
            try fresh_names.append(try allocator.dupe(u8, entry.name));
        }
    }
    try std.testing.expect(fresh_names.items.len != 0);
    for (fresh_names.items) |name| {
        const path = try std.fmt.allocPrint(allocator, ".sla-cache/fresh/{s}", .{name});
        try sio.cwd().writeFile(.{ .sub_path = path, .data = "POISONED" });
    }

    const served = (try compileSlaToSaStringWithOptions(allocator, "poison.sla", out, stderr_fw.writer(), .{})) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("POISONED", served);

    // With --no-cache the poison is ignored: the result is a real
    // recompile, identical to a cold run with the cache deleted.
    const bypassed = (try compileSlaToSaStringWithOptions(allocator, "poison.sla", out, stderr_fw.writer(), .{ .no_cache = true })) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings(first, bypassed);

    // Cold run: drop every fresh entry and compile again.
    for (fresh_names.items) |name| {
        const bin_path = try std.fmt.allocPrint(allocator, ".sla-cache/fresh/{s}", .{name});
        sio.cwd().deleteFile(bin_path) catch {};
        const stem = name[0 .. name.len - ".bin".len];
        const json_path = try std.fmt.allocPrint(allocator, ".sla-cache/fresh/{s}.json", .{stem});
        sio.cwd().deleteFile(json_path) catch {};
    }
    const cold = (try compileSlaToSaStringWithOptions(allocator, "poison.sla", out, stderr_fw.writer(), .{})) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings(first, cold);
    try stderr_fw.writer().flush();
}

test "sla test-input compilers honor a pre-source --no-cache (face B)" {
    // Regression for DM 32996: `sa sla test --no-cache <file>` served a
    // poisoned freshness entry. The pre-source parse consumes the flag
    // into options.no_cache, so it never appears in extra_args — but the
    // test-input compilers only checked hasNoCacheArg(extra_args). The
    // handler now passes noCacheFor through the new no_cache parameter;
    // this test drives that parameter through both test-input compilers
    // against a poisoned local freshness entry (no host broker here, so
    // the local .sla-cache/fresh gate is the authority, as in the
    // poison test above).
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var tdir: sio.Dir = .{ .inner = tmp.dir };

    const fixture =
        \\fn main() -> i32 {
        \\    return 3;
        \\};
        \\
        \\@test "poison add"() {
        \\    if 1 + 2 != 3 {
        \\        panic(1);
        \\    };
        \\};
        \\
    ;
    try tdir.writeFile(.{ .sub_path = "poison.sla", .data = fixture });

    try tdir.setAsCwd();
    defer original_cwd.setAsCwd() catch {};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var stderr_buf = std.array_list.Managed(u8).init(std.testing.allocator);
    defer stderr_buf.deinit();
    var stderr_fw = sio.ForwardWriter(sio.ManagedWriter).init(sio.managedWriter(&stderr_buf));

    const readOutput = struct {
        fn read(alloc: std.mem.Allocator, path: []const u8) ![]u8 {
            return sio.cwd().readFileAlloc(alloc, path, 64 * 1024 * 1024);
        }
    }.read;
    const poisonFresh = struct {
        fn poison(alloc: std.mem.Allocator) !void {
            var fresh_dir = try sio.cwd().openDir(".sla-cache/fresh", .{ .iterate = true });
            defer fresh_dir.close();
            var it = fresh_dir.iterate();
            while (try it.next()) |entry| {
                if (entry.kind != .file) continue;
                if (!std.mem.endsWith(u8, entry.name, ".bin")) continue;
                const path = try std.fmt.allocPrint(alloc, ".sla-cache/fresh/{s}", .{entry.name});
                try sio.cwd().writeFile(.{ .sub_path = path, .data = "POISONED" });
            }
        }
    }.poison;

    // SA-text test input: populate, poison, then no_cache=false must
    // serve the poison while no_cache=true recompiles clean.
    const first = (try compileSlaSaTestInput(allocator, "poison.sla", stderr_fw.writer(), &.{}, false, false)) orelse return error.TestUnexpectedResult;
    const first_bytes = try readOutput(allocator, first.path);
    if (first.delete_after) sio.cwd().deleteFile(first.path) catch {};
    const second = (try compileSlaSaTestInput(allocator, "poison.sla", stderr_fw.writer(), &.{}, false, false)) orelse return error.TestUnexpectedResult;
    if (second.delete_after) sio.cwd().deleteFile(second.path) catch {};
    try poisonFresh(allocator);

    const served = (try compileSlaSaTestInput(allocator, "poison.sla", stderr_fw.writer(), &.{}, false, false)) orelse return error.TestUnexpectedResult;
    const served_bytes = try readOutput(allocator, served.path);
    if (served.delete_after) sio.cwd().deleteFile(served.path) catch {};
    try std.testing.expectEqualStrings("POISONED", served_bytes);

    const bypassed = (try compileSlaSaTestInput(allocator, "poison.sla", stderr_fw.writer(), &.{}, false, true)) orelse return error.TestUnexpectedResult;
    const bypassed_bytes = try readOutput(allocator, bypassed.path);
    if (bypassed.delete_after) sio.cwd().deleteFile(bypassed.path) catch {};
    try std.testing.expectEqualStrings(first_bytes, bypassed_bytes);

    // SAB test input: same gate, same fix, same discriminator.
    const sab_first = (try compileSlaSabTestInput(allocator, "poison.sla", stderr_fw.writer(), &.{}, false, false)) orelse return error.TestUnexpectedResult;
    const sab_first_bytes = try readOutput(allocator, sab_first.path);
    if (sab_first.delete_after) sio.cwd().deleteFile(sab_first.path) catch {};
    _ = (try compileSlaSabTestInput(allocator, "poison.sla", stderr_fw.writer(), &.{}, false, false)) orelse return error.TestUnexpectedResult;
    try poisonFresh(allocator);

    const sab_served = (try compileSlaSabTestInput(allocator, "poison.sla", stderr_fw.writer(), &.{}, false, false)) orelse return error.TestUnexpectedResult;
    const sab_served_bytes = try readOutput(allocator, sab_served.path);
    if (sab_served.delete_after) sio.cwd().deleteFile(sab_served.path) catch {};
    try std.testing.expectEqualStrings("POISONED", sab_served_bytes);

    const sab_bypassed = (try compileSlaSabTestInput(allocator, "poison.sla", stderr_fw.writer(), &.{}, false, true)) orelse return error.TestUnexpectedResult;
    const sab_bypassed_bytes = try readOutput(allocator, sab_bypassed.path);
    if (sab_bypassed.delete_after) sio.cwd().deleteFile(sab_bypassed.path) catch {};
    try std.testing.expectEqualSlices(u8, sab_first_bytes, sab_bypassed_bytes);
    try stderr_fw.writer().flush();
}

