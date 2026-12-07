// SEG-100 (cxxiii): build-time precomputation of sci's sa_std tree digest.
//
// Mirrors sci/build/precomputed_tree_digest.zig and
// sci/src/pkg/tree_fingerprint.zig exactly: same walker exclusions, same
// sorted relative paths, same "path \0 bytes \0" content stream, and the
// same (path, mtime_ns, size) fingerprint hash. The resolver only reuses
// the embedded digest while the fingerprint still matches; a mismatch
// falls back to the generic disk/compute path.
//
// Kept plugin-local (rather than @import-ed from sci) on purpose: the
// plugin resolves its sci root at configure time (SCI_ROOT, sibling
// probes, Windows/WSL layouts), while Zig's @import path must be a
// comptime literal relative to build.zig. A cross-repo @import would
// hard-code one layout and break every other; duplicating the small
// hash here keeps the plugin buildable wherever sci is found.
const std = @import("std");

pub const Result = struct {
    tree_digest_hex: []u8,
    fingerprint_hex: []u8,
};

fn pathHasPrecompiledArtifact(name: []const u8) bool {
    var buf: [256]u8 = undefined;
    const lower = if (name.len <= buf.len) std.ascii.lowerString(&buf, name) else name;
    const ext = std.fs.path.extension(lower);
    const ignored = [_][]const u8{ ".so", ".dll", ".dylib", ".a", ".lib", ".whl", ".node" };
    for (ignored) |e| if (std.mem.eql(u8, ext, e)) return true;
    return false;
}

fn isIgnoredTreePath(path: []const u8) bool {
    const prefixes = [_][]const u8{
        ".zig-cache/", ".code_index/", "dist/", "artifacts/", "zig-out/", "zig-cache/",
    };
    for (prefixes) |p| if (std.mem.startsWith(u8, path, p)) return true;
    return false;
}

fn lessThan(_: void, lhs: []u8, rhs: []u8) bool {
    return std.mem.order(u8, lhs, rhs) == .lt;
}

fn bytesToHex(bytes: [32]u8) [64]u8 {
    return std.fmt.bytesToHex(bytes, .lower);
}

fn hashFiles(files: []const FileStat) [32]u8 {
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    for (files) |f| {
        hasher.update(f.path);
        hasher.update(&[_]u8{0});
        var buf: [96]u8 = undefined;
        const pair = std.fmt.bufPrint(&buf, "{d} {d}\n", .{ f.mtime_ns, f.size }) catch unreachable;
        hasher.update(pair);
    }
    var out: [32]u8 = undefined;
    hasher.final(&out);
    return out;
}

const FileStat = struct {
    path: []const u8,
    mtime_ns: i128,
    size: u64,
};

pub fn compute(allocator: std.mem.Allocator, io: std.Io, root_abs: []const u8) !Result {
    var root = try std.Io.Dir.openDirAbsolute(io, root_abs, .{ .iterate = true });
    defer root.close(io);

    var entries = std.array_list.Managed([]u8).init(allocator);
    defer {
        for (entries.items) |e| allocator.free(e);
        entries.deinit();
    }
    var walker = try root.walk(allocator);
    defer walker.deinit();
    while (try walker.next(io)) |entry| {
        switch (entry.kind) {
            .directory => {},
            .file => {
                if (isIgnoredTreePath(entry.path)) continue;
                if (pathHasPrecompiledArtifact(entry.basename)) continue;
                try entries.append(try allocator.dupe(u8, entry.path));
            },
            else => {},
        }
    }
    std.mem.sort([]u8, entries.items, {}, lessThan);

    var files = try allocator.alloc(FileStat, entries.items.len);
    defer allocator.free(files);
    var content_hasher = std.crypto.hash.sha2.Sha256.init(.{});
    for (entries.items, 0..) |entry_path, i| {
        const stat = try root.statFile(io, entry_path, .{});
        files[i] = .{
            .path = entry_path,
            .mtime_ns = @intCast(stat.mtime.nanoseconds),
            .size = stat.size,
        };
        const bytes = try root.readFileAlloc(io, entry_path, allocator, .limited(16 * 1024 * 1024));
        defer allocator.free(bytes);
        for (entry_path) |c| content_hasher.update(&[_]u8{if (std.fs.path.isSep(c)) '/' else c});
        content_hasher.update(&[_]u8{0});
        content_hasher.update(bytes);
        content_hasher.update(&[_]u8{0});
    }

    var digest: [32]u8 = undefined;
    content_hasher.final(&digest);
    const fp = hashFiles(files);
    return .{
        .tree_digest_hex = try allocator.dupe(u8, &bytesToHex(digest)),
        .fingerprint_hex = try allocator.dupe(u8, &bytesToHex(fp)),
    };
}
