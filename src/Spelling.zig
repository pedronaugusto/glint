//! How a file spells a declaration of another package: a path from an import it makes, through
//! public declarations whose value is a container. Shared by the fixes that write a reference
//! anew: a `.replaces` entry's answer (Replaced), and a deprecated alias's target (Deprecated).
const std = @import("std");
const Ast = std.zig.Ast;
const binding = @import("binding.zig");
const syntax = @import("syntax.zig");
const Typed = @import("Typed.zig");
const PackageRules = @import("PackageRules.zig");
const Context = @import("RuleContext.zig");

/// `answer` as the checked file spells it through a container-level import it makes of a file of
/// `package`: the import's name and the public path from that file's root; null where no import
/// of it reaches the answer.
pub fn throughImports(c: *Context, package: PackageRules.Identity, answer: binding.Decl) Context.Error!?[]const u8 {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    const root = c.rootOf(c.file);
    for (model.declarations) |record| {
        if (record.kind != .variable or record.scope != root.scope) continue;
        const spelling = importSpelling(c, tree, record.node) orelse continue;
        const target = c.project.imported(c.file, spelling) orelse continue;
        if (!package.eql(PackageRules.Identity.of(c.project, target))) continue;
        const inner = (try pathTo(c, c.rootOf(target), answer, 0)) orelse continue;
        return try c.allocator.print("{f}.{s}", .{ std.zig.fmtId(record.name), inner });
    }
    return null;
}

/// The module or file `@import` names where `node` declares `const x = @import("...")`.
pub fn importSpelling(c: *Context, tree: *const Ast, node: Ast.Node.Index) ?[]const u8 {
    const variable = tree.fullVarDecl(node) orelse return null;
    const init = variable.ast.init_node.unwrap() orelse return null;
    if (!syntax.isBuiltin(tree, init, "@import")) return null;
    var buffer: [2]Ast.Node.Index = undefined;
    const arguments = syntax.builtinArgs(tree, init, &buffer);
    if (arguments.len != 1) return null;
    return syntax.stringText(c.allocator, tree, arguments[0]) catch null;
}

/// The public path from `container` to `answer`, through public declarations whose value is a
/// container, at most three deep: `assert.invariant`. Each name is written as Zig source spells
/// it: `@"error"` where it is no bare identifier.
pub fn pathTo(c: *Context, container: Typed.Container, answer: binding.Decl, depth: u8) Context.Error!?[]const u8 {
    const model = &c.project.at(container.file).model;
    for (model.declarations, 0..) |record, i| {
        if (record.scope != container.scope or !record.public) continue;
        const decl: binding.Decl = .{ .file = container.file, .index = @fromBackingInt(@intCast(i)) };
        if (std.meta.eql(decl, answer)) return try c.allocator.print("{f}", .{std.zig.fmtIdP(record.name)});
    }
    if (depth == 2) return null;
    for (model.declarations, 0..) |record, i| {
        if (record.scope != container.scope or !record.public or record.kind != .variable) continue;
        const value = try c.declaration(.{ .file = container.file, .index = @fromBackingInt(@intCast(i)) });
        const inner = switch (value) {
            .container => |held| held,
            // A namespace a build chooses is no one path every build spells.
            .alternatives => continue,
            else => continue,
        };
        if (inner.file == container.file and inner.scope == container.scope) continue;
        const rest = (try pathTo(c, inner, answer, depth + 1)) orelse continue;
        return try c.allocator.print("{f}.{s}", .{ std.zig.fmtIdP(record.name), rest });
    }
    return null;
}
