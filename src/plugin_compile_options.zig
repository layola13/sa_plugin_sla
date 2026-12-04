const std = @import("std");
const sio = @import("sio");
const decl_materialize = @import("decl_materialize.zig");

pub const DeclTarget = decl_materialize.DeclTarget;

pub const SlaCompileOptions = struct {
    test_filter: ?[]const u8 = null,
    /// Target for conditional-declaration materialization (C-upper):
    /// `// @target-begin` blocks in SLA sources are reduced to this
    /// target's variant in the front-end, before parsing and before the
    /// SAB / SA-text split. Native everywhere except `build-wasm`.
    decl_target: DeclTarget = .native,
    /// Cooperative CPS/state-machine goroutine lowering (build-wasm
    /// only). Off everywhere else, so native/test/check outputs are
    /// byte-identical to the standard pipeline.
    goroutine_coop: bool = false,
    prune_for_test_codegen: bool = false,
    prune_for_entry_function: ?[]const u8 = null,
    load_reachable_imported_bodies_from_registry: bool = false,
    /// `--no-cache` (DM 31753, user-unblocked): one switch turns every
    /// SLA cache off for this invocation — the freshness gate is
    /// bypassed and the `.sla-cache` imports/macros/reachable indexes
    /// are not read (fresh entries are still written back, so the run
    /// leaves the same cache a cold run after deleting `.sla-cache`
    /// would). The `SLA_NO_FRESHNESS_CACHE` environment variable stays
    /// as the global equivalent; the flag wins for a single call.
    no_cache: bool = false,
};

pub fn defaultSlaCompileOptions() SlaCompileOptions {
    return .{ .load_reachable_imported_bodies_from_registry = true };
}

pub fn slaProfileEnabled(allocator: std.mem.Allocator) bool {
    const value = sio.getEnvVarOwned(allocator, "SLA_PROFILE") catch return false;
    defer allocator.free(value);
    return value.len != 0 and !std.mem.eql(u8, value, "0") and !std.mem.eql(u8, value, "false");
}

pub fn slaProfileContractsEnabled(allocator: std.mem.Allocator) bool {
    const value = sio.getEnvVarOwned(allocator, "SLA_PROFILE_CONTRACTS") catch return false;
    defer allocator.free(value);
    return value.len != 0 and !std.mem.eql(u8, value, "0") and !std.mem.eql(u8, value, "false");
}

pub fn slaProfileStage(stderr: *std.Io.Writer, enabled: bool, label: []const u8, start_ns: i128) void {
    if (!enabled) return;
    const elapsed_ms = @divTrunc(sio.nanoTimestamp() - start_ns, std.time.ns_per_ms);
    stderr.print("[sla-profile] {s}: {d}ms\n", .{ label, elapsed_ms }) catch {};
}

pub fn writeEmptyTestResult(stdout: *std.Io.Writer) !void {
    try stdout.writeAll("----\n");
    try stdout.writeAll("test result: ok. 0 passed; 0 failed; 0 skipped\n");
}
