//! Z011 (Deprecated.zig): each reference to a deprecated declaration, and the fixes an alias's
//! answer gives.
const std = @import("std");
const glint = @import("glint");

/// A program `root` importing `dep` as `d`, and `dep` importing `inner.zig`.
const Program = struct { root: []const u8, dep: []const u8, inner: []const u8 = "pub const max: u8 = 3;" };

/// The findings of Z011 on `program`'s root, and the root after their fixes.
fn migrated(a: std.mem.Allocator, program: Program) !struct { findings: usize, fixed: []const u8 } {
    var project = try glint.Project.init(std.testing.allocator, &.{
        .{ .name = "root", .bytes = program.root },
        .{ .name = "dep", .selected = false, .bytes = program.dep },
        .{ .name = "inner.zig", .selected = false, .bytes = program.inner },
    }, &.{ .{ .from = 0, .spelling = "dep", .target = 1 }, .{ .from = 1, .spelling = "inner.zig", .target = 2 } }, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.set(.Z011, true);
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    const changed = try glint.Fix.apply(a, &project, &report);
    return .{ .findings = report.diagnostics.len, .fixed = if (changed.len == 0) program.root else try a.dupe(u8, changed[0].bytes) };
}

// A method read through a value is typed by the compiler: the soundness suite's cases
// (call/mx-z11-method_alias).
test "Z011 reports each reference to a deprecated declaration by meaning: a method on its container, a namespace on a path, a value, a type and a call, each once" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const programs = [_]Program{
        .{ .dep = "pub const L = struct { x: u8,\n /// Deprecated: use last.\n pub const getLastOrNull = last;\n pub fn last(self: L) u8 { return self.x; } };", .root = "const d = @import(\"dep\");\npub fn run(l: d.L) u8 { return d.L.getLastOrNull(l); }" },
        .{ .dep = "/// Deprecated: use other.\npub const path = other;\npub const other = struct { pub fn join() u8 { return 1; } };", .root = "const d = @import(\"dep\");\npub fn run() u8 { return d.path.join(); }" },
        .{ .dep = "/// Deprecated: use fresh_max.\npub const max = fresh_max;\npub const fresh_max: u8 = 3;", .root = "const d = @import(\"dep\");\npub fn run() u8 { return d.max; }" },
        .{ .dep = "/// Deprecated: use New.\npub const Old = New;\npub const New = struct { v: u8 };", .root = "const d = @import(\"dep\");\npub fn run(x: d.Old) u8 { return x.v; }" },
        .{ .dep = "/// Deprecated: use fresh.\npub fn old() u8 { return 1; }\npub fn fresh() u8 { return 2; }", .root = "const d = @import(\"dep\");\npub fn run() u8 { return d.old(); }" },
    };
    for (programs) |program| try std.testing.expectEqual(1, (try migrated(a, program)).findings);
    // What is not deprecated, and a name a deprecated declaration has elsewhere, is not reported.
    try std.testing.expectEqual(0, (try migrated(a, .{ .dep = "/// Deprecated: use fresh.\npub fn old() u8 { return 1; }\npub fn fresh() u8 { return 2; }\npub const S = struct { pub fn old() u8 { return 3; } };", .root = "const d = @import(\"dep\");\npub fn run() u8 { return d.fresh() + d.S.old(); }" })).findings);
}

test "Z011 fixes a member read of a deprecated alias: its target's name where the target is the alias's container's, else the target spelled through the file's import; a bare name is reported unfixed" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const method = try migrated(a, .{ .dep = "pub const L = struct { x: u8,\n /// Deprecated: use last.\n pub const getLastOrNull = last;\n pub fn last(self: L) u8 { return self.x; } };", .root = "const d = @import(\"dep\");\npub fn run(l: d.L) u8 { return d.L.getLastOrNull(l); }" });
    try std.testing.expectEqualStrings("const d = @import(\"dep\");\npub fn run(l: d.L) u8 { return d.L.last(l); }", method.fixed);
    const call = try migrated(a, .{ .dep = "/// Deprecated: use fresh.\npub const old = fresh;\npub fn fresh() u8 { return 1; }", .root = "const d = @import(\"dep\");\npub fn run() u8 { return d.old() + d.old(); }" });
    try std.testing.expectEqual(2, call.findings);
    try std.testing.expectEqualStrings("const d = @import(\"dep\");\npub fn run() u8 { return d.fresh() + d.fresh(); }", call.fixed);
    // The target in another file of the package: spelled from the import the file makes.
    const moved = try migrated(a, .{ .dep = "pub const inner = @import(\"inner.zig\");\n/// Deprecated: use inner.max.\npub const max = inner.max;", .root = "const d = @import(\"dep\");\npub fn run() u8 { return d.max; }" });
    try std.testing.expectEqualStrings("const d = @import(\"dep\");\npub fn run() u8 { return d.inner.max; }", moved.fixed);
    // A deprecated function, which names no answer, is reported and left as it is.
    const function = try migrated(a, .{ .dep = "/// Deprecated: use fresh.\npub fn old() u8 { return 1; }\npub fn fresh() u8 { return 2; }", .root = "const d = @import(\"dep\");\npub fn run() u8 { return d.old(); }" });
    try std.testing.expectEqual(1, function.findings);
    try std.testing.expectEqualStrings("const d = @import(\"dep\");\npub fn run() u8 { return d.old(); }", function.fixed);
    // A bare name: a local could shadow the target's, so no fix.
    const bare = try migrated(a, .{ .dep = "", .root = "/// Deprecated: use fresh.\nconst old = fresh;\nfn fresh() u8 { return 1; }\npub fn run() u8 { return old(); }" });
    try std.testing.expectEqual(1, bare.findings);
    try std.testing.expectEqualStrings("/// Deprecated: use fresh.\nconst old = fresh;\nfn fresh() u8 { return 1; }\npub fn run() u8 { return old(); }", bare.fixed);
    // An alias of a deprecated alias: the current declaration at the chain's end.
    const chain = try migrated(a, .{ .dep = "/// Deprecated: use `fresh`.\npub const older = fresh;\n/// Deprecated: use `fresh`.\npub const old = older;\npub fn fresh() u8 { return 1; }", .root = "const d = @import(\"dep\");\npub fn run() u8 { return d.old(); }" });
    try std.testing.expectEqualStrings("const d = @import(\"dep\");\npub fn run() u8 { return d.fresh(); }", chain.fixed);
    // An alias whose value is an import: the declaration its doc names, which holds the same
    // container; one its doc names that is another value is no answer.
    const imported = try migrated(a, .{ .dep = "pub const inner = @import(\"inner.zig\");\npub const now = struct { pub const inner = @import(\"inner.zig\"); };\n/// Deprecated: use `now.inner`.\npub const old = @import(\"inner.zig\");", .root = "const d = @import(\"dep\");\npub fn run() u8 { return d.old.max; }" });
    try std.testing.expectEqualStrings("const d = @import(\"dep\");\npub fn run() u8 { return d.now.inner.max; }", imported.fixed);
    const other = try migrated(a, .{ .dep = "pub const now = struct { pub const max: u8 = 4; };\n/// Deprecated: use `now`.\npub const old = @import(\"inner.zig\");", .root = "const d = @import(\"dep\");\npub fn run() u8 { return d.old.max; }" });
    try std.testing.expectEqual(1, other.findings);
    try std.testing.expectEqualStrings("const d = @import(\"dep\");\npub fn run() u8 { return d.old.max; }", other.fixed);
}
