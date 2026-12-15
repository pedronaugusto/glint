//! What Zig 0.17, the release glint is built with, deprecated that its own source does not say
//! how to follow: Z011's fixes beyond an alias's target and a forward's call (Deprecated.zig,
//! Forward.zig). A std entry applies where the std the run reads has the function and
//! deprecates it; a builtin entry renames a declaration of the compiler's `@import("builtin")`,
//! which no run reads, so it is checked against this compiler's own.
const std = @import("std");
const builtin = @import("builtin");
const Ast = std.zig.Ast;
const binding = @import("binding.zig");
const Context = @import("RuleContext.zig");
const Forward = @import("Forward.zig");
const Governed = @import("Governed.zig");
const Report = @import("Report.zig");

/// std's functions `old(T, dest, source)` that copy as `@memmove(dest[0..source.len], source)`
/// does, by their path from std's root.
pub const memmove = [_][]const u8{ "mem.copyForwards", "mem.copyBackwards" };

/// A declaration of `@import("builtin")` deprecated for another, by its path from that module.
pub const Renamed = struct { old: []const u8, new: []const u8 };

pub const builtin_renamed = [_]Renamed{
    .{ .old = "os", .new = "target.os" },
    .{ .old = "cpu", .new = "target.cpu" },
    .{ .old = "abi", .new = "target.abi" },
    .{ .old = "object_format", .new = "target.ofmt" },
    .{ .old = "mode", .new = "optimize" },
};

/// A std declaration Zig 0.17 deprecates ahead of a replacement that does its job, by its path
/// from std's root, and why the replacement does not: Z011 reports none (a reference has nothing
/// to follow yet). An entry goes when the Zig glint is built with gives the replacement; a test
/// fails when that std no longer declares it.
pub const Unready = struct { path: []const u8, why: []const u8 };

pub const unready = [_]Unready{
    .{ .path = "Build.Step.Run.StdIo.zig_test", .why = "`.protocol` passes the test runner no argv (its cache directory and seed) and cannot fuzz (0.17's build runner: \"protocol fuzz unimplemented\"); std's own `addRunArtifact` still sets `.zig_test`" },
};

/// Whether `decl` is std's declaration at an `unready` entry's path.
pub fn isUnready(c: *Context, decl: binding.Decl) Context.Error!bool {
    for (unready) |entry| if (try Governed.isStd(c, decl, entry.path) == .yes) return true;
    return false;
}

/// The rename of `@import("builtin")`'s member `name`, null where it is current.
pub fn builtinRenamed(name: []const u8) ?[]const u8 {
    for (builtin_renamed) |entry| if (std.mem.eql(u8, entry.old, name)) return entry.new;
    return null;
}

/// The fix of a call whose callee is `callee_expr`, of std's deprecated `function`, where that is
/// a `memmove` entry: `@memmove(dest[0..source.len], source)`; none where the call's type argument
/// or its source, which the rewrite drops or reads twice, has effects.
pub fn memmoveFix(c: *Context, callee_expr: Ast.Node.Index, function: binding.Decl) Context.Error![]const Report.Edit {
    const named = for (memmove) |path| {
        if (try Governed.isStd(c, function, path) == .yes) break true;
    } else false;
    if (!named or !try copies(c, function)) return &.{};
    const call = (try Forward.callOf(c, callee_expr)) orelse return &.{};
    if (call.modifier != null or call.receiver != .none) return &.{};
    const args = switch (call.args) {
        .known => |known| known,
        .unknown => return &.{},
    };
    if (args.len != 3) return &.{};
    const tree = &c.project.at(c.file).file.tree;
    if (!Forward.pure(tree, args[0]) or !Forward.pure(tree, args[2])) return &.{};
    const dest = try Forward.argumentText(c, tree, args[1]);
    const source = try Forward.argumentText(c, tree, args[2]);
    return c.allocator.dupe(Report.Edit, &.{.{
        .start = tree.tokenStart(tree.firstToken(call.node)),
        .end = tree.tokenToSpan(tree.lastToken(call.node)).end,
        .text = try c.allocator.print("@memmove({s}[0..{s}.len], {s})", .{ dest, source, source }),
    }});
}

/// The fix of a literal that sets std's deprecated `Build.LazyPath.cwd_relative`, `field`: the call
/// its doc comment names, made on the graph of the builder the function takes
/// (`.{ .cwd_relative = path }` -> `b.graph.cwdRelativePath(path)`). None where the function takes
/// no `*std.Build`, or discards it (`_ = b;`, which Zig refuses beside a use), or where an address is
/// taken around the literal: a constant's lives for the program, a call's result for its statement.
pub fn cwdPathFix(c: *Context, literal: Ast.Node.Index, field: binding.Decl) Context.Error![]const Report.Edit {
    if (try Governed.isStd(c, field, "Build.LazyPath.cwd_relative") != .yes) return &.{};
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    var init_buffer: [2]Ast.Node.Index = undefined;
    const written = tree.fullStructInit(&init_buffer, literal) orelse return &.{};
    if (written.ast.fields.len != 1) return &.{};
    const function = c.functionHolding(c.file, literal) orelse return &.{};
    var up = model.parentOf(literal);
    while (up) |parent| : (up = model.parentOf(parent)) switch (tree.nodeTag(parent)) {
        .address_of, .@"comptime" => return &.{},
        .fn_decl => break,
        else => {},
    };
    const builder = (try builderParameter(c, function)) orelse return &.{};
    return c.allocator.dupe(Report.Edit, &.{.{
        .start = tree.tokenStart(tree.firstToken(literal)),
        .end = tree.tokenToSpan(tree.lastToken(literal)).end,
        .text = try c.allocator.print("{s}.graph.cwdRelativePath({s})", .{ builder, try Forward.argumentText(c, tree, written.ast.fields[0]) }),
    }});
}

/// The name of the first parameter `function`, of the checked file, writes as a `*std.Build` and
/// does not discard.
fn builderParameter(c: *Context, function: binding.Decl) Context.Error!?[]const u8 {
    const tree = &c.project.at(function.file).file.tree;
    var buffer: [1]Ast.Node.Index = undefined;
    const proto = tree.fullFnProto(&buffer, c.project.at(function.file).model.declarations[@backingInt(function.index)].node) orelse return null;
    var it = proto.iterate(tree);
    while (it.next()) |param| {
        const name = param.name_token orelse continue;
        const pointer = tree.fullPtrType(param.type_expr orelse continue) orelse continue;
        if (pointer.size != .one or pointer.const_token != null) continue;
        const named = switch (try c.definition(function.file, pointer.ast.child_type)) {
            .decl => |decl| decl,
            .none, .unknown => continue,
        };
        const spelled = tree.tokenSlice(name);
        if (try Governed.isStd(c, named, "Build") == .yes and !std.mem.eql(u8, spelled, "_") and !discards(c, function, spelled)) return spelled;
    }
    return null;
}

/// Whether the body of `function` discards its parameter `name`: `_ = name;`.
fn discards(c: *Context, function: binding.Decl, name: []const u8) bool {
    const tree = &c.project.at(function.file).file.tree;
    for (tree.nodes.items(.tag), 0..) |tag, n| {
        if (tag != .assign) continue;
        const node: Ast.Node.Index = @fromBackingInt(@intCast(n));
        const lhs, const rhs = tree.nodeData(node).node_and_node;
        if (tree.nodeTag(lhs) != .identifier or !std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(lhs)), "_")) continue;
        if (tree.nodeTag(rhs) != .identifier or !std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(rhs)), name)) continue;
        const holder = c.functionHolding(function.file, node) orelse continue;
        if (std.meta.eql(holder, function)) return true;
    }
    return false;
}

/// Whether `function`, as the std the run reads declares it, takes `(comptime T: type, dest: []T,
/// source: []const T)`: the arguments the rewrite moves mean what they meant.
fn copies(c: *Context, function: binding.Decl) Context.Error!bool {
    const tree = &c.project.at(function.file).file.tree;
    const model = &c.project.at(function.file).model;
    var buffer: [1]Ast.Node.Index = undefined;
    const proto = tree.fullFnProto(&buffer, model.declarations[@backingInt(function.index)].node) orelse return false;
    var types: [3][]const u8 = undefined;
    var element: []const u8 = "";
    var it = proto.iterate(tree);
    var n: usize = 0;
    while (it.next()) |param| : (n += 1) {
        if (n == 3) return false;
        const written = param.type_expr orelse return false;
        types[n] = tree.source[tree.tokenStart(tree.firstToken(written))..tree.tokenToSpan(tree.lastToken(written)).end];
        if (n == 0) {
            const comptime_param = if (param.comptime_noalias) |token| tree.tokenTag(token) == .keyword_comptime else false;
            if (!comptime_param) return false;
            element = tree.tokenSlice(param.name_token orelse return false);
        }
    }
    if (n != 3) return false;
    const dest = try c.allocator.print("[]{s}", .{element});
    const source = try c.allocator.print("[]const {s}", .{element});
    return std.mem.eql(u8, types[0], "type") and std.mem.eql(u8, types[1], dest) and std.mem.eql(u8, types[2], source);
}

/// The type of `path` in this compiler's `@import("builtin")`: a declaration, or a field of one.
fn builtinType(comptime path: []const u8) ?type {
    const dot = comptime std.mem.findScalar(u8, path, '.');
    const head = path[0 .. dot orelse path.len];
    if (!@hasDecl(builtin, head)) return null;
    const T = @TypeOf(@field(builtin, head));
    const field = comptime path[(dot orelse return T) + 1 ..];
    if (@typeInfo(T) != .@"struct" or !@hasField(T, field)) return null;
    return @FieldType(T, field);
}

test "each builtin rename is a declaration of this compiler's builtin of the same type as the one it replaces" {
    inline for (builtin_renamed) |entry| {
        const old = builtinType(entry.old) orelse return error.TestUnexpectedResult;
        const new = builtinType(entry.new) orelse return error.TestUnexpectedResult;
        try std.testing.expect(old == new);
    }
}

/// Whether this compiler's std declares `path` from its root: a declaration, or a field of the
/// container the path's head names.
fn stdDeclares(comptime path: []const u8) bool {
    comptime var holder: type = std;
    comptime var rest: []const u8 = path;
    inline while (comptime std.mem.findScalar(u8, rest, '.')) |dot| {
        const head = rest[0..dot];
        if (!@hasDecl(holder, head)) return false;
        holder = @field(holder, head);
        rest = rest[dot + 1 ..];
    }
    return @hasDecl(holder, rest) or switch (@typeInfo(holder)) {
        .@"struct", .@"union", .@"enum" => @hasField(holder, rest),
        else => false,
    };
}

test "each unready deprecation is one this compiler's std still declares: an entry goes with it" {
    inline for (unready) |entry| try std.testing.expect(comptime stdDeclares(entry.path));
    try std.testing.expect(!comptime stdDeclares("Build.Step.Run.StdIo.no_such_field"));
}
