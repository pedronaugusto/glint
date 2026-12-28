//! The local a call's handle is held in, and whether the code expects what is done with it to
//! fail, for a rule that reads what is done with a file or directory opened one way
//! (WriteOnlyHandle.zig, UniterableDir.zig).
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Governed = @import("Governed.zig");
const Model = @import("Model.zig");
const Rule = @import("Rule.zig").Rule;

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

/// The errors a handle that refuses a call gives, by which the code says it expects them: one no
/// other fault gives, wherever the function names it, and those others give too, in the statement
/// that meets the failure.
pub const Refusal = struct { function: ?[]const u8 = null, statement: []const []const u8 };

/// Whether the code expects `call`, made through a handle that refuses it, to fail: it, or a use
/// of what it makes (a reader, an iterator) in the local it initializes, is in an argument of
/// `std.testing.expectError` or in a statement that names one of `refusal.statement`; or its
/// function names `refusal.function`.
pub fn expected(c: *Context, rule: Rule, call: Ast.Node.Index, refusal: Refusal) Context.Error!bool {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    if (refusal.function) |name| if (namesError(tree, functionOf(tree, model, call), name)) return true;
    if (try meets(c, rule, call, refusal)) return true;
    const statement = statementOf(tree, model, call);
    for (model.declarations, 0..) |declaration, index| {
        if (declaration.kind != .variable or declaration.node != statement) continue;
        const local: Model.Declaration.Id = @fromBackingInt(@intCast(index));
        for (model.references) |reference| {
            if (reference.declaration == local and try meets(c, rule, reference.node, refusal)) return true;
        }
    }
    return false;
}

/// Whether the failure is expected where `node` meets it: within a call of
/// `std.testing.expectError`, or in a statement that names one of `refusal.statement`.
fn meets(c: *Context, rule: Rule, node: Ast.Node.Index, refusal: Refusal) Context.Error!bool {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    const statement = statementOf(tree, model, node);
    for (refusal.statement) |name| if (namesError(tree, statement, name)) return true;
    var child = node;
    while (child != statement) {
        child = model.parentOf(child) orelse break;
        var buffer: [1]Ast.Node.Index = undefined;
        if (tree.fullCall(&buffer, child) == null) continue;
        if (try Governed.callsStd(c, rule, child, "testing.expectError")) return true;
    }
    return false;
}

/// The statement `node` is part of: the outermost node that holds it within its innermost block.
fn statementOf(tree: *const Ast, model: *const Model, node: Ast.Node.Index) Ast.Node.Index {
    var child = node;
    while (model.parentOf(child)) |parent| : (child = parent) switch (tree.nodeTag(parent)) {
        .block, .block_semicolon, .block_two, .block_two_semicolon, .fn_decl, .test_decl => break,
        else => {},
    };
    return child;
}

/// The function or test `node` is written in; its outermost node where it is in neither.
fn functionOf(tree: *const Ast, model: *const Model, node: Ast.Node.Index) Ast.Node.Index {
    var child = node;
    while (model.parentOf(child)) |parent| : (child = parent) switch (tree.nodeTag(parent)) {
        .fn_decl, .test_decl => return parent,
        else => {},
    };
    return child;
}

/// Whether `error.<name>` is written within `node`.
fn namesError(tree: *const Ast, node: Ast.Node.Index, name: []const u8) bool {
    var token = tree.firstToken(node);
    const last = tree.lastToken(node);
    while (token + 2 <= last) : (token += 1) {
        if (tree.tokenTag(token) == .keyword_error and tree.tokenTag(token + 1) == .period and std.mem.eql(u8, tree.tokenSlice(token + 2), name)) return true;
    }
    return false;
}
