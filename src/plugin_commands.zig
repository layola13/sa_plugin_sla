const std = @import("std");
const sio = @import("sio");
const ast = @import("ast.zig");
const parser_mod = @import("parser.zig");
const monomorphizer_mod = @import("monomorphizer.zig");
const type_checker_mod = @import("type_checker.zig");
const defer_desugar = @import("defer_desugar.zig");
const source_expand = @import("source_expand.zig");
const decl_materialize = @import("decl_materialize.zig");
const sci_bridge = @import("sci_bridge");
const plugin_api = @import("plugin_api");

const plugin_cli = @import("plugin_cli.zig");
const plugin_file_lint = @import("plugin_file_lint.zig");
const plugin_sab_paths = @import("plugin_sab_paths.zig");
const plugin_imports = @import("plugin_imports.zig");
const host_paths = @import("host_paths.zig");
const plugin_import_expand = @import("plugin_import_expand.zig");
const plugin_module_table = @import("plugin_module_table.zig");
const plugin_compile = @import("plugin_compile.zig");
const plugin_compile_options = @import("plugin_compile_options.zig");

const ResolvedImport = plugin_imports.ResolvedImport;
const SlaModuleTable = plugin_module_table.SlaModuleTable;
const SlaResolvedImportGroup = plugin_module_table.SlaResolvedImportGroup;
const appendDefaultJobsAuto = plugin_cli.appendDefaultJobsAuto;
const appendCompiledSaTestPassthrough = plugin_cli.appendCompiledSaTestPassthrough;
const resolveSaExecutable = host_paths.resolveSaExecutable;
const appendSabWorkspacePassthrough = plugin_sab_paths.appendSabWorkspacePassthrough;
const compileSlaFileToSabWithOptions = plugin_compile.compileSlaFileToSabWithOptions;
const compileSlaSaTestInput = plugin_compile.compileSlaSaTestInput;
const compileSlaSabTestInput = plugin_compile.compileSlaSabTestInput;
const compileSlaToSaStringWithOptions = plugin_compile.compileSlaToSaStringWithOptions;
const defaultOutputPath = plugin_sab_paths.defaultOutputPath;
const expandSlaImportsWithModuleTable = plugin_import_expand.expandSlaImportsWithModuleTable;
const hasEmitSabArg = plugin_sab_paths.hasEmitSabArg;
const isHelpArg = plugin_cli.isHelpArg;
const loadImportedContractsFromResolvedImports = plugin_import_expand.loadImportedContractsFromResolvedImports;
const managedSabPath = plugin_sab_paths.managedSabPath;
const parseOutFileArg = plugin_sab_paths.parseOutFileArg;
const parseSabOutFileArg = plugin_sab_paths.parseSabOutFileArg;
const parseSlaCliOptions = plugin_cli.parseSlaCliOptions;
const parseSlaCliOptionsFrom = plugin_cli.parseSlaCliOptionsFrom;
const parseTestBackendFromArgs = plugin_cli.parseTestBackendFromArgs;
const hasNoCacheArg = plugin_cli.hasNoCacheArg;
const hasJsonArg = plugin_cli.hasJsonArg;
const hasErrorFormatJsonArg = plugin_cli.hasErrorFormatJsonArg;
const hasNoIncrementalArg = plugin_cli.hasNoIncrementalArg;
const TestBackend = plugin_cli.TestBackend;
const effectiveTestBackend = plugin_cli.effectiveTestBackend;
const appendBackendStrippedPassthrough = plugin_cli.appendBackendStrippedPassthrough;
const registerImportedFunctionAliasesFromResolvedImports = plugin_import_expand.registerImportedFunctionAliasesFromResolvedImports;
const resolveSlaInputFile = plugin_compile.resolveSlaInputFile;
const resolveWorkspaceSourcePath = plugin_compile.resolveWorkspaceSourcePath;
const runSlaInitCommand = plugin_cli.runSlaInitCommand;
const runSlaSkillsCommand = plugin_cli.runSlaSkillsCommand;
const runSlaStabilityCommand = plugin_cli.runSlaStabilityCommand;
const saTestFilterFromArgs = plugin_cli.saTestFilterFromArgs;
const testFilterSelectsNoTests = plugin_compile.testFilterSelectsNoTests;
const writeCommandHelp = plugin_cli.writeCommandHelp;
const writeEmptyTestResult = plugin_compile_options.writeEmptyTestResult;
const writeManagedSab = plugin_sab_paths.writeManagedSab;
const writeSabFile = plugin_sab_paths.writeSabFile;

fn buildExeCompileOptions() plugin_compile_options.SlaCompileOptions {
    // Keep the full typed program for executable SAB generation. Entry-point
    // pruning can discard associated constructors that direct lowerers resolve
    // by type (for example `RwLock::new` and `mpsc::channel`).
    return .{
        .load_reachable_imported_bodies_from_registry = true,
    };
}

/// `--no-cache` for one invocation: the pre-source parse plus any
/// post-source occurrence (users write flags after the file, where
/// they land in the host passthrough).
fn noCacheFor(options: plugin_cli.SlaCliOptions, extra_args: []const []const u8) bool {
    return options.no_cache or hasNoCacheArg(extra_args);
}

/// `--json` / `--error-format=json` for one invocation: the
/// pre-source parse plus any post-source occurrence (users write
/// flags after the file, where they land in the host passthrough).
fn jsonErrorsFor(options: plugin_cli.SlaCliOptions, extra_args: []const []const u8) bool {
    return options.json or options.error_format_json or hasJsonArg(extra_args) or hasErrorFormatJsonArg(extra_args);
}

fn writeCheckJson(
    allocator: std.mem.Allocator,
    stderr: *std.Io.Writer,
    file: []const u8,
    err: anyerror,
    message: []const u8,
    line: ?usize,
    column: ?usize,
) !void {
    const diag = .{
        .code = @errorName(err),
        .message = message,
        .file = file,
        .line = line,
        .column = column,
    };
    const json_bytes = try std.json.Stringify.valueAlloc(allocator, diag, .{});
    defer allocator.free(json_bytes);
    try stderr.writeAll(json_bytes);
    try stderr.writeByte('\n');
}

fn reportMissingCheckImport(
    allocator: std.mem.Allocator,
    stderr: *std.Io.Writer,
    file: []const u8,
    missing: []const u8,
    json: bool,
) !void {
    const prefix = "Import Error: failed to resolve @import modules: FileNotFound: ";
    if (!json) return stderr.print(prefix ++ "{s}\n", .{missing});
    // Prescan records an import path, not a location in the checked file.
    const message = try std.mem.concat(allocator, u8, &.{ prefix, missing });
    defer allocator.free(message);
    try writeCheckJson(allocator, stderr, file, error.FileNotFound, message, null, null);
}

/// Pass the cache-off intent to the host build/test subprocess: the
/// host spelling is `--no-incremental`. Skipped when the user already
/// passed it, so the flag is never duplicated.
fn appendHostNoIncremental(argv: *std.array_list.Managed([]const u8), extra_args: []const []const u8, no_cache: bool) !void {
    if (no_cache and !hasNoIncrementalArg(extra_args)) try argv.append("--no-incremental");
}

fn buildWasmCompileOptions() plugin_compile_options.SlaCompileOptions {
    // wasm has no stack switching: goroutine programs are compiled
    // through the cooperative CPS/state-machine lowering and the
    // cooperative runtime (sa_task_coop.zig). Other targets keep
    // the native lowering untouched.
    var options = buildExeCompileOptions();
    options.goroutine_coop = true;
    // Conditional declarations materialize to the wasm32 variant, so the
    // SAB handed to `sa build-wasm` carries wasm32-width extern decls.
    options.decl_target = .wasm32;
    return options;
}

/// The intermediate artifact a host build command consumes for
/// `file`: the sibling SA text by default (the placement `sla
/// build` and the host frontend routing already use), or the
/// managed SAB when the SAB route was explicitly requested with
/// `--test-backend sab`. `--emit-sab` keeps its meaning on both
/// routes: a sibling .sab artifact is also written (on the text
/// route it takes an additional SAB compile, mirroring
/// `compileSlaSaTestInput`). Returns the intermediate path, or
/// null after the compile error has been printed.
fn compileBuildIntermediate(
    allocator: std.mem.Allocator,
    file: []const u8,
    stderr: *std.Io.Writer,
    compile_options: plugin_compile_options.SlaCompileOptions,
    backend: TestBackend,
    emit_sab_file: bool,
) !?[]const u8 {
    if (effectiveTestBackend(backend) == .sab) {
        const sab_out = try managedSabPath(allocator, file);
        const sab_bytes = (try compileSlaFileToSabWithOptions(allocator, file, sab_out, stderr, compile_options)) orelse return null;
        if (!try writeSabFile(allocator, sab_out, sab_bytes, stderr)) return null;
        if (emit_sab_file) {
            if (!try writeSiblingSabFromBytes(allocator, file, sab_bytes, stderr)) return null;
        }
        return sab_out;
    }
    const sa_out = try defaultOutputPath(allocator, file, ".sla", ".sa");
    const sa_code = (try compileSlaToSaStringWithOptions(allocator, file, sa_out, stderr, compile_options)) orelse return null;
    sio.cwd().writeFile(.{ .sub_path = sa_out, .data = sa_code }) catch |err| {
        try stderr.print("File Error: failed to write {s}: {}\n", .{ sa_out, err });
        return null;
    };
    if (emit_sab_file) {
        const sab_bytes = (try compileSlaFileToSabWithOptions(allocator, file, sa_out, stderr, compile_options)) orelse return null;
        if (!try writeSiblingSabFromBytes(allocator, file, sab_bytes, stderr)) return null;
    }
    return sa_out;
}

fn writeSiblingSabFromBytes(
    allocator: std.mem.Allocator,
    file: []const u8,
    sab_bytes: []const u8,
    stderr: *std.Io.Writer,
) !bool {
    const sab_out = try defaultOutputPath(allocator, file, ".sla", ".sab");
    return try writeSabFile(allocator, sab_out, sab_bytes, stderr);
}

fn runSabBuildCommand(
    args: []const []const u8,
    option_start: usize,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
) !u8 {
    const options = parseSlaCliOptionsFrom(args, "sab build", option_start) catch {
        try writeCommandHelp(stderr, "sab build");
        return 1;
    };
    if (options.help_requested) {
        try writeCommandHelp(stderr, "sab build");
        return 0;
    }

    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const file = (try resolveSlaInputFile(allocator, stderr, options)) orelse return 1;
    const extra_args = args[options.passthrough_start..];
    const managed_out = try managedSabPath(allocator, file);
    const sab_bytes = (try compileSlaFileToSabWithOptions(allocator, file, managed_out, stderr, .{ .no_cache = noCacheFor(options, extra_args) })) orelse return 1;
    const managed_path = (try writeManagedSab(allocator, file, sab_bytes, stderr)) orelse return 1;

    if (parseOutFileArg(args, option_start)) |final_out| {
        if (!try writeSabFile(allocator, final_out, sab_bytes, stderr)) return 1;
        try stdout.print("Sla Compiler: Successfully compiled {s} to SAB {s} (managed cache {s}).\n", .{ file, final_out, managed_path });
    } else {
        try stdout.print("Sla Compiler: Successfully compiled {s} to managed SAB {s}.\n", .{ file, managed_path });
    }
    return 0;
}

fn runSabWorkspaceCommand(
    args: []const []const u8,
    option_start: usize,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
) !u8 {
    _ = stdout;
    const options = parseSlaCliOptionsFrom(args, "sab workspace", option_start) catch {
        try writeCommandHelp(stderr, "sab workspace");
        return 1;
    };
    if (options.help_requested) {
        try writeCommandHelp(stderr, "sab workspace");
        return 0;
    }
    if (options.source_file != null) {
        try stderr.writeAll("Error: sla sab workspace does not accept a source file argument; run it from a workspace root or member directory\n");
        return 1;
    }

    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const file = (try resolveWorkspaceSourcePath(allocator, stderr, options.package_name)) orelse return 1;
    const extra_args = args[options.passthrough_start..];
    const no_cache = noCacheFor(options, extra_args);
    var compile_options = buildExeCompileOptions();
    compile_options.no_cache = no_cache;
    const managed_out = try managedSabPath(allocator, file);
    const sab_bytes = (try compileSlaFileToSabWithOptions(allocator, file, managed_out, stderr, compile_options)) orelse return 1;
    const managed_path = (try writeManagedSab(allocator, file, sab_bytes, stderr)) orelse return 1;

    if (parseSabOutFileArg(args, option_start)) |sab_out| {
        if (!try writeSabFile(allocator, sab_out, sab_bytes, stderr)) return 1;
    }
    if (options.emit_sab_file or hasEmitSabArg(args, option_start)) {
        if (!try writeSiblingSabFromBytes(allocator, file, sab_bytes, stderr)) return 1;
    }

    var argv = std.array_list.Managed([]const u8).init(allocator);
    try argv.append(resolveSaExecutable(allocator));
    try argv.append("build-exe");
    try argv.append(managed_path);
    try appendSabWorkspacePassthrough(&argv, extra_args);
    try appendHostNoIncremental(&argv, extra_args, no_cache);

    var child = sio.Child.init(argv.items, allocator);
    const term = child.spawnAndWait() catch |err| {
        try stderr.print("Error: failed to run 'sa build-exe' for SAB workspace output: {}\n", .{err});
        return 1;
    };
    return switch (term) {
        .exited => |code| code,
        else => 1,
    };
}

fn runSabDisasmCommand(
    args: []const []const u8,
    option_start: usize,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
) !u8 {
    if (option_start >= args.len or isHelpArg(args[option_start])) {
        try writeCommandHelp(stderr, "sab disasm");
        return if (option_start < args.len) 0 else 1;
    }
    // `sab disasm` reads an existing .sab file and compiles nothing,
    // so --no-cache has no meaning here: reject it loudly instead of
    // silently ignoring it.
    if (hasNoCacheArg(args[option_start..])) {
        try stderr.writeAll("Error: --no-cache only applies to commands that compile; sab disasm reads an existing .sab file and uses no cache\n");
        try writeCommandHelp(stderr, "sab disasm");
        return 1;
    }

    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const file = args[option_start];
    const out_file = parseOutFileArg(args, option_start + 1);

    const sab_bytes = sio.cwd().readFileAlloc(allocator, file, 16 * 1024 * 1024) catch |err| {
        try stderr.print("SAB Error: failed to read {s}: {}\n", .{ file, err });
        return 1;
    };

    const text = sci_bridge.disasmSabAlloc(allocator, sab_bytes) catch |err| {
        try stderr.print("SAB Error: failed to disassemble {s}: {}\n", .{ file, err });
        return 1;
    };

    if (out_file) |path| {
        sio.cwd().writeFile(.{ .sub_path = path, .data = text }) catch |err| {
            try stderr.print("File Error: failed to write {s}: {}\n", .{ path, err });
            return 1;
        };
        try stdout.print("Disassembled {s} to {s}\n", .{ file, path });
    } else {
        try stdout.writeAll(text);
    }
    return 0;
}

fn runSabCommand(
    args: []const []const u8,
    subcommand_index: usize,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
) !u8 {
    if (subcommand_index >= args.len or isHelpArg(args[subcommand_index])) {
        try writeCommandHelp(stderr, "sab");
        return if (subcommand_index < args.len) 0 else 1;
    }
    const subcmd = args[subcommand_index];
    const option_start = subcommand_index + 1;
    if (std.mem.eql(u8, subcmd, "build")) return try runSabBuildCommand(args, option_start, stdout, stderr);
    if (std.mem.eql(u8, subcmd, "workspace")) return try runSabWorkspaceCommand(args, option_start, stdout, stderr);
    if (std.mem.eql(u8, subcmd, "disasm")) return try runSabDisasmCommand(args, option_start, stdout, stderr);
    try stderr.print("Unknown sla sab command: {s}\n", .{subcmd});
    try writeCommandHelp(stderr, "sab");
    return 1;
}

pub fn runSlaCommandImpl(
    ctx: *const plugin_api.Context,
    args: []const []const u8,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
) !?u8 {
    if (args.len < 2) return null;
    if (std.mem.eql(u8, args[1], "slab")) {
        return try runSabCommand(args, 2, stdout, stderr);
    }
    if (!std.mem.eql(u8, args[1], "sla")) return null;
    if (args.len < 3) {
        try stderr.writeAll("usage: sa sla <command> [options]\n");
        return 1;
    }
    const cmd = args[2];
    if (std.mem.eql(u8, cmd, "help")) {
        try stderr.writeAll("usage: sla <command> [options]\n");
        try stderr.writeAll("       sa sla <command> [options]\n\n");
        try stderr.writeAll("Commands:\n");
        try stderr.writeAll("  init       [path]\n");
        try stderr.writeAll("  skills     [--json]\n");
        try stderr.writeAll("  stability  schema|verify ...\n");
        try stderr.writeAll("  build      [file] [-p <package>] [--out <file>]\n");
        try stderr.writeAll("  build-workspace [-p <package>] [--test-backend auto|sab|sa] [sa-build-exe args]\n");
        try stderr.writeAll("  build-exe  [file] [-p <package>] [--test-backend auto|sab|sa] [sa-build-exe args]\n");
        try stderr.writeAll("  build-wasm [file] [-p <package>] [--test-backend auto|sab|sa] [sa-build-wasm args]\n");
        try stderr.writeAll("  build-js   [file] [-p <package>] [--test-backend auto|sab|sa] [sa-build-js args]\n");
        try stderr.writeAll("  build-c    [file] [-p <package>] [--test-backend auto|sab|sa] [sa-build-c args]\n");
        try stderr.writeAll("  sab build  [file] [-p <package>] [--out <file.sab>]\n");
        try stderr.writeAll("  sab workspace [-p <package>] [--sab-out <file.sab>] [sa-build-exe args]\n");
        try stderr.writeAll("  sab disasm <file.sab> [--out <file.sa>]\n");
        try stderr.writeAll("  slab build|workspace|disasm ...    Short alias\n");
        try stderr.writeAll("  check      [file] [-p <package>]\n");
        try stderr.writeAll("  test       [file] [-p <package>] [--test-backend auto|sab|sa] [sa-test args]\n");
        try stderr.writeAll("  lint       <file-or-dir>... [--strict] [--max-lines <N>]\n");
        try stderr.writeAll("\nCaching:\n");
        try stderr.writeAll("  Frontend output is reused from the host frontend cache and .sla-cache,\n");
        try stderr.writeAll("  on by default. Set SLA_NO_FRESHNESS_CACHE=1 to bypass the freshness\n");
        try stderr.writeAll("  gate, or delete .sla-cache (or run `sa cache clean --all`) for a cold run.\n");
        try stderr.writeAll("  Pass --no-cache to any compiling sa sla command to bypass every cache\n");
        try stderr.writeAll("  for one run; host builds also get --no-incremental.\n");
        return 0;
    }
    if (std.mem.eql(u8, cmd, "init")) {
        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        return try runSlaInitCommand(arena.allocator(), args, 3, stdout, stderr);
    }
    if (std.mem.eql(u8, cmd, "skills")) {
        return try runSlaSkillsCommand(args, 3, stdout, stderr, ctx.json_mode);
    }
    if (std.mem.eql(u8, cmd, "stability")) {
        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        return try runSlaStabilityCommand(arena.allocator(), args, 3, stdout, stderr, ctx.json_mode);
    }
    if (std.mem.eql(u8, cmd, "lint")) {
        // Standalone lint entry point. Never invoked from the compile path.
        // Use the page allocator (not an arena): large corpus sweeps must
        // release each file's buffers as they are scanned.
        const allocator = std.heap.page_allocator;
        var options = plugin_file_lint.parseArgs(allocator, args[3..], stderr) catch |err| {
            if (err == error.InvalidLintSpec) return 1;
            return err;
        };
        defer options.deinit(allocator);
        if (options.help) {
            try writeCommandHelp(stderr, "lint");
            return 0;
        }
        return try plugin_file_lint.run(allocator, &options, stdout, stderr);
    }
    if (std.mem.eql(u8, cmd, "sab")) {
        return try runSabCommand(args, 3, stdout, stderr);
    }
    if (std.mem.eql(u8, cmd, "build")) {
        const options = parseSlaCliOptions(args, cmd) catch {
            try writeCommandHelp(stderr, cmd);
            return 1;
        };
        if (options.help_requested) {
            try writeCommandHelp(stderr, cmd);
            return 0;
        }

        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        const allocator = arena.allocator();

        const file = (try resolveSlaInputFile(allocator, stderr, options)) orelse return 1;

        var out_file: ?[]const u8 = null;
        var idx: usize = options.passthrough_start;
        while (idx < args.len) : (idx += 1) {
            if (std.mem.eql(u8, args[idx], "--out") or std.mem.eql(u8, args[idx], "-o")) {
                if (idx + 1 < args.len) {
                    out_file = args[idx + 1];
                    idx += 1;
                }
            }
        }

        const final_out = out_file orelse blk: {
            if (std.mem.endsWith(u8, file, ".sla")) {
                const base = file[0 .. file.len - 4];
                break :blk try std.fmt.allocPrint(allocator, "{s}.sa", .{base});
            } else {
                break :blk try std.fmt.allocPrint(allocator, "{s}.sa", .{file});
            }
        };

        const extra_args = args[options.passthrough_start..];
        const sa_code = (try compileSlaToSaStringWithOptions(allocator, file, final_out, stderr, .{ .no_cache = noCacheFor(options, extra_args) })) orelse return 1;

        sio.cwd().writeFile(.{ .sub_path = final_out, .data = sa_code }) catch |err| {
            try stderr.print("File Error: failed to write output {s}: {}\n", .{ final_out, err });
            return 1;
        };

        try stdout.print("Sla Compiler: Successfully compiled {s} to {s}.\n", .{ file, final_out });
        return 0;
    } else if (std.mem.eql(u8, cmd, "build-exe")) {
        const options = parseSlaCliOptions(args, cmd) catch {
            try writeCommandHelp(stderr, cmd);
            return 1;
        };
        if (options.help_requested) {
            try writeCommandHelp(stderr, cmd);
            return 0;
        }

        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        const allocator = arena.allocator();

        const file = (try resolveSlaInputFile(allocator, stderr, options)) orelse return 1;
        const extra_args = args[options.passthrough_start..];

        const backend = parseTestBackendFromArgs(extra_args, options.test_backend) catch {
            try writeCommandHelp(stderr, cmd);
            return 1;
        };
        const no_cache = noCacheFor(options, extra_args);
        var compile_options = buildExeCompileOptions();
        compile_options.no_cache = no_cache;
        const intermediate = (try compileBuildIntermediate(allocator, file, stderr, compile_options, backend, options.emit_sab_file)) orelse return 1;

        var argv = std.array_list.Managed([]const u8).init(allocator);
        try argv.append(resolveSaExecutable(allocator));
        try argv.append("build-exe");
        try argv.append(intermediate);
        appendBackendStrippedPassthrough(&argv, extra_args) catch {
            try writeCommandHelp(stderr, cmd);
            return 1;
        };
        try appendHostNoIncremental(&argv, extra_args, no_cache);
        try appendDefaultJobsAuto(&argv, extra_args);

        var child = sio.Child.init(argv.items, allocator);
        const term = child.spawnAndWait() catch |err| {
            try stderr.print("Error: failed to run 'sa build-exe': {}\n", .{err});
            return 1;
        };
        return switch (term) {
            .exited => |code| code,
            else => 1,
        };
    } else if (std.mem.eql(u8, cmd, "build-wasm") or std.mem.eql(u8, cmd, "build-js") or std.mem.eql(u8, cmd, "build-c")) {
        const sa_sub = if (std.mem.eql(u8, cmd, "build-wasm"))
            "build-wasm"
        else if (std.mem.eql(u8, cmd, "build-js"))
            "build-js"
        else
            "build-c";
        const options = parseSlaCliOptions(args, cmd) catch {
            try writeCommandHelp(stderr, cmd);
            return 1;
        };
        if (options.help_requested) {
            try writeCommandHelp(stderr, cmd);
            return 0;
        }

        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        const allocator = arena.allocator();

        const file = (try resolveSlaInputFile(allocator, stderr, options)) orelse return 1;
        const extra_args = args[options.passthrough_start..];

        var compile_options = if (std.mem.eql(u8, cmd, "build-wasm")) buildWasmCompileOptions() else buildExeCompileOptions();
        const backend = parseTestBackendFromArgs(extra_args, options.test_backend) catch {
            try writeCommandHelp(stderr, cmd);
            return 1;
        };
        const no_cache = noCacheFor(options, extra_args);
        compile_options.no_cache = no_cache;
        const intermediate = (try compileBuildIntermediate(allocator, file, stderr, compile_options, backend, options.emit_sab_file)) orelse return 1;

        var argv = std.array_list.Managed([]const u8).init(allocator);
        try argv.append(resolveSaExecutable(allocator));
        try argv.append(sa_sub);
        try argv.append(intermediate);
        appendBackendStrippedPassthrough(&argv, extra_args) catch {
            try writeCommandHelp(stderr, cmd);
            return 1;
        };
        try appendHostNoIncremental(&argv, extra_args, no_cache);
        try appendDefaultJobsAuto(&argv, extra_args);

        var child = sio.Child.init(argv.items, allocator);
        const term = child.spawnAndWait() catch |err| {
            try stderr.print("Error: failed to run 'sa {s}': {}\n", .{ sa_sub, err });
            return 1;
        };
        return switch (term) {
            .exited => |code| code,
            else => 1,
        };
    } else if (std.mem.eql(u8, cmd, "build-workspace")) {
        const options = parseSlaCliOptions(args, cmd) catch {
            try writeCommandHelp(stderr, cmd);
            return 1;
        };
        if (options.help_requested) {
            try writeCommandHelp(stderr, cmd);
            return 0;
        }

        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        const allocator = arena.allocator();

        if (options.source_file != null) {
            try stderr.writeAll("Error: sla build-workspace does not accept a source file argument; run it from a workspace root or member directory\n");
            return 1;
        }

        const file = (try resolveWorkspaceSourcePath(allocator, stderr, options.package_name)) orelse return 1;
        const extra_args = args[options.passthrough_start..];

        const backend = parseTestBackendFromArgs(extra_args, options.test_backend) catch {
            try writeCommandHelp(stderr, cmd);
            return 1;
        };
        const no_cache = noCacheFor(options, extra_args);
        var compile_options = buildExeCompileOptions();
        compile_options.no_cache = no_cache;
        const intermediate = (try compileBuildIntermediate(allocator, file, stderr, compile_options, backend, options.emit_sab_file)) orelse return 1;

        var argv = std.array_list.Managed([]const u8).init(allocator);
        try argv.append(resolveSaExecutable(allocator));
        try argv.append("build-exe");
        try argv.append(intermediate);
        appendBackendStrippedPassthrough(&argv, extra_args) catch {
            try writeCommandHelp(stderr, cmd);
            return 1;
        };
        try appendHostNoIncremental(&argv, extra_args, no_cache);
        try appendDefaultJobsAuto(&argv, extra_args);

        var child = sio.Child.init(argv.items, allocator);
        const term = child.spawnAndWait() catch |err| {
            try stderr.print("Error: failed to run 'sa build-exe': {}\n", .{err});
            return 1;
        };
        return switch (term) {
            .exited => |code| code,
            else => 1,
        };
    } else if (std.mem.eql(u8, cmd, "check")) {
        const options = parseSlaCliOptions(args, cmd) catch {
            try writeCommandHelp(stderr, cmd);
            return 1;
        };
        if (options.help_requested) {
            try writeCommandHelp(stderr, cmd);
            return 0;
        }

        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        const allocator = arena.allocator();

        const file = (try resolveSlaInputFile(allocator, stderr, options)) orelse return 1;
        const profile = plugin_compile_options.slaProfileEnabled(allocator);
        var stage_start = sio.nanoTimestamp();

        const raw_content = sio.cwd().readFileAlloc(allocator, file, 16 * 1024 * 1024) catch |err| {
            try stderr.print("Error: failed to read file {s}: {}\n", .{ file, err });
            return 1;
        };
        plugin_compile_options.slaProfileStage(stderr, profile, "check read source", stage_start);

        // `sla check` validates the native materialization of
        // target-conditional declarations (C-upper); target builds
        // materialize their own variant at compile time.
        stage_start = sio.nanoTimestamp();
        const content = decl_materialize.materialize(allocator, raw_content, .native) catch |err| {
            try stderr.print("Target Declaration Error: failed to materialize target-conditional declarations in {s}: {}\n", .{ file, err });
            return 1;
        };
        plugin_compile_options.slaProfileStage(stderr, profile, "check decl materialize", stage_start);

        stage_start = sio.nanoTimestamp();
        const expanded_content = source_expand.expandForModulePath(allocator, file, content) catch |err| {
            try stderr.print("Macro Expansion Error: failed to expand tuple templates in {s}: {}\n", .{ file, err });
            return 1;
        };
        plugin_compile_options.slaProfileStage(stderr, profile, "check source expand", stage_start);

        const json_diagnostics = jsonErrorsFor(options, args[options.passthrough_start..]);

        stage_start = sio.nanoTimestamp();
        const sla_base_dir = std.fs.path.dirname(file) orelse ".";
        var p = parser_mod.Parser.initWithDirAndOptions(allocator, expanded_content, sla_base_dir, .{
            .parse_test_bodies = false,
        });
        const prog = p.parseProgram() catch |err| {
            if (p.prescan_import_failure) |failed_import| {
                try reportMissingCheckImport(allocator, stderr, file, failed_import, json_diagnostics);
                return 1;
            }
            try p.printDiagnostic(stderr, file, err);
            return 1;
        };
        plugin_compile_options.slaProfileStage(stderr, profile, "check parse", stage_start);

        stage_start = sio.nanoTimestamp();
        var primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
        var import_modules = SlaModuleTable.initWithParserOptions(allocator, .{
            .parse_function_bodies = false,
            .parse_test_bodies = false,
            .prescan_sla_import_types = false,
        });
        // Check include_all never materializes imported bodies; skip span capture.
        import_modules.capture_body_spans = false;
        defer import_modules.deinit();
        var root_import_groups = std.array_list.Managed(SlaResolvedImportGroup).init(allocator);
        defer root_import_groups.deinit();
        var contract_imports = std.array_list.Managed(ResolvedImport).init(allocator);
        defer contract_imports.deinit();
        const expanded_prog = expandSlaImportsWithModuleTable(allocator, prog, file, &primary_decls, .{
            .imported_bodies_decl_only = true,
            .include_all_imported_decls = true,
            .no_cache = noCacheFor(options, args[options.passthrough_start..]),
        }, &import_modules, &root_import_groups, &contract_imports) catch |err| {
            if (p.prescan_import_failure) |failed_import| {
                try reportMissingCheckImport(allocator, stderr, file, failed_import, json_diagnostics);
                return 1;
            }
            try stderr.print("Import Error: failed to expand @import SLA sources: {}\n", .{err});
            return 1;
        };
        plugin_compile_options.slaProfileStage(stderr, profile, "check import expand", stage_start);

        // Goroutine syntax batch: same defer desugar as the main
        // frontend, before monomorphization.
        var check_defer_desugarer = defer_desugar.Desugarer.init(allocator);
        check_defer_desugarer.text_exits = true;
        check_defer_desugarer.desugarProgram(expanded_prog) catch |err| {
            try stderr.print("Defer Desugar Error: {s} ({})\n", .{ check_defer_desugarer.errorMessage(), err });
            return 1;
        };

        stage_start = sio.nanoTimestamp();
        var mono = monomorphizer_mod.Monomorphizer.init(allocator);
        defer mono.deinit();
        var specialized_primary_decls = std.AutoHashMap(*const ast.Node, void).init(allocator);
        const specialized_prog = mono.monomorphize(expanded_prog, &primary_decls, &specialized_primary_decls) catch |err| {
            if (err == error.GenericOverloadConflict) {
                if (mono.genericOverloadConflictName()) |name| {
                    try stderr.print("Monomorphization Error: generic function `{s}` shares its name with another function declaration; generic templates do not participate in overloading, so a name with a generic template must stand alone (error.GenericOverloadConflict)\n", .{name});
                } else {
                    try stderr.print("Monomorphization Error: generic function name conflicts with another function declaration (generic templates do not participate in overloading) (error.GenericOverloadConflict)\n", .{});
                }
            } else if (err == error.TemplateNotFound) {
                if (mono.missingTemplateName()) |name| {
                    try stderr.print("Monomorphization Error: failed to specialize generics: {}: {s}\n", .{ err, name });
                } else {
                    try stderr.print("Monomorphization Error: failed to specialize generics: {}\n", .{err});
                }
            } else {
                try stderr.print("Monomorphization Error: failed to specialize generics: {}\n", .{err});
            }
            return 1;
        };
        plugin_compile_options.slaProfileStage(stderr, profile, "check monomorphize", stage_start);

        stage_start = sio.nanoTimestamp();
        var tc = type_checker_mod.TypeChecker.init(allocator);
        tc.check_text_outputs = true;
        defer tc.deinit();

        loadImportedContractsFromResolvedImports(&tc, allocator, contract_imports.items, noCacheFor(options, args[options.passthrough_start..])) catch |err| {
            try stderr.print("Import Error: failed to load @import contracts: {}\n", .{err});
            return 1;
        };
        plugin_compile_options.slaProfileStage(stderr, profile, "check load contracts", stage_start);

        stage_start = sio.nanoTimestamp();
        registerImportedFunctionAliasesFromResolvedImports(&tc, allocator, root_import_groups.items, &import_modules) catch |err| {
            try stderr.print("Import Error: failed to register @import function aliases: {}\n", .{err});
            return 1;
        };
        plugin_compile_options.slaProfileStage(stderr, profile, "check import aliases", stage_start);

        stage_start = sio.nanoTimestamp();
        tc.checkProgram(specialized_prog) catch |err| {
            // 109b: print the recorded error location (byte offsets in the
            // expanded source) as file:line:column when it is in range;
            // otherwise keep the location-less form.
            var line: ?usize = null;
            var column: ?usize = null;
            if (tc.last_error_loc) |loc| {
                if (loc.start < expanded_content.len) {
                    const pos = p.sourcePos(loc.start);
                    line = pos.line;
                    column = pos.column;
                }
            }
            if (json_diagnostics) {
                try writeCheckJson(allocator, stderr, file, err, tc.last_error, line, column);
            } else if (line) |ln| {
                try stderr.print("Type Check Error: failed to verify types: {s} ({}) at {s}:{}:{}\n", .{ tc.last_error, err, file, ln, column.? });
            } else {
                try stderr.print("Type Check Error: failed to verify types: {s} ({})\n", .{ tc.last_error, err });
            }
            return 1;
        };
        plugin_compile_options.slaProfileStage(stderr, profile, "check type check", stage_start);

        if (jsonErrorsFor(options, args[options.passthrough_start..])) {
            const ok = .{ .ok = true, .file = file };
            const json_bytes = try std.json.Stringify.valueAlloc(allocator, ok, .{});
            defer allocator.free(json_bytes);
            try stdout.writeAll(json_bytes);
            try stdout.writeByte('\n');
        } else {
            try stdout.print("Sla Compiler: Successfully parsed and verified syntax and types of {s}.\n", .{file});
        }
        return 0;
    } else if (std.mem.eql(u8, cmd, "test")) {
        const options = parseSlaCliOptions(args, cmd) catch {
            try writeCommandHelp(stderr, cmd);
            return 1;
        };
        if (options.help_requested) {
            try writeCommandHelp(stderr, cmd);
            return 0;
        }

        const allocator = std.heap.smp_allocator;

        const file = (try resolveSlaInputFile(allocator, stderr, options)) orelse return 1;
        const extra_args = args[options.passthrough_start..];
        const backend = parseTestBackendFromArgs(extra_args, options.test_backend) catch {
            try writeCommandHelp(stderr, cmd);
            return 1;
        };

        const test_filter = saTestFilterFromArgs(extra_args);
        if ((try testFilterSelectsNoTests(allocator, file, test_filter, stderr)) orelse false) {
            try writeEmptyTestResult(stdout);
            return 0;
        }

        const test_input = if (effectiveTestBackend(backend) == .sab)
            (try compileSlaSabTestInput(allocator, file, stderr, extra_args, options.emit_sab_file, noCacheFor(options, extra_args))) orelse return 1
        else
            (try compileSlaSaTestInput(allocator, file, stderr, extra_args, options.emit_sab_file, noCacheFor(options, extra_args))) orelse return 1;
        defer {
            if (test_input.delete_after) sio.cwd().deleteFile(test_input.path) catch {};
        }

        var argv = std.array_list.Managed([]const u8).init(allocator);
        try argv.append(resolveSaExecutable(allocator));
        try argv.append("test");
        try argv.append(test_input.path);
        appendCompiledSaTestPassthrough(&argv, extra_args) catch {
            try writeCommandHelp(stderr, cmd);
            return 1;
        };
        try appendHostNoIncremental(&argv, extra_args, noCacheFor(options, extra_args));

        var child = sio.Child.init(argv.items, allocator);
        const term = child.spawnAndWait() catch |err| {
            try stderr.print("Error: failed to run 'sa test': {}\n", .{err});
            return 1;
        };
        return switch (term) {
            .exited => |code| code,
            else => 1,
        };
    } else {
        try stderr.print("Unknown sla command: {s}\n", .{cmd});
        return 1;
    }
}
