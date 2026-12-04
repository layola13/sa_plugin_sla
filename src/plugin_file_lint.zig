//! Official source-file line-count lint (`sa sla lint`).
//!
//! This is a standalone lint entry point: it is never wired into the compile
//! pipeline. It counts physical source lines of `.sla`/`.sai`/`.sal` files and
//! of every file reachable through their `@import` closure. Each file is
//! judged on its own; line counts are never merged. Macro expansion and SAB
//! are deliberately out of scope.
const std = @import("std");
const sio = @import("sio");
const plugin_imports = @import("plugin_imports.zig");

pub const default_max_lines: usize = 10_000;
const max_source_bytes: usize = 64 * 1024 * 1024;
const max_walk_depth: usize = 64;
const max_printed_unresolved: usize = 20;

pub const Violation = struct {
    path: []const u8,
    lines: usize,
};

pub const ParsedOptions = struct {
    help: bool = false,
    strict: bool = false,
    max_lines: usize = default_max_lines,
    custom_threshold: bool = false,
    targets: std.array_list.Managed([]const u8),

    pub fn deinit(self: *ParsedOptions, allocator: std.mem.Allocator) void {
        for (self.targets.items) |t| allocator.free(t);
        self.targets.deinit();
    }
};

pub fn writeHelp(writer: *std.Io.Writer) !void {
    try writer.writeAll(
        \\Scan SLA source files (.sla/.sai/.sal) and each file's @import closure.
        \\Every file is judged on its own by its physical line count; imports are
        \\never merged and no macro expansion or compilation is performed.
        \\
        \\  --strict              Over-limit files are errors (non-zero rc); by default
        \\                        they are severe warnings and lint still succeeds.
        \\  --max-lines <N>       Per-file line limit, default 10000. Also accepts
        \\                        --max-lines=<N>. Custom values are recorded in the
        \\                        diagnostics.
        \\  -h, --help            Show this help message
        \\
    );
}

fn specError(stderr: *std.Io.Writer, comptime fmt: []const u8, args: anytype) !void {
    try stderr.print("SLA File Lint Error: " ++ fmt ++ "\n", args);
    try writeHelp(stderr);
}

/// Parse lint options. `args` starts after the `lint` token. Invalid
/// threshold specifications are rejected loudly with `error.InvalidLintSpec`.
pub fn parseArgs(
    allocator: std.mem.Allocator,
    args: []const []const u8,
    stderr: *std.Io.Writer,
) !ParsedOptions {
    var options = ParsedOptions{ .targets = std.array_list.Managed([]const u8).init(allocator) };
    errdefer options.deinit(allocator);

    var idx: usize = 0;
    while (idx < args.len) : (idx += 1) {
        const arg = args[idx];
        if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            options.help = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--strict")) {
            options.strict = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--max-lines") or std.mem.startsWith(u8, arg, "--max-lines=")) {
            var value: []const u8 = undefined;
            if (std.mem.eql(u8, arg, "--max-lines")) {
                idx += 1;
                if (idx >= args.len) {
                    try specError(stderr, "--max-lines requires a positive decimal integer value", .{});
                    return error.InvalidLintSpec;
                }
                value = args[idx];
            } else {
                value = arg["--max-lines=".len..];
            }
            const parsed = std.fmt.parseUnsigned(usize, value, 10) catch {
                try specError(stderr, "invalid --max-lines value '{s}' (expected a positive decimal integer)", .{value});
                return error.InvalidLintSpec;
            };
            if (parsed == 0) {
                try specError(stderr, "invalid --max-lines value '{s}' (must be greater than zero)", .{value});
                return error.InvalidLintSpec;
            }
            options.max_lines = parsed;
            options.custom_threshold = true;
            continue;
        }
        if (std.mem.startsWith(u8, arg, "-")) {
            try specError(stderr, "unknown option '{s}'", .{arg});
            return error.InvalidLintSpec;
        }
        try options.targets.append(try allocator.dupe(u8, arg));
    }

    if (!options.help and options.targets.items.len == 0) {
        try specError(stderr, "missing lint target (pass a .sla/.sai/.sal file or a directory)", .{});
        return error.InvalidLintSpec;
    }
    return options;
}

pub fn countPhysicalLines(source: []const u8) usize {
    if (source.len == 0) return 0;
    var lines: usize = 1;
    for (source) |byte| {
        if (byte == '\n') lines += 1;
    }
    if (source[source.len - 1] == '\n') lines -= 1;
    return lines;
}

fn isSlaSourcePath(path: []const u8) bool {
    return std.mem.endsWith(u8, path, ".sla") or
        std.mem.endsWith(u8, path, ".sai") or
        std.mem.endsWith(u8, path, ".sal");
}

fn isSkippedDir(name: []const u8) bool {
    const skipped = [_][]const u8{
        ".git", ".zig-cache", ".sla-cache", ".sa_cache", "zig-out",
        "__pycache__", "node_modules", ".cache",
    };
    for (skipped) |s| {
        if (std.mem.eql(u8, name, s)) return true;
    }
    return false;
}

const LintState = struct {
    allocator: std.mem.Allocator,
    max_lines: usize,
    seen: std.StringHashMap(void),
    scanned: usize = 0,
    over_limit: usize = 0,
    unresolved: std.array_list.Managed([]const u8),

    fn init(allocator: std.mem.Allocator, max_lines: usize) LintState {
        return .{
            .allocator = allocator,
            .max_lines = max_lines,
            .seen = std.StringHashMap(void).init(allocator),
            .unresolved = std.array_list.Managed([]const u8).init(allocator),
        };
    }

    fn deinit(self: *LintState) void {
        var it = self.seen.keyIterator();
        while (it.next()) |key| self.allocator.free(key.*);
        self.seen.deinit();
        for (self.unresolved.items) |u| self.allocator.free(u);
        self.unresolved.deinit();
    }

    fn noteUnresolved(self: *LintState, from: []const u8, import_path: []const u8) !void {
        const note = try std.fmt.allocPrint(self.allocator, "{s}: unresolved @import \"{s}\"", .{ from, import_path });
        try self.unresolved.append(note);
    }
};

fn canonicalKey(allocator: std.mem.Allocator, path: []const u8) ![]const u8 {
    return sio.cwd().realpathAlloc(allocator, path) catch try allocator.dupe(u8, path);
}

fn walkFile(
    state: *LintState,
    path: []const u8,
    stderr: *std.Io.Writer,
    depth: usize,
) !void {
    const key = try canonicalKey(state.allocator, path);
    const entry = try state.seen.getOrPut(key);
    if (entry.found_existing) {
        state.allocator.free(key);
        return;
    }
    if (depth > max_walk_depth) {
        try stderr.print("SLA File Lint Warning: import depth cap reached at {s}; deeper imports not scanned\n", .{key});
        return;
    }

    const source = sio.cwd().readFileAlloc(state.allocator, key, max_source_bytes) catch |err| {
        try stderr.print("SLA File Lint Error: cannot read {s}: {}\n", .{ key, err });
        return error.LintReadFailed;
    };
    defer state.allocator.free(source);

    state.scanned += 1;
    const lines = countPhysicalLines(source);
    if (lines > state.max_lines) {
        state.over_limit += 1;
        try stderr.print("SLA File Lint Severe Warning: {s}: {d} lines exceeds per-file limit {d}\n", .{ key, lines, state.max_lines });
    }

    const base_dir = std.fs.path.dirname(key) orelse ".";
    var imports = std.array_list.Managed(plugin_imports.ResolvedImport).init(state.allocator);
    defer imports.deinit();

    var line_iter = std.mem.splitScalar(u8, source, '\n');
    while (line_iter.next()) |line| {
        const import_path = plugin_imports.importPathFromLine(line) orelse continue;
        imports.clearRetainingCapacity();
        plugin_imports.appendResolvedImportFiles(state.allocator, base_dir, import_path, null, &imports) catch {
            for (imports.items) |partial| {
                state.allocator.free(partial.path);
                state.allocator.free(partial.output_path);
                state.allocator.free(partial.source);
            }
            imports.clearRetainingCapacity();
            try state.noteUnresolved(key, import_path);
            continue;
        };
        for (imports.items) |resolved| {
            if (!isSlaSourcePath(resolved.path)) {
                state.allocator.free(resolved.path);
                state.allocator.free(resolved.output_path);
                state.allocator.free(resolved.source);
                continue;
            }
            const child_key = try canonicalKey(state.allocator, resolved.path);
            const already = state.seen.contains(child_key);
            state.allocator.free(child_key);
            if (!already) {
                try walkFile(state, resolved.path, stderr, depth + 1);
            }
            state.allocator.free(resolved.path);
            state.allocator.free(resolved.output_path);
            state.allocator.free(resolved.source);
        }
    }
}

fn collectDirFiles(
    state: *LintState,
    dir_path: []const u8,
    files: *std.array_list.Managed([]const u8),
) !void {
    // Takes ownership of `dir_path`.
    defer state.allocator.free(dir_path);
    var dir = try sio.cwd().openDir(dir_path, .{ .iterate = true });
    defer dir.close();

    var it = dir.iterate();
    while (try it.next()) |entry| {
        if (entry.kind == .directory) {
            if (isSkippedDir(entry.name)) continue;
            const child = try std.fs.path.join(state.allocator, &.{ dir_path, entry.name });
            try collectDirFiles(state, child, files);
            continue;
        }
        if (entry.kind != .file and entry.kind != .sym_link) continue;
        if (!isSlaSourcePath(entry.name)) continue;
        const child = try std.fs.path.join(state.allocator, &.{ dir_path, entry.name });
        try files.append(child);
    }
}

fn pathLessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

/// Run the lint. Returns the process exit code (1 only when `--strict` found
/// at least one over-limit file, or on a hard lint error).
pub fn run(
    allocator: std.mem.Allocator,
    options: *const ParsedOptions,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
) !u8 {
    if (options.custom_threshold) {
        try stderr.print("SLA File Lint: custom --max-lines={d} in effect (default {d})\n", .{ options.max_lines, default_max_lines });
    }

    var state = LintState.init(allocator, options.max_lines);
    defer state.deinit();

    var files = std.array_list.Managed([]const u8).init(allocator);
    defer {
        for (files.items) |f| allocator.free(f);
        files.deinit();
    }

    for (options.targets.items) |target| {
        const stat = sio.cwd().statFile(target) catch |err| {
            try stderr.print("SLA File Lint Error: cannot stat {s}: {}\n", .{ target, err });
            return 1;
        };
        if (stat.kind == .directory) {
            collectDirFiles(&state, try allocator.dupe(u8, target), &files) catch |err| {
                try stderr.print("SLA File Lint Error: cannot scan directory {s}: {}\n", .{ target, err });
                return 1;
            };
        } else if (isSlaSourcePath(target)) {
            try files.append(try allocator.dupe(u8, target));
        } else {
            try stderr.print("SLA File Lint Warning: skipping non-SLA source target {s}\n", .{target});
        }
    }
    std.mem.sort([]const u8, files.items, {}, pathLessThan);

    for (files.items) |path| {
        walkFile(&state, path, stderr, 0) catch |err| {
            try stderr.print("SLA File Lint Error: aborted on {s}: {}\n", .{ path, err });
            return 1;
        };
    }

    if (state.unresolved.items.len != 0) {
        const shown = @min(state.unresolved.items.len, max_printed_unresolved);
        for (state.unresolved.items[0..shown]) |note| {
            try stderr.print("SLA File Lint Note: {s}\n", .{note});
        }
        if (state.unresolved.items.len > shown) {
            try stderr.print("SLA File Lint Note: ... and {d} more unresolved imports\n", .{state.unresolved.items.len - shown});
        }
    }

    if (options.strict and state.over_limit != 0) {
        try stderr.print("SLA File Lint: {d} over-limit file(s) of {d} scanned; strict mode rejects\n", .{ state.over_limit, state.scanned });
        return 1;
    }
    try stdout.print("SLA File Lint: scanned {d} file(s); {d} over-limit; {s}\n", .{
        state.scanned,
        state.over_limit,
        if (options.strict) "strict mode" else "warning mode",
    });
    return 0;
}

test "countPhysicalLines counts physical lines" {
    try std.testing.expectEqual(@as(usize, 0), countPhysicalLines(""));
    try std.testing.expectEqual(@as(usize, 1), countPhysicalLines("fn main() {}"));
    try std.testing.expectEqual(@as(usize, 1), countPhysicalLines("fn main() {}\n"));
    try std.testing.expectEqual(@as(usize, 3), countPhysicalLines("a\nb\nc\n"));
    try std.testing.expectEqual(@as(usize, 3), countPhysicalLines("a\nb\nc"));
    try std.testing.expectEqual(@as(usize, 4), countPhysicalLines("a\r\nb\r\nc\r\nd\r\n"));
}

test "sla file lint recognizes only SLA source files" {
    try std.testing.expect(isSlaSourcePath("main.sla"));
    try std.testing.expect(isSlaSourcePath("iface.sai"));
    try std.testing.expect(isSlaSourcePath("lib.sal"));
    try std.testing.expect(!isSlaSourcePath("main.sa"));
    try std.testing.expect(!isSlaSourcePath("main.c"));
    try std.testing.expect(isSkippedDir(".sla-cache"));
    try std.testing.expect(!isSkippedDir("src"));
}
