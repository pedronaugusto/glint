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
