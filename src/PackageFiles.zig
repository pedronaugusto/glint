//! A package on disk as its lint reads one: the package a path belongs to (`packageAt`), the files
//! the lint checks (`select`), and the modules its build says it exports (`exports`). The command line
//! given a directory and a gate over the whole package take the files from here, so both check the same.
const std = @import("std");
const aegis = @import("aegis");
const File = @import("File.zig");
const Policy = @import("Policy.zig");
const Rule = @import("Rule.zig");
const Ast = std.zig.Ast;
const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;

/// The package `directory`, a canonical path, belongs to: the nearest directory from it up that holds a
/// `build.zig.zon` or a `glint.json`. Null where there is none, and for what a build made or a hidden
/// directory holds below the package's own (`.zig-cache/o/...`), which is no source of it.
pub fn packageAt(a: Allocator, io: std.Io, directory: []const u8) (Dir.AccessError || error{OutOfMemory})!?[]const u8 {
    var at: ?[]const u8 = directory;
    while (at) |here| : (at = Dir.path.dirname(here)) {
        for ([_][]const u8{ Policy.manifest_path, Policy.document_path }) |name| if (try exists(a, io, .cwd(), here, name)) return here;
        if (Policy.generated(Dir.path.basename(here))) return null;
    }
    return null;
}

/// The files a package's lint checks, by their path from its directory, `/` between the parts, in order.
pub const Selected = struct {
    files: []const []const u8,
    /// Each entry of glint.json's `paths` that is not there, as it is written.
    absent: []const []const u8 = &.{},
    /// Each that is neither a Zig file nor a directory.
    other: []const []const u8 = &.{},
};

/// Every Zig file the package at `directory` ships, `build.zig`, those of the directories a repository
/// keeps code in beside them, and what glint.json's `paths` adds (`Policy.roots`), each admitted by
/// `Policy.selects`. What ships is taken whole, a nested package among it, as it reaches the package's
/// users; beside it a nested build is left to its own lint.
pub fn select(a: Allocator, io: std.Io, directory: Dir, policy: *const Policy) !Selected {
    var walk: Walk = .{ .a = a, .io = io, .directory = .of(directory) };
    var absent: std.ArrayList([]const u8) = .empty;
    var other: std.ArrayList([]const u8) = .empty;
    for (policy.roots()) |root| {
        const stat = directory.statFile(io, if (root.path.len == 0) "." else root.path, .{}) catch |err| switch (err) {
            error.FileNotFound => {
                if (root.named) |path| try absent.append(a, path);
                continue;
            },
            else => return err,
        };
        const whole = root.scope == .ships;
        if (stat.kind == .directory) {
            if (whole or !try walk.nested(root.path)) try walk.collect(root.path, whole, policy);
        } else if (std.mem.endsWith(u8, root.path, ".zig")) {
            try walk.admit(root.path, policy);
        } else if (root.named) |path| try other.append(a, path);
    }
    return .{ .files = walk.sorted(), .absent = absent.items, .other = other.items };
}

/// Every Zig file under `directory`, which is in no package: a build of its own below it, a hidden
/// directory and a build's output are left out.
pub fn loose(a: Allocator, io: std.Io, directory: Dir) !Selected {
    var walk: Walk = .{ .a = a, .io = io, .directory = .of(directory) };
    try walk.collect("", false, null);
    return .{ .files = walk.sorted() };
}

const Walk = struct {
    a: Allocator,
    io: std.Io,
    /// The caller's, who closes it.
    directory: aegis.own.Unowned(Dir),
    found: std.array_hash_map.String(void) = .empty,

    /// The files under `root`, those of a nested build among them where `whole`.
    fn collect(walk: *Walk, root: []const u8, whole: bool, policy: ?*const Policy) !void {
        var dir = try walk.directory.get().openDir(walk.io, if (root.len == 0) "." else root, .{ .iterate = true });
        defer dir.close(walk.io);
        var walker = try dir.walkSelectively(walk.a);
        defer walker.deinit();
        while (try walker.next(walk.io)) |entry| {
            const below = try Rule.slashed(walk.a, entry.path);
            const path = if (root.len == 0) below else try walk.a.print("{s}/{s}", .{ root, below });
            if (entry.kind == .directory) {
                if (!Policy.generated(entry.basename) and (whole or !try walk.nested(path))) try walker.enter(walk.io, entry);
            } else if (entry.kind == .file) try walk.admit(path, policy);
        }
    }

    /// Adds the file at `path` where `policy` checks it; with none, any Zig file.
    fn admit(walk: *Walk, path: []const u8, policy: ?*const Policy) !void {
        const taken = if (policy) |of| try of.selects(path, walk) != null else std.mem.endsWith(u8, path, ".zig");
        if (taken) try walk.found.put(walk.a, path, {});
    }

    /// Whether `path` is a build of its own, one with a `build.zig.zon` or a `build.zig`: only that
    /// build maps what its files import. Asked by `Policy.selects` too.
    pub fn nested(walk: *Walk, path: []const u8) !bool {
        for ([_][]const u8{ Policy.manifest_path, "build.zig" }) |name| if (try exists(walk.a, walk.io, walk.directory.get(), path, name)) return true;
        return false;
    }

    fn sorted(walk: *Walk) []const []const u8 {
        std.mem.sort([]const u8, walk.found.keys(), {}, struct {
            fn less(_: void, x: []const u8, y: []const u8) bool {
                return std.mem.lessThan(u8, x, y);
            }
        }.less);
        return walk.found.keys();
    }
};

fn exists(a: Allocator, io: std.Io, directory: Dir, path: []const u8, name: []const u8) (Dir.AccessError || error{OutOfMemory})!bool {
    directory.access(io, try Dir.path.join(a, &.{ path, name }), .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    return true;
}

/// The roots of the modules a build script exports, as it writes them.
pub const Exports = struct {
    roots: []const []const u8,
    /// Whether it exports one whose root is written in a way that is not read.
    unread: bool,
};

/// The root of each `b.addModule("name", .{ .root_source_file = b.path("src/x.zig"), ... })` of the build
/// script `source`, by its path from the package. A root given any other way is not read, and said so:
/// glint runs no build. `source` may be anything: one that does not parse, or is past the budget every
/// file is read under, has nothing read.
pub fn exports(a: Allocator, source: [:0]const u8) error{OutOfMemory}!Exports {
    const unread_whole: Exports = .{ .roots = &.{}, .unread = true };
    const tree = try File.parse(a, source, .zig) orelse return unread_whole;
    if (tree.errors.len != 0) return unread_whole;
    var roots: std.ArrayList([]const u8) = .empty;
    var unread = false;
    for (0..tree.nodes.len) |i| {
        var buffer: [1]Ast.Node.Index = undefined;
        const call = tree.fullCall(&buffer, @fromBackingInt(@intCast(i))) orelse continue;
        const builder = receiverOf(&tree, call, "addModule") orelse continue;
        const root = if (call.ast.params.len == 2) try rootOf(a, &tree, builder, call.ast.params[1]) else null;
        if (root) |path| try roots.append(a, path) else unread = true;
    }
    return .{ .roots = roots.items, .unread = unread };
}

/// The name `call` calls the member `member` of (`b` of `b.path(...)`); null for any other call.
fn receiverOf(tree: *const Ast, call: Ast.full.Call, member: []const u8) ?[]const u8 {
    if (tree.nodeTag(call.ast.fn_expr) != .field_access) return null;
    const receiver, const name = tree.nodeData(call.ast.fn_expr).node_and_token;
    if (tree.nodeTag(receiver) != .identifier or !std.mem.eql(u8, tree.tokenSlice(name), member)) return null;
    return tree.getNodeSource(receiver);
}

/// The path of the literal `.{ .root_source_file = b.path("...") }` that `options` is, `b` being `builder`.
fn rootOf(a: Allocator, tree: *const Ast, builder: []const u8, options: Ast.Node.Index) error{OutOfMemory}!?[]const u8 {
    var buffer: [2]Ast.Node.Index = undefined;
    const literal = tree.fullStructInit(&buffer, options) orelse return null;
    for (literal.ast.fields) |value| {
        // A field's value stands after its name and `=`.
        if (!std.mem.eql(u8, tree.tokenSlice(tree.firstToken(value) - 2), "root_source_file")) continue;
        var argument: [1]Ast.Node.Index = undefined;
        const call = tree.fullCall(&argument, value) orelse return null;
        const of = receiverOf(tree, call, "path") orelse return null;
        if (!std.mem.eql(u8, of, builder) or call.ast.params.len != 1 or tree.nodeTag(call.ast.params[0]) != .string_literal) return null;
        return std.zig.string_literal.parseAlloc(a, tree.getNodeSource(call.ast.params[0])) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidLiteral => return null,
        };
    }
    return null;
}

test "package files: what the lint checks is what ships, the build script, the code beside it and paths" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    for ([_][]const u8{ "src/a.zig", "src/b/c.zig", "src/b/kept/build.zig", "src/b/kept/d.zig", "src/.hidden/e.zig", "src/data.txt", "build.zig", "bench/f.zig", "bench/apart/build.zig", "bench/apart/g.zig", "tools/h.zig", "tools/zig-out/i.zig", "loose/j.zig", "ci/build.zig.zon", "ci/k.zig" }) |path| {
        try tmp.dir.createDirPath(io, Dir.path.dirname(path) orelse ".");
        try tmp.dir.writeFile(io, .{ .sub_path = path, .data = "" });
    }
    var policy = try Policy.read(a, "{\"paths\": [\"tools\", \"gone\", \"src/data.txt\"]}", ".{ .name = .p, .version = \"0.1.0\", .fingerprint = 0x1, .paths = .{\"src\"} }", .{});
    defer policy.deinit();
    const found = try select(a, io, tmp.dir, &policy);
    const expected = [_][]const u8{ "bench/f.zig", "build.zig", "src/a.zig", "src/b/c.zig", "src/b/kept/build.zig", "src/b/kept/d.zig", "tools/h.zig" };
    try std.testing.expectEqual(expected.len, found.files.len);
    for (expected, found.files) |path, file| try std.testing.expectEqualStrings(path, file);
    try std.testing.expectEqualStrings("gone", found.absent[0]);
    try std.testing.expectEqualStrings("src/data.txt", found.other[0]);
    // In no package: every Zig file but a nested build's, here `src/b/kept`, `bench/apart` and `ci`.
    const all = [_][]const u8{ "bench/f.zig", "build.zig", "loose/j.zig", "src/a.zig", "src/b/c.zig", "tools/h.zig" };
    const every = try loose(a, io, tmp.dir);
    try std.testing.expectEqual(all.len, every.files.len);
    for (all, every.files) |path, file| try std.testing.expectEqualStrings(path, file);
    // `ci` is a package, `src` is of none: the walk up stops where the build keeps what it makes.
    const at = try tmp.dir.realPathFileAlloc(io, "ci", a);
    try std.testing.expectEqualStrings(at, (try packageAt(a, io, at)).?);
    try std.testing.expectEqual(null, try packageAt(a, io, try tmp.dir.realPathFileAlloc(io, "src/b", a)));
}

test "package files: a build script's exported roots are read where it writes them, and said to be unread elsewhere" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const plain = try exports(a, "pub fn build(b: *B) void {\n    const m = b.addModule(\"x\", .{ .target = t, .root_source_file = b.path(\"src/x.zig\") });\n    _ = b.createModule(.{ .root_source_file = b.path(\"src/main.zig\") });\n    _ = m;\n}\n");
    try std.testing.expectEqual(1, plain.roots.len);
    try std.testing.expectEqualStrings("src/x.zig", plain.roots[0]);
    try std.testing.expect(!plain.unread);
    for ([_][:0]const u8{
        "fn f(b: *B) void { _ = b.addModule(\"x\", options); }",
        "fn f(b: *B) void { _ = b.addModule(\"x\", .{ .root_source_file = files.add(\"x.zig\", bytes) }); }",
        "fn f(b: *B) void { _ = b.addModule(\"x\", .{ .root_source_file = other.path(\"src/x.zig\") }); }",
        "fn f(b: *B) void { _ = b.addModule(\"x\", .{ .root_source_file = b.path(name) }); }",
        "fn f( {",
        "fn f() void { _ = " ++ @as([100_000:0]u8, @splat('(')) ++ "; }",
    }) |source| {
        const other = try exports(a, source);
        try std.testing.expect(other.unread and other.roots.len == 0);
    }
}
