//! The local a call's handle is held in, for a rule that reads what is done with a file or
//! directory opened one way (WriteOnlyHandle.zig, UniterableDir.zig).
const std = @import("std");
const Ast = std.zig.Ast;
const Model = @import("Model.zig");

/// The local of a function the call's result initializes, past parentheses, `try` and the left of
/// a `catch` (`const f = try dir.createFile(...)`), which holds that handle alone: a `const`, or a
/// `var` nothing assigns or takes the address of (Zig asks for no `const` where a method is
/// called through the local). Null for any other place.
pub fn of(tree: *const Ast, model: *const Model, call: Ast.Node.Index) ?Model.Declaration.Id {
    var child = call;
    var parent = model.parentOf(call) orelse return null;
    while (true) {
        switch (tree.nodeTag(parent)) {
            .grouped_expression, .@"try" => {},
            .@"catch" => if (tree.nodeData(parent).node_and_node[0] != child) return null,
            else => break,
        }
        child = parent;
        parent = model.parentOf(parent) orelse return null;
    }
    const declaration = tree.fullVarDecl(parent) orelse return null;
    if (declaration.ast.init_node.unwrap() != child) return null;
    const local: Model.Declaration.Id = for (model.declarations, 0..) |each, index| {
        if (each.kind != .variable or each.node != parent) continue;
        switch (model.scopes[@backingInt(each.scope)].kind) {
            .file, .container => return null,
            else => break @fromBackingInt(@intCast(index)),
        }
    } else return null;
    if (tree.tokenTag(declaration.ast.mut_token) != .keyword_const) {
        for (model.references) |reference| {
            if (reference.declaration == local and written(tree, model, reference.node)) return null;
        }
    }
    return local;
}

/// Whether the local at `reference`, or a field of it, is assigned or has its address taken there.
fn written(tree: *const Ast, model: *const Model, reference: Ast.Node.Index) bool {
    var child = reference;
    while (model.parentOf(child)) |parent| : (child = parent) switch (tree.nodeTag(parent)) {
        .grouped_expression => {},
        .field_access => if (tree.nodeData(parent).node_and_token[0] != child) return false,
        .address_of, .assign_destructure => return true,
        .assign => return tree.nodeData(parent).node_and_node[0] == child,
        else => return false,
    };
    return false;
}
