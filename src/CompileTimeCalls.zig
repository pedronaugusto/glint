//! Which functions a program calls only as it compiles (`pub const squares = table(16);`): their
//! frames are comptime memory and Zig refuses an overflow in them, so a rule about a frame
//! (P009, Z038) or an overflow (Z037, Z051) reports nothing there.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Project = @import("Project.zig");
const binding = @import("binding.zig");

/// Whether the program calls `function` at compile time alone (`onlyWithin`).
pub fn only(c: *Context, function: binding.Decl) Context.Error!bool {
    return onlyWithin(c, function, 0);
}

/// Whether the code at `node` of the rule's file is in a function `only` answers for.
pub fn holds(c: *Context, node: Ast.Node.Index) Context.Error!bool {
    return only(c, c.functionHolding(c.file, node) orelse return false);
}

/// Whether the program calls `function` at compile time alone: each use of it the run reads,
/// one at least, is a call in a container's declaration, under `comptime`, in a function
/// returning `type`, or in another such function (three deep). Its frame is comptime memory
/// then. A use that is no call may run it. A member of its name on a value of no known type shows
/// no use, as a decl literal's does (`literalNames`).
fn onlyWithin(c: *Context, function: binding.Decl, depth: u8) Context.Error!bool {
    if (depth == 4) return false;
    const name = c.project.at(function.file).model.declarations[@backingInt(function.index)].name;
    const standard = try c.standard(function.file);
    var called = false;
    for (c.project.sources) |*source| {
        if (source.input.kind == .zon or source.input.bodiless() != null) continue;
        // Nothing of std names the program's functions.
        if (!standard and try c.standard(source.id)) continue;
        for (source.model.references) |reference| {
            if (reference.unknown == .literal_context) {
                if (!try literalNames(c, source, reference.node, function, name)) continue;
            } else if (source.id != function.file or reference.declaration != function.index) continue;
            if (recursive(c, source, reference.node, function)) continue;
            if (!try calledAtCompileTime(c, source, reference.node, depth)) return false;
            called = true;
        }
        const tree = &source.file.tree;
        for (tree.nodes.items(.tag), 0..) |tag, i| {
            if (tag != .field_access) continue;
            const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
            if (!std.mem.eql(u8, try binding.memberName(c.allocator, tree.tokenSlice(tree.nodeData(node).node_and_token[1])), name)) continue;
            switch (try c.definition(source.id, node)) {
                .decl => |decl| if (!std.meta.eql(decl, function)) continue,
                .none, .unknown => continue,
            }
            if (recursive(c, source, node, function)) continue;
            if (!try calledAtCompileTime(c, source, node, depth)) return false;
            called = true;
        }
    }
    return called;
}

/// Whether the decl literal at `node` (`.init(n)`) names `function`, `name` its name: the type
/// its place gives it declares it. One whose place has no known type shows no use.
fn literalNames(c: *Context, source: *const Project.Source, node: Ast.Node.Index, function: binding.Decl, name: []const u8) Context.Error!bool {
    const tree = &source.file.tree;
    if (!std.mem.eql(u8, try binding.memberName(c.allocator, tree.tokenSlice(tree.nodeMainToken(node))), name)) return false;
    const decls = switch (try c.literalDeclarations(source.id, node, name)) {
        .decls => |decls| decls,
        .unknown => return false,
    };
    for (decls) |decl| if (std.meta.eql(decl, function)) return true;
    return false;
}

/// Whether the use of `function` at `node` is its own body's: it runs where the function does.
fn recursive(c: *Context, source: *const Project.Source, node: Ast.Node.Index, function: binding.Decl) bool {
    const holder = c.functionHolding(source.id, node) orelse return false;
    return std.meta.eql(holder, function);
}

/// Whether the use at `node` is the callee of a call evaluated at compile time.
fn calledAtCompileTime(c: *Context, source: *const Project.Source, node: Ast.Node.Index, depth: u8) Context.Error!bool {
    const tree = &source.file.tree;
    var at = source.model.parentOf(node) orelse return false;
    var buffer: [1]Ast.Node.Index = undefined;
    const call = tree.fullCall(&buffer, at) orelse return false;
    if (call.ast.fn_expr != node) return false;
    while (source.model.parentOf(at)) |parent| : (at = parent) {
        switch (tree.nodeTag(parent)) {
            .@"comptime" => return true,
            .test_decl => return false,
            .fn_decl => {
                const holder = c.functionHolding(source.id, node) orelse return false;
                return binding.typeFunction(c.project, holder) or try onlyWithin(c, holder, depth + 1);
            },
            else => {},
        }
        if (tree.fullVarDecl(parent)) |made| if (made.comptime_token != null) return true;
        var members: [2]Ast.Node.Index = undefined;
        if (tree.fullContainerDecl(&members, parent) != null) return true;
    }
    return true;
}
