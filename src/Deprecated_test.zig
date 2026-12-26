//! Z011 (Deprecated.zig): each reference to a deprecated declaration, and the fixes an alias's
//! answer gives.
const std = @import("std");
const glint = @import("glint");

/// A program `root` importing `dep` (as `dep_name`), and `dep` importing `inner.zig`.
const Program = struct { root: []const u8, dep: []const u8, inner: []const u8 = "pub const max: u8 = 3;", dep_name: []const u8 = "dep" };

/// The findings of Z011 on `program`'s root, and the root after their fixes.
fn migrated(a: std.mem.Allocator, program: Program) !struct { findings: usize, fixed: []const u8 } {
    var project = try glint.Project.init(std.testing.allocator, &.{
        .{ .name = "root", .bytes = program.root },
        .{ .name = "dep", .selected = false, .bytes = program.dep },
        .{ .name = "inner.zig", .selected = false, .bytes = program.inner },
    }, &.{ .{ .from = 0, .spelling = program.dep_name, .target = 1 }, .{ .from = 1, .spelling = "inner.zig", .target = 2 } }, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.set(.Z011, true);
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    const changed = try glint.Fix.apply(a, &project, &report);
    return .{ .findings = report.diagnostics.len, .fixed = if (changed.len == 0) program.root else try a.dupe(u8, changed[0].bytes) };
}

test "Z011 counts a deprecated method called through a value as not reached in a run without compiled roots, and a name no declaration deprecates not at all" {
    const dep = "pub const L = struct { x: u8,\n /// Deprecated: use last.\n pub const getLastOrNull = last;\n pub fn last(self: L) u8 { return self.x; } };";
    for ([_]struct { []const u8, usize }{ .{ "getLastOrNull", 2 }, .{ "last", 0 } }) |case| {
        const root = try std.testing.allocator.print("const d = @import(\"dep\");\npub fn run(l: d.L, p: *const d.L) u8 {{ return l.{s}() + p.{s}(); }}", .{ case[0], case[0] });
        defer std.testing.allocator.free(root);
        var project = try glint.Project.init(std.testing.allocator, &.{ .{ .name = "root", .bytes = root }, .{ .name = "dep", .selected = false, .bytes = dep } }, &.{.{ .from = 0, .spelling = "dep", .target = 1 }}, .{});
        defer project.deinit();
        var config = glint.Config.none();
        config.set(.Z011, true);
        var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
        defer report.deinit();
        try std.testing.expectEqual(@as(usize, 0), report.diagnostics.len);
        var sites: usize = 0;
        for (report.not_reached) |rule| if (std.mem.eql(u8, rule.name, "Z011")) {
            sites += rule.sites;
        };
        try std.testing.expectEqual(case[1], sites);
    }
}

// A method read through a value is typed by the compiler: the soundness suite's cases
// (call/method_alias).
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

test "Z011 reads a deprecation where the doc comment or a paragraph of it opens with one, or a sentence does; a wrapped line's own word is prose" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Case = struct { doc: []const u8, findings: usize };
    for ([_]Case{
        .{ .doc = "/// Parses the options, accepting both the current and the\n/// deprecated spelling of each flag.", .findings = 0 },
        .{ .doc = "/// Deprecated names a file still spells.", .findings = 0 },
        .{ .doc = "/// Deprecated since 0.17.", .findings = 1 },
        .{ .doc = "/// Says in the output where\n/// this function is deprecated.", .findings = 0 },
        .{ .doc = "/// deprecated: use `fresh`.", .findings = 1 },
        .{ .doc = "/// Parses the options.\n///\n/// deprecated, use `fresh`.", .findings = 1 },
        .{ .doc = "/// Parses the options.\n/// Deprecated: use `fresh`.", .findings = 1 },
    }) |case| {
        const dep = try a.print("{s}\npub fn parse() u8 {{ return 1; }}\npub fn fresh() u8 {{ return 2; }}", .{case.doc});
        try std.testing.expectEqual(case.findings, (try migrated(a, .{ .dep = dep, .root = "const d = @import(\"dep\");\npub fn run() u8 { return d.parse(); }" })).findings);
    }
}

test "Z011 reports a literal that sets a deprecated field, by the type it is written as, as std.Build.LazyPath's `.{ .cwd_relative = path }`" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const dep = "pub const P = union(enum) { fresh: u16,\n /// Deprecated; call `fresh` instead.\n old: u8,\n gone,\n /// Deprecated.\n retired };\npub const S = struct { old: u8 = 0 };";
    // The type written before the braces, or around the literal by `@as`; a place's type is the
    // compilation's, which the soundness suite's cases give (aggregate/union_literal).
    const programs = [_][]const u8{
        "const d = @import(\"dep\");\npub fn run() d.P { return d.P{ .old = 1 }; }",
        "const d = @import(\"dep\");\npub fn run() d.P { return @as(d.P, .{ .old = 1 }); }",
        "const d = @import(\"dep\");\npub fn run() d.P { return @as(d.P, .retired); }",
    };
    for (programs) |root| try std.testing.expectEqual(1, (try migrated(a, .{ .dep = dep, .root = root })).findings);
    // A current field, and the same name in a type that does not deprecate it, are not reported.
    try std.testing.expectEqual(0, (try migrated(a, .{ .dep = dep, .root = "const d = @import(\"dep\");\npub fn run() d.P { _ = d.S{ .old = 1 }; _ = @as(d.S, .{ .old = 2 }); _ = @as(d.P, .gone); return d.P{ .fresh = 3 }; }" })).findings);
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
    // A target private to its file: the public declaration the doc names, which is the same
    // function; where the doc names none, no fix.
    const hidden = "pub const write = writeImpl;\n/// Deprecated: use {s}write{s}.\npub const emit = writeImpl;\nfn writeImpl() void {{}}";
    for ([_][2][]const u8{ .{ "`", "d.write()" }, .{ "", "d.emit()" } }) |case| {
        const private = try migrated(a, .{ .dep = try a.print(hidden, .{ case[0], case[0] }), .root = "const d = @import(\"dep\");\npub fn run() void { d.emit(); }" });
        try std.testing.expectEqual(1, private.findings);
        try std.testing.expectEqualStrings(try a.print("const d = @import(\"dep\");\npub fn run() void {{ {s}; }}", .{case[1]}), private.fixed);
    }
    // An alias that writes a type of its own: the declaration it names has another.
    const typed = try migrated(a, .{ .dep = "pub const limit = 255;\n/// Deprecated: use `limit`.\npub const max: u8 = limit;", .root = "const d = @import(\"dep\");\npub fn run() u8 { return d.max +% 1; }" });
    try std.testing.expectEqual(1, typed.findings);
    try std.testing.expectEqualStrings("const d = @import(\"dep\");\npub fn run() u8 { return d.max +% 1; }", typed.fixed);
    // An alias whose value is an import: the declaration its doc names, which holds the same
    // container; one its doc names that is another value is no answer.
    const imported = try migrated(a, .{ .dep = "pub const inner = @import(\"inner.zig\");\npub const now = struct { pub const inner = @import(\"inner.zig\"); };\n/// Deprecated: use `now.inner`.\npub const old = @import(\"inner.zig\");", .root = "const d = @import(\"dep\");\npub fn run() u8 { return d.old.max; }" });
    try std.testing.expectEqualStrings("const d = @import(\"dep\");\npub fn run() u8 { return d.now.inner.max; }", imported.fixed);
    const other = try migrated(a, .{ .dep = "pub const now = struct { pub const max: u8 = 4; };\n/// Deprecated: use `now`.\npub const old = @import(\"inner.zig\");", .root = "const d = @import(\"dep\");\npub fn run() u8 { return d.old.max; }" });
    try std.testing.expectEqual(1, other.findings);
    try std.testing.expectEqualStrings("const d = @import(\"dep\");\npub fn run() u8 { return d.old.max; }", other.fixed);
}

test "Z011 spells its fix as Zig source does: an import's name and a member's that are no bare identifiers are quoted" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const out = try migrated(arena.allocator(), .{
        .dep_name = "my-lib",
        .dep = "pub const sub = struct { pub const @\"error\": u8 = 3; };\n/// Deprecated: use the one in sub.\npub const old = sub.@\"error\";",
        .root = "const @\"my-lib\" = @import(\"my-lib\");\npub fn run() u8 { return @\"my-lib\".old; }",
    });
    try std.testing.expectEqual(1, out.findings);
    try std.testing.expectEqualStrings("const @\"my-lib\" = @import(\"my-lib\");\npub fn run() u8 { return @\"my-lib\".sub.@\"error\"; }", out.fixed);
}

test "Z011 fixes an alias whose value is an enum literal: an enum literal naming it, and a member read of it, take the field's name in the same type" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // std's optimize modes are declared so.
    const dep = "pub const Mode = enum { debug, safe,\n /// Deprecated, to be removed after 0.18.0\n pub const ReleaseSafe: @This() = .safe;\n /// Deprecated\n pub const Debug: Mode = .debug;\n /// Deprecated\n pub const loose = .safe;\n /// Deprecated\n pub const other: Other = .safe; };\npub const Other = enum { safe };";
    const programs = [_][3][]const u8{
        .{ "d.Mode", "@as(d.Mode, .ReleaseSafe)", "@as(d.Mode, .safe)" },
        .{ "d.Mode", "@as(d.Mode, .Debug)", "@as(d.Mode, .debug)" },
        .{ "d.Mode", "d.Mode.ReleaseSafe", "d.Mode.safe" },
        // A value with no written type, and one of another type: reported, and left as it is.
        .{ "d.Mode", "d.Mode.loose", "d.Mode.loose" },
        .{ "d.Other", "@as(d.Other, @as(d.Mode, .other))", "@as(d.Other, @as(d.Mode, .other))" },
    };
    for (programs) |program| {
        const source = "const d = @import(\"dep\");\npub fn run() {s} {{ return {s}; }}";
        const result = try migrated(a, .{ .dep = dep, .root = try a.print(source, .{ program[0], program[1] }) });
        try std.testing.expectEqual(1, result.findings);
        try std.testing.expectEqualStrings(try a.print(source, .{ program[0], program[2] }), result.fixed);
    }
}

test "Z011 rewrites a literal of std's cwd_relative to the graph's cwdRelativePath through the builder the function takes, and nowhere an address holds it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const dep = "pub const Build = struct { graph: *Graph, verbose: bool,\n pub const Graph = struct { pub fn cwdRelativePath(g: *Graph, p: []const u8) LazyPath { _ = g; _ = p; unreachable; } };\n pub const LazyPath = union(enum) { other: u8,\n /// Deprecated; call `Graph.cwdRelativePath` instead.\n cwd_relative: []const u8 }; };";
    const programs = [_][2][]const u8{
        .{ "b: *std.Build, p: []const u8) std.Build.LazyPath { if (b.verbose) unreachable; return std.Build.LazyPath{ .cwd_relative = p };", "b: *std.Build, p: []const u8) std.Build.LazyPath { if (b.verbose) unreachable; return b.graph.cwdRelativePath(p);" },
        .{ "p: []const u8, owner: *std.Build) std.Build.LazyPath { if (owner.verbose) unreachable; return @as(std.Build.LazyPath, .{ .cwd_relative = p });", "p: []const u8, owner: *std.Build) std.Build.LazyPath { if (owner.verbose) unreachable; return @as(std.Build.LazyPath, owner.graph.cwdRelativePath(p));" },
        // No builder to ask, one the function discards, and an array whose address it returns.
        .{ "b: *std.Build, p: []const u8) std.Build.LazyPath { _ = b; return std.Build.LazyPath{ .cwd_relative = p };", "b: *std.Build, p: []const u8) std.Build.LazyPath { _ = b; return std.Build.LazyPath{ .cwd_relative = p };" },
        .{ "p: []const u8) std.Build.LazyPath { return std.Build.LazyPath{ .cwd_relative = p };", "p: []const u8) std.Build.LazyPath { return std.Build.LazyPath{ .cwd_relative = p };" },
        .{ "b: *std.Build) []const std.Build.LazyPath { if (b.verbose) unreachable; return &.{std.Build.LazyPath{ .cwd_relative = \"/usr\" }};", "b: *std.Build) []const std.Build.LazyPath { if (b.verbose) unreachable; return &.{std.Build.LazyPath{ .cwd_relative = \"/usr\" }};" },
    };
    for (programs) |program| {
        const source = "const std = @import(\"std\");\npub fn run({s} }}";
        const result = try migrated(a, .{ .dep_name = "std", .dep = dep, .root = try a.print(source, .{program[0]}) });
        try std.testing.expectEqual(1, result.findings);
        try std.testing.expectEqualStrings(try a.print(source, .{program[1]}), result.fixed);
    }
}

test "Z011 fixes a call of a deprecated function whose one statement calls the declaration its doc names: that call, with the call's arguments in place of its parameters, each evaluated as the call evaluated it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const forward = "pub const inner = @import(\"inner.zig\");\n/// Deprecated in favor of `fresh`.\npub fn old(x: u8, y: u8) u8 {\n    return fresh(y, x + 1);\n}\npub fn fresh(x: u8, y: u8) u8 { return x + y; }\n";
    // The replacement spelled through the file's import; an argument the body computes with
    // converted to its parameter's type, as the call converted it.
    const renamed = try migrated(a, .{ .dep = forward, .root = "const d = @import(\"dep\");\npub fn run(v: ?u8) u8 { return d.old(v orelse 2, 3); }" });
    try std.testing.expectEqualStrings("const d = @import(\"dep\");\npub fn run(v: ?u8) u8 { return d.fresh(3, @as(u8, v orelse 2) + 1); }", renamed.fixed);
    // A replacement in another file of the package, and a statement that is the call.
    const moved = try migrated(a, .{ .dep = "pub const inner = @import(\"inner.zig\");\n/// Deprecated, use `inner.set`.\npub fn old(x: *u8) void {\n    inner.set(x, 4);\n}\n", .inner = "pub fn set(x: *u8, v: u8) void { x.* = v; }", .root = "const d = @import(\"dep\");\npub fn run(v: *u8) void { d.old(v); }" });
    try std.testing.expectEqualStrings("const d = @import(\"dep\");\npub fn run(v: *u8) void { d.inner.set(v, 4); }", moved.fixed);
    // Arguments with effects reordered, or one evaluated twice, keep the call.
    const kept = [_][]const u8{
        "const d = @import(\"dep\");\nfn f() u8 { return 1; }\npub fn run() u8 { return d.old(f(), f()); }",
        "const d = @import(\"dep\");\nfn f() u8 { return 1; }\npub fn run() u8 { return d.twice(f()); }",
    };
    const twice = forward ++ "/// Deprecated in favor of `fresh`.\npub fn twice(x: u8) u8 {\n    return fresh(x, x);\n}\n";
    for (kept) |root| {
        const left = try migrated(a, .{ .dep = twice, .root = root });
        try std.testing.expectEqual(1, left.findings);
        try std.testing.expectEqualStrings(root, left.fixed);
    }
    // Beside an argument with effects, a variable or a member another call may write keeps its
    // side of it, as what the body reads itself does; a value nothing writes may move.
    const beside = "/// Deprecated in favor of `fresh`.\npub fn old(x: u8, y: u8) u8 { return fresh(y, x); }\npub fn fresh(x: u8, y: u8) u8 { return x + y; }\npub var count: u8 = 0;\n/// Deprecated in favor of `fresh`.\npub fn counted(x: u8) u8 { return fresh(count, x); }\n/// Deprecated in favor of `fresh`.\npub fn through(p: *u8, x: u8) u8 { return fresh(p.*, x); }\npub fn tick() u8 { count += 1; return count; }\n/// Deprecated in favor of `fresh`.\npub fn ticked(x: u8) u8 { return fresh(tick(), x); }\n";
    const bump = "const d = @import(\"dep\");\nfn bump(p: *u8) u8 { p.* += 1; return p.*; }\n";
    for ([_][2][]const u8{
        .{ "pub fn run() u8 { var n: u8 = 1; return d.old(n, bump(&n)); }", "pub fn run() u8 { var n: u8 = 1; return d.old(n, bump(&n)); }" },
        .{ "pub fn run(s: *[1]u8) u8 { return d.old(s.len, bump(&s[0])); }", "pub fn run(s: *[1]u8) u8 { return d.old(s.len, bump(&s[0])); }" },
        .{ "pub fn run() u8 { return d.counted(bump(&d.count)); }", "pub fn run() u8 { return d.counted(bump(&d.count)); }" },
        .{ "pub fn run(p: *u8) u8 { return d.through(p, bump(p)); }", "pub fn run(p: *u8) u8 { return d.through(p, bump(p)); }" },
        .{ "pub fn run() u8 { _ = bump(&d.count); return d.ticked(d.count); }", "pub fn run() u8 { _ = bump(&d.count); return d.ticked(d.count); }" },
        .{ "pub fn run(v: u8, p: *u8) u8 { _ = bump(p); return d.ticked(v); }", "pub fn run(v: u8, p: *u8) u8 { _ = bump(p); return d.fresh(d.tick(), v); }" },
        .{ "pub fn run(v: u8, p: *u8) u8 { return d.old(v, bump(p)); }", "pub fn run(v: u8, p: *u8) u8 { return d.fresh(bump(p), v); }" },
    }) |case| {
        const result = try migrated(a, .{ .dep = beside, .root = try std.mem.concat(a, u8, &.{ bump, case[0] }) });
        try std.testing.expectEqual(1, result.findings);
        try std.testing.expectEqualStrings(try std.mem.concat(a, u8, &.{ bump, case[1] }), result.fixed);
    }
    // Pure arguments may be reordered and repeated.
    const reordered = try migrated(a, .{ .dep = twice, .root = "const d = @import(\"dep\");\npub fn run(v: u8) u8 { return d.old(v, 2) + d.twice(v); }" });
    try std.testing.expectEqualStrings("const d = @import(\"dep\");\npub fn run(v: u8) u8 { return d.fresh(2, @as(u8, v) + 1) + d.fresh(v, v); }", reordered.fixed);
    // A body that reads where it is written, or calls what its doc does not name, is no forward.
    const not_forwards = [_][]const u8{
        "/// Deprecated in favor of `fresh`.\npub fn old() u8 {\n    return fresh(@sizeOf(@This()));\n}\npub fn fresh(x: usize) u8 { return @intCast(x); }\n",
        "/// Deprecated in favor of `fresh`.\npub fn old() u8 {\n    return other();\n}\npub fn fresh() u8 { return 1; }\npub fn other() u8 { return 2; }\n",
    };
    for (not_forwards) |dep| {
        const root = "const d = @import(\"dep\");\npub fn run() u8 { return d.old(); }";
        const left = try migrated(a, .{ .dep = dep, .root = root });
        try std.testing.expectEqual(1, left.findings);
        try std.testing.expectEqualStrings(root, left.fixed);
    }
}

test "Z011's fix of a call to a forward keeps the types the function wrote: an argument goes where its parameter's type is taken, or is converted to it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Case = struct { dep: []const u8, run: []const u8, fixed: ?[]const u8 };
    const old = "/// Deprecated in favor of `fresh`.\n";
    for ([_]Case{
        // The parameter's `u8` cut `v` down to a byte; the replacement takes a `u32`.
        .{ .dep = old ++ "pub fn old(n: u8) u32 { return fresh(n); }\npub fn fresh(n: u32) u32 { return n; }", .run = "pub fn run(v: u32) u32 { return d.old(@truncate(v)); }", .fixed = "pub fn run(v: u32) u32 { return d.fresh(@as(u8, @truncate(v))); }" },
        // An `anytype` takes what it is given.
        .{ .dep = old ++ "pub fn old(n: u8) u8 { return fresh(n); }\npub fn fresh(n: anytype) u8 { return n; }", .run = "pub fn run() u8 { return d.old(3); }", .fixed = "pub fn run() u8 { return d.fresh(@as(u8, 3)); }" },
        // A type no other file can be sure to spell: no fix.
        .{ .dep = "const Small = u8;\n" ++ old ++ "pub fn old(n: Small) u32 { return fresh(n); }\npub fn fresh(n: u32) u32 { return n; }", .run = "pub fn run(v: u32) u32 { return d.old(@truncate(v)); }", .fixed = null },
        // A result of another type.
        .{ .dep = old ++ "pub fn old(n: u8) u32 { return fresh(n); }\npub fn fresh(n: u8) u8 { return n; }", .run = "pub fn run(v: u8) u32 { return d.old(v) * 200; }", .fixed = null },
        // One type through an alias, a type parameter, a slice's constness and a field of a literal.
        .{ .dep = "const Small = u8;\n" ++ old ++ "pub fn old(n: Small) Small { return fresh(n); }\npub fn fresh(n: Small) Small { return n; }", .run = "pub fn run(v: u32) u8 { return d.old(@truncate(v)); }", .fixed = "pub fn run(v: u32) u8 { return d.fresh(@truncate(v)); }" },
        .{ .dep = old ++ "pub fn old(comptime T: type, n: []const T) T { return fresh(T, n); }\npub fn fresh(comptime U: type, n: []const U) U { return n[0]; }", .run = "pub fn run() u8 { return d.old(u8, &.{ 1, 2 }); }", .fixed = "pub fn run() u8 { return d.fresh(u8, &.{ 1, 2 }); }" },
        .{ .dep = old ++ "pub fn old(n: []u8) usize { return fresh(n); }\npub fn fresh(n: []const u8) usize { return n.len; }", .run = "pub fn run(p: *const [4]u8) usize { return d.old(@constCast(p)); }", .fixed = "pub fn run(p: *const [4]u8) usize { return d.fresh(@as([]u8, @constCast(p))); }" },
        .{ .dep = "pub const Options = struct { n: u8 };\n" ++ old ++ "pub fn old(n: u8) u8 { return fresh(.{ .n = n }); }\npub fn fresh(o: Options) u8 { return o.n; }", .run = "pub fn run(v: u32) u8 { return d.old(@truncate(v)); }", .fixed = "pub fn run(v: u32) u8 { return d.fresh(.{ .n = @truncate(v) }); }" },
    }) |case| {
        const head = "const d = @import(\"dep\");\n";
        const root = try std.mem.concat(a, u8, &.{ head, case.run });
        const result = try migrated(a, .{ .dep = case.dep, .root = root });
        try std.testing.expectEqual(1, result.findings);
        try std.testing.expectEqualStrings(try std.mem.concat(a, u8, &.{ head, case.fixed orelse case.run }), result.fixed);
    }
}

test "Z011's fix of a call to a forward leaves the call where its body evaluates an argument with effects on some of its ways only" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "const d = @import(\"dep\");\nfn bump(p: *u8) u8 { p.* += 1; return p.*; }\n";
    const tail = "\npub fn fresh(x: u8) u8 { return x; }";
    for ([_][]const u8{
        "pub fn old(x: ?u8, y: u8) u8 { return fresh(x orelse y); }",
        "pub fn old(x: ?u8, y: u8) u8 { return fresh(if (x == null) y else 0); }",
        "pub fn old(x: ?u8, y: u8) u8 { return fresh(switch (x orelse 0) { 0 => y, else => 1 }); }",
    }) |old| {
        const dep = try std.mem.concat(a, u8, &.{ "/// Deprecated in favor of `fresh`.\n", old, tail });
        const root = head ++ "pub fn run(v: ?u8, p: *u8) u8 { return d.old(v, bump(p)); }";
        const result = try migrated(a, .{ .dep = dep, .root = root });
        try std.testing.expectEqual(1, result.findings);
        try std.testing.expectEqualStrings(root, result.fixed);
    }
    // The side always evaluated takes it.
    const dep = "/// Deprecated in favor of `fresh`.\npub fn old(x: u8) u8 { return fresh(if (x == 0) 1 else 2); }" ++ tail;
    const result = try migrated(a, .{ .dep = dep, .root = head ++ "pub fn run(p: *u8) u8 { return d.old(bump(p)); }" });
    try std.testing.expectEqualStrings(head ++ "pub fn run(p: *u8) u8 { return d.fresh(if (@as(u8, bump(p)) == 0) 1 else 2); }", result.fixed);
}

test "Z011 fixes a forward that catches its replacement's every error as null: `old(x) orelse y` becomes `new(x) catch y`, any other read `new(x) catch null`" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const dep = "/// Deprecated in favor of `fresh`.\npub fn old(n: u8) ?u8 {\n    return fresh(n) catch |err| switch (err) {\n        error.Missing => null,\n    };\n}\npub fn fresh(n: u8) error{Missing}!u8 {\n    if (n == 0) return error.Missing;\n    return n;\n}\n";
    const cases = [_][2][]const u8{
        .{ "pub fn run(v: u8) u8 { return d.old(v) orelse 3; }", "pub fn run(v: u8) u8 { return d.fresh(v) catch 3; }" },
        .{ "pub fn run(v: u8) u8 { if (d.old(v)) |x| return x; return 0; }", "pub fn run(v: u8) u8 { if (d.fresh(v) catch null) |x| return x; return 0; }" },
        .{ "pub fn run(v: u8) u8 { return d.old(v).?; }", "pub fn run(v: u8) u8 { return (d.fresh(v) catch null).?; }" },
    };
    for (cases) |case| {
        const head = "const d = @import(\"dep\");\n";
        const fixed = try migrated(a, .{ .dep = dep, .root = try std.mem.concat(a, u8, &.{ head, case[0] }) });
        try std.testing.expectEqualStrings(try std.mem.concat(a, u8, &.{ head, case[1] }), fixed.fixed);
    }
    // A replacement whose payload may be null itself: `orelse` still reads that null.
    const nullable = "/// Deprecated in favor of `fresh`.\npub fn old(n: u8) ?u8 { return fresh(n) catch null; }\npub fn fresh(n: u8) error{Bad}!?u8 { return if (n == 0) error.Bad else null; }\n";
    const kept_null = try migrated(a, .{ .dep = nullable, .root = "const d = @import(\"dep\");\npub fn run(v: u8) u8 { return d.old(v) orelse 3; }" });
    try std.testing.expectEqualStrings("const d = @import(\"dep\");\npub fn run(v: u8) u8 { return (d.fresh(v) catch null) orelse 3; }", kept_null.fixed);
    // A catch that keeps an error is no forward of this kind.
    const keeps = "/// Deprecated in favor of `fresh`.\npub fn old(n: u8) ?u8 {\n    return fresh(n) catch |err| switch (err) {\n        error.Missing => null,\n        error.Other => 1,\n    };\n}\npub fn fresh(n: u8) error{ Missing, Other }!u8 {\n    if (n == 0) return error.Missing;\n    return n;\n}\n";
    const root = "const d = @import(\"dep\");\npub fn run(v: u8) u8 { return d.old(v) orelse 3; }";
    try std.testing.expectEqualStrings(root, (try migrated(a, .{ .dep = keeps, .root = root })).fixed);
}

test "Z011 rewrites std's copyForwards and copyBackwards as @memmove, where the type and the source it drops or reads twice have no effects" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const std_root = "pub const mem = @import(\"inner.zig\");";
    const mem = "/// This function is deprecated; use @memmove instead.\npub fn copyForwards(comptime T: type, dest: []T, source: []const T) void {\n    for (dest[0..source.len], source) |*d, s| d.* = s;\n}\n";
    const moved = try migrated(a, .{ .dep_name = "std", .dep = std_root, .inner = mem, .root = "const std = @import(\"std\");\npub fn run(x: []u8, y: []const u8) void { std.mem.copyForwards(u8, x[1..], y); }" });
    try std.testing.expectEqualStrings("pub fn run(x: []u8, y: []const u8) void { @memmove(x[1..][0..y.len], y); }", moved.fixed);
    const effects = "const std = @import(\"std\");\nfn f() []const u8 { return \"ab\"; }\npub fn run(x: []u8) void { std.mem.copyForwards(u8, x, f()); }";
    const kept = try migrated(a, .{ .dep_name = "std", .dep = std_root, .inner = mem, .root = effects });
    try std.testing.expectEqual(1, kept.findings);
    try std.testing.expectEqualStrings(effects, kept.fixed);
    // Not std's: the same function of another package is no entry.
    const other = "const d = @import(\"dep\");\npub fn run(x: []u8, y: []const u8) void { d.mem.copyForwards(u8, x, y); }";
    try std.testing.expectEqualStrings(other, (try migrated(a, .{ .dep = std_root, .inner = mem, .root = other })).fixed);
}

test "Z011 renames what Zig 0.17 deprecates in the compiler's builtin module, read through its import and lexical aliases" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const renamed = try migrated(a, .{ .dep = "", .root = "const builtin = @import(\"builtin\");\nconst b = builtin;\npub fn run() bool { return builtin.os.tag == .linux and b.mode == .debug and @import(\"builtin\").object_format == .elf and builtin.cpu.arch == .x86_64 and builtin.abi == .gnu; }" });
    try std.testing.expectEqual(5, renamed.findings);
    try std.testing.expectEqualStrings("const builtin = @import(\"builtin\");\nconst b = builtin;\npub fn run() bool { return builtin.target.os.tag == .linux and b.optimize == .debug and @import(\"builtin\").target.ofmt == .elf and builtin.target.cpu.arch == .x86_64 and builtin.target.abi == .gnu; }", renamed.fixed);
    // A member of that name on anything else, and the current names, are not.
    try std.testing.expectEqual(0, (try migrated(a, .{ .dep = "pub const os: u8 = 1;", .root = "const builtin = @import(\"builtin\");\nconst d = @import(\"dep\");\npub fn run() bool { return d.os == 1 and builtin.target.os.tag == .linux and builtin.optimize == .debug; }" })).findings);
}

// What a read of std's runtime safety asks follows from what it gates: a package's own checks, or
// what std does with memory it frees. The rewrite holds in a mixed-mode build only for the first.
test "Z011 rewrites a read of std's runtime safety to the module's own where it gates the module's checks, and gives no fix where it may ask what std does" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const dep = "pub const debug = struct {\n /// Deprecated: callsites want their own module's mode.\n pub const runtime_safety = true;\n pub fn assert(ok: bool) void { if (!ok) unreachable; }\n};";
    const fixed = [_][2][]const u8{
        // An `if` of its own in a body, and one part of a condition there.
        .{ "const std = @import(\"std\");\npub fn run(n: u8) void {\n    if (std.debug.runtime_safety) std.debug.assert(n != 0);\n    if (std.debug.runtime_safety and n > 1) @panic(\"n\");\n}", "const std = @import(\"std\");\npub fn run(n: u8) void {\n    if (comptime @import(\"builtin\").optimize.runtimeSafety()) std.debug.assert(n != 0);\n    if ((comptime @import(\"builtin\").optimize.runtimeSafety()) and n > 1) @panic(\"n\");\n}" },
        // The file's constant, its readers as they were, by the file's name for builtin; std, read
        // nowhere else, goes.
        .{ "const std = @import(\"std\");\nconst compiler = @import(\"builtin\");\nconst checked = std.debug.runtime_safety;\nlive: if (checked) bool else void = if (checked) true else {},\npub fn run(s: *@This()) void {\n    if (checked and !s.live) @panic(\"dead\");\n    if (checked) s.live = false;\n}", "const compiler = @import(\"builtin\");\nconst checked = compiler.optimize.runtimeSafety();\nlive: if (checked) bool else void = if (checked) true else {},\npub fn run(s: *@This()) void {\n    if (checked and !s.live) @panic(\"dead\");\n    if (checked) s.live = false;\n}" },
        // A field's type is read as the file is compiled, where `comptime` is refused.
        .{ "const std = @import(\"std\");\nbound: if (std.debug.runtime_safety) u8 else void,\npub fn run(s: @This()) void {\n    if (std.debug.runtime_safety) std.debug.assert(s.bound != 0);\n}", "const std = @import(\"std\");\nbound: if (@import(\"builtin\").optimize.runtimeSafety()) u8 else void,\npub fn run(s: @This()) void {\n    if (comptime @import(\"builtin\").optimize.runtimeSafety()) std.debug.assert(s.bound != 0);\n}" },
        // A test runs in the root module alone, whose mode is std's.
        .{ "const std = @import(\"std\");\ntest {\n    if (!std.debug.runtime_safety) return;\n}", "test {\n    if (!(comptime @import(\"builtin\").optimize.runtimeSafety())) return;\n}" },
    };
    for (fixed) |each| {
        const got = try migrated(a, .{ .dep_name = "std", .dep = dep, .root = each[0] });
        try std.testing.expectEqualStrings(each[1], got.fixed);
    }
    const kept = [_][]const u8{
        // Whether std filled what it freed: an answer, not a check (shakedown's Erased).
        "const std = @import(\"std\");\npub fn overwritten(n: u8) bool {\n    if (!std.debug.runtime_safety or n == 0) return false;\n    return n == 0xaa;\n}",
        "const std = @import(\"std\");\npub fn sees() bool { return std.debug.runtime_safety; }",
        // Both arms do something, and a gate with no check in it.
        "const std = @import(\"std\");\npub fn run(n: u8) u8 { return if (std.debug.runtime_safety) n else n + 1; }",
        "const std = @import(\"std\");\npub fn run(n: *u8) void { if (std.debug.runtime_safety) n.* = 0xaa; }",
        // A public constant is another package's to read.
        "const std = @import(\"std\");\npub const checked = std.debug.runtime_safety;\npub fn run(n: u8) void { if (checked) std.debug.assert(n != 0); }",
        // One read that asks of std keeps every read of the file.
        "const std = @import(\"std\");\npub fn run(n: u8) void { if (std.debug.runtime_safety) std.debug.assert(n != 0); }\npub fn sees() bool { return std.debug.runtime_safety; }",
    };
    for (kept) |root| {
        const got = try migrated(a, .{ .dep_name = "std", .dep = dep, .root = root });
        try std.testing.expect(got.findings != 0);
        try std.testing.expectEqualStrings(root, got.fixed);
    }
}

test "fixes that rewrite a private import's last use take the import, whichever rule's they are; one named again, public, or read elsewhere stays" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const dep = "pub const debug = struct {\n /// Deprecated: callsites want their own module's mode.\n pub const runtime_safety = true;\n};\n/// Deprecated: use `mem.fresh`.\npub const old = mem.fresh;\npub const mem = struct { pub const fresh: u8 = 1; };";
    const cases = [_][2][]const u8{
        // Two findings hold the last two uses, and a comment's std is none.
        .{ "//! std's.\nconst std = @import(\"std\");\n\ntest {\n    if (std.debug.runtime_safety and std.debug.runtime_safety) return;\n}\n", "//! std's.\n\ntest {\n    if ((comptime @import(\"builtin\").optimize.runtimeSafety()) and (comptime @import(\"builtin\").optimize.runtimeSafety())) return;\n}\n" },
        // Its doc comment goes with it: what follows takes none, or another's.
        .{ "const other = 1;\n/// The standard library,\n/// for its modes.\nconst std = @import(\"std\");\ntest {\n    if (std.debug.runtime_safety) return;\n    _ = other;\n}\n", "const other = 1;\ntest {\n    if (comptime @import(\"builtin\").optimize.runtimeSafety()) return;\n    _ = other;\n}\n" },
        // The rewrite names the import itself.
        .{ "const std = @import(\"std\");\npub const n = std.old;\n", "const std = @import(\"std\");\npub const n = std.mem.fresh;\n" },
        .{ "pub const std = @import(\"std\");\ntest {\n    if (std.debug.runtime_safety) return;\n}\n", "pub const std = @import(\"std\");\ntest {\n    if (comptime @import(\"builtin\").optimize.runtimeSafety()) return;\n}\n" },
        .{ "const std = @import(\"std\");\ntest {\n    if (std.debug.runtime_safety) return;\n    _ = @field(@This(), \"std\");\n}\n", "const std = @import(\"std\");\ntest {\n    if (comptime @import(\"builtin\").optimize.runtimeSafety()) return;\n    _ = @field(@This(), \"std\");\n}\n" },
        // An import the source did not use is another rule's finding.
        .{ "const std = @import(\"std\");\nconst unread = @import(\"std\");\npub const n = std.old;\n", "const std = @import(\"std\");\nconst unread = @import(\"std\");\npub const n = std.mem.fresh;\n" },
    };
    for (cases) |each| try std.testing.expectEqualStrings(each[1], (try migrated(a, .{ .dep_name = "std", .dep = dep, .root = each[0] })).fixed);
}

test "Z011's fix of a call to a forward ends the line of a multiline string it moves: what follows is no part of the string" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const dep = "/// Deprecated in favor of `fresh`.\npub fn old(a: []const u8, b: u8) u8 { return fresh(a, b); }\npub fn fresh(a: []const u8, b: u8) u8 { return a[b]; }";
    const Case = struct { argument: []const u8, fixed: []const u8 };
    for ([_]Case{
        .{ .argument = "\\\\text", .fixed = "\\\\text\n" },
        .{ .argument = "\"a\" ++\n    \\\\text", .fixed = "\"a\" ++\n    \\\\text\n" },
    }) |case| {
        const root = try a.print("const d = @import(\"dep\");\npub fn run() u8 {{ return d.old(\n    {s}\n, 3); }}", .{case.argument});
        const result = try migrated(a, .{ .root = root, .dep = dep });
        try std.testing.expectEqual(1, result.findings);
        try std.testing.expectEqualStrings(try a.print("const d = @import(\"dep\");\npub fn run() u8 {{ return d.fresh({s}, 3); }}", .{case.fixed}), result.fixed);
        const tree = try std.zig.Ast.parse(a, try a.dupeSentinel(u8, result.fixed, 0), .{ .mode = .zig });
        try std.testing.expectEqual(0, tree.errors.len);
    }
}
