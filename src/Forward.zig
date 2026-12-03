//! The fix of a call to a deprecated function that only forwards to the declaration its doc
//! comment names: the call becomes the function's one statement, `return f(...)` or `f(...);`,
//! with the call's arguments in place of its parameters (std's `fmt.bufPrint(b, f, a)` ->
//! `std.mem.print(b, f, a)`, `run.addPrefixedArtifactArg(p, x)` -> `run.addArtifactArg2(x, .{
//! .prefix = p })`), as Go's `//go:fix inline` inlines a forward. The body is what the call
//! does, so the rewrite keeps its meaning: it holds no capture, jump or builtin that reads where
//! it is written, each argument is evaluated as often and in the order the call evaluated it,
//! and each other name it reads is spelled through an import the calling file makes.
const std = @import("std");
const Ast = std.zig.Ast;
const binding = @import("binding.zig");
const Context = @import("RuleContext.zig");
const PackageRules = @import("PackageRules.zig");
const Report = @import("Report.zig");
const Spelling = @import("Spelling.zig");
const Model = @import("Model.zig");
const Typed = @import("Typed.zig");

/// The edit writing the call whose callee is `callee_expr`, of the deprecated `function`, as the
/// call of `replacement` its body makes; none where it is not such a forward or the rewrite
/// could change what the call does.
pub fn fix(c: *Context, callee_expr: Ast.Node.Index, function: binding.Decl, replacement: binding.Decl) Context.Error![]const Report.Edit {
    const call = (try callOf(c, callee_expr)) orelse return &.{};
    if (call.modifier != null) return &.{};
    const args = switch (call.args) {
        .known => |known| known,
        .unknown => return &.{},
    };
    const body = (try forwarded(c, function, replacement)) orelse return &.{};
    const tree = &c.project.at(function.file).file.tree;
    const model = &c.project.at(function.file).model;
    const params = (try parameters(c, function)) orelse return &.{};
    if (params.len != args.len) return &.{};

    // The body's names, by their first token.
    const first = tree.firstToken(body);
    const last = tree.lastToken(body);
    var names: std.AutoHashMapUnmanaged(Ast.TokenIndex, Ast.Node.Index) = .empty;
    var chains: std.ArrayList(Ast.Node.Index) = .empty;
    var calls: usize = 0;
    for (tree.nodes.items(.tag), 0..) |tag, n| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(n));
        if (tree.firstToken(node) < first or tree.lastToken(node) > last) continue;
        switch (tag) {
            .identifier => try names.put(c.allocator, tree.nodeMainToken(node), node),
            .field_access => try chains.append(c.allocator, node),
            .@"return", .@"break", .@"continue" => return &.{},
            .call, .call_comma, .call_one, .call_one_comma => calls += 1,
            .builtin_call, .builtin_call_comma, .builtin_call_two, .builtin_call_two_comma => {
                const name = tree.tokenSlice(tree.nodeMainToken(node));
                for ([_][]const u8{ "@This", "@src", "@returnAddress", "@frameAddress" }) |reads_its_place| {
                    if (std.mem.eql(u8, name, reads_its_place)) return &.{};
                }
                calls += 1;
            },
            else => {},
        }
    }

    const site = &c.project.at(c.file).file.tree;
    const uses = try c.allocator.alloc(u32, params.len);
    @memset(uses, 0);
    var order: std.ArrayList(usize) = .empty;
    var text: std.ArrayList(u8) = .empty;
    var cursor = tree.tokenStart(first);
    var token = first;
    while (token <= last) : (token += 1) {
        const node = names.get(token) orelse continue;
        try text.appendSlice(c.allocator, tree.source[cursor..tree.tokenStart(token)]);
        const reference = model.reference(node) orelse return &.{};
        if (reference.declaration) |id| {
            if (std.mem.findScalar(Model.Declaration.Id, params, id)) |i| {
                // A receiver the call binds may be taken by address: only a member read of it
                // reads it as the body did.
                if (i == 0 and call.receiver == .bound and !heldBy(tree, model, node)) return &.{};
                uses[i] += 1;
                try order.append(c.allocator, i);
                try text.appendSlice(c.allocator, try argumentText(c, site, args[i]));
                cursor = tree.tokenToSpan(token).end;
                continue;
            }
            switch (model.declarations[@backingInt(id)].kind) {
                .capture, .parameter, .field => return &.{},
                .variable, .function => {},
            }
        } else {
            // `u8`, `true`, `null`: the language's, written as they are.
            if (reference.unknown != .primitive) return &.{};
            continue;
        }
        // A declaration: the longest member path from this name that resolves, spelled from the
        // calling file.
        var spelled: ?[]const u8 = null;
        var through = token;
        for (chains.items) |chain| {
            if (tree.firstToken(chain) != token or (spelled != null and tree.lastToken(chain) <= through)) continue;
            const decl = switch (try c.definition(function.file, chain)) {
                .decl => |decl| decl,
                .none, .unknown => continue,
            };
            const path = (try Spelling.throughImports(c, PackageRules.Identity.of(c.project, decl.file), decl)) orelse continue;
            spelled = path;
            through = tree.lastToken(chain);
        }
        if (spelled == null) {
            const decl = switch (try c.definition(function.file, node)) {
                .decl => |decl| decl,
                .none, .unknown => return &.{},
            };
            spelled = (try Spelling.throughImports(c, PackageRules.Identity.of(c.project, decl.file), decl)) orelse return &.{};
        }
        try text.appendSlice(c.allocator, spelled.?);
        cursor = tree.tokenToSpan(through).end;
        token = through;
    }
    try text.appendSlice(c.allocator, tree.source[cursor..tree.tokenToSpan(last).end]);

    // Each argument the call evaluated once: one evaluated more or fewer times than once, or
    // out of its order, only where it reads and writes nothing.
    var effects: usize = 0;
    for (args, uses) |arg, count| {
        if (pure(site, arg)) continue;
        if (count != 1) return &.{};
        effects += 1;
    }
    // The body's own calls ran after every argument: none may now run between them.
    if (effects != 0 and calls != 1) return &.{};
    var previous: ?usize = null;
    for (order.items) |i| {
        if (pure(site, args[i])) continue;
        if (previous) |p| if (p > i) return &.{};
        previous = i;
    }
    return c.allocator.dupe(Report.Edit, &.{.{
        .start = site.tokenStart(site.firstToken(call.node)),
        .end = site.tokenToSpan(site.lastToken(call.node)).end,
        .text = text.items,
    }});
}

/// The call of the checked file whose callee is `callee_expr`.
fn callOf(c: *Context, callee_expr: Ast.Node.Index) Context.Error!?Typed.calls.Call {
    for (try c.callsIn(c.file)) |call| {
        if (call.callee_expr == callee_expr) return call;
    }
    return null;
}

/// The expression `function`'s one statement is, where that is a call of `replacement`:
/// `return replacement(...)` or `replacement(...);`.
fn forwarded(c: *Context, function: binding.Decl, replacement: binding.Decl) Context.Error!?Ast.Node.Index {
    const tree = &c.project.at(function.file).file.tree;
    const model = &c.project.at(function.file).model;
    const record = model.declarations[@backingInt(function.index)];
    if (record.kind != .function) return null;
    const declared = model.parentOf(record.node) orelse return null;
    if (tree.nodeTag(declared) != .fn_decl) return null;
    var buffer: [2]Ast.Node.Index = undefined;
    const statements = tree.blockStatements(&buffer, tree.nodeData(declared).node_and_node[1]) orelse return null;
    if (statements.len != 1) return null;
    const expression = if (tree.nodeTag(statements[0]) == .@"return")
        tree.nodeData(statements[0]).opt_node.unwrap() orelse return null
    else
        statements[0];
    var call_buffer: [1]Ast.Node.Index = undefined;
    const call = tree.fullCall(&call_buffer, expression) orelse return null;
    return switch (try c.definition(function.file, call.ast.fn_expr)) {
        .decl => |callee| if (std.meta.eql(callee, replacement)) expression else null,
        .none, .unknown => null,
    };
}

/// `function`'s parameters' declarations in order; null where one has no name.
fn parameters(c: *Context, function: binding.Decl) Context.Error!?[]const Model.Declaration.Id {
    const tree = &c.project.at(function.file).file.tree;
    const model = &c.project.at(function.file).model;
    var buffer: [1]Ast.Node.Index = undefined;
    const proto = tree.fullFnProto(&buffer, model.declarations[@backingInt(function.index)].node) orelse return null;
    var found: std.ArrayList(Model.Declaration.Id) = .empty;
    var it = proto.iterate(tree);
    while (it.next()) |param| {
        const name = param.name_token orelse return null;
        if (param.anytype_ellipsis3) |token| if (tree.tokenTag(token) == .ellipsis3) return null;
        const id = for (model.declarations, 0..) |record, n| {
            if (record.kind == .parameter and record.token == name) break @as(Model.Declaration.Id, @fromBackingInt(@intCast(n)));
        } else return null;
        try found.append(c.allocator, id);
    }
    return found.items;
}

/// Whether the name `node` is the holder of a member read: `node.x`.
fn heldBy(tree: *const Ast, model: *const Model, node: Ast.Node.Index) bool {
    const parent = model.parentOf(node) orelse return false;
    return tree.nodeTag(parent) == .field_access and tree.nodeData(parent).node_and_token[0] == node;
}

/// An argument as the calling file writes it, bracketed where an operator could bind into it.
fn argumentText(c: *Context, tree: *const Ast, node: Ast.Node.Index) Context.Error![]const u8 {
    const written = tree.source[tree.tokenStart(tree.firstToken(node))..tree.tokenToSpan(tree.lastToken(node)).end];
    return switch (tree.nodeTag(node)) {
        .identifier, .field_access, .call, .call_comma, .call_one, .call_one_comma, .builtin_call, .builtin_call_comma, .builtin_call_two, .builtin_call_two_comma, .number_literal, .string_literal, .char_literal, .enum_literal, .error_value, .grouped_expression, .array_access, .deref, .unwrap_optional, .struct_init_dot, .struct_init_dot_comma, .struct_init_dot_two, .struct_init_dot_two_comma, .array_init_dot, .array_init_dot_comma, .array_init_dot_two, .array_init_dot_two_comma, .struct_init, .struct_init_comma, .struct_init_one, .struct_init_one_comma, .array_init, .array_init_comma, .array_init_one, .array_init_one_comma => written,
        else => c.allocator.print("({s})", .{written}),
    };
}

/// Whether evaluating `node` reads and writes nothing a reordering could change: a name, a
/// member path, a literal, an address of one, or an anonymous literal of them.
fn pure(tree: *const Ast, node: Ast.Node.Index) bool {
    switch (tree.nodeTag(node)) {
        .identifier, .number_literal, .string_literal, .char_literal, .enum_literal, .error_value => return true,
        .field_access => return pure(tree, tree.nodeData(node).node_and_token[0]),
        .address_of => return pure(tree, tree.nodeData(node).node),
        .grouped_expression => return pure(tree, tree.nodeData(node).node_and_token[0]),
        else => {},
    }
    var buffer: [2]Ast.Node.Index = undefined;
    if (tree.fullStructInit(&buffer, node)) |literal| {
        if (literal.ast.type_expr != .none) return false;
        for (literal.ast.fields) |field| if (!pure(tree, field)) return false;
        return true;
    }
    if (tree.fullArrayInit(&buffer, node)) |literal| {
        if (literal.ast.type_expr != .none) return false;
        for (literal.ast.elements) |element| if (!pure(tree, element)) return false;
        return true;
    }
    return false;
}
