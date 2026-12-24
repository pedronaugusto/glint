//! The fix of a call to a deprecated function that only forwards to the declaration its doc
//! comment names: the call becomes the function's one statement, `return f(...)` or `f(...);`,
//! with the call's arguments in place of its parameters (std's `fmt.bufPrint(b, f, a)` ->
//! `std.mem.print(b, f, a)`, `run.addPrefixedArtifactArg(p, x)` -> `run.addArtifactArg2(x, .{
//! .prefix = p })`), as Go's `//go:fix inline` inlines a forward. The body is what the call
//! does, so the rewrite keeps its meaning: it holds no capture, jump or builtin that reads where
//! it is written, each argument is evaluated as often and in the order the call evaluated it,
//! what an argument's effects may change is read on the side of them it was read on, each argument
//! and the result keep the type the function wrote for them, and each other name it reads is
//! spelled through an import the calling file makes.
const std = @import("std");
const Ast = std.zig.Ast;
const binding = @import("binding.zig");
const Context = @import("RuleContext.zig");
const PackageRules = @import("PackageRules.zig");
const Report = @import("Report.zig");
const Spelling = @import("Spelling.zig");
const Model = @import("Model.zig");
const Project = @import("Project.zig");
const Typed = @import("Typed.zig");
const syntax = @import("syntax.zig");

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
    const forward = (try forwarded(c, function, replacement)) orelse return &.{};
    const body = forward.call;
    const tree = &c.project.at(function.file).file.tree;
    const model = &c.project.at(function.file).model;
    const params = (try parameters(c, function)) orelse return &.{};
    if (params.len != args.len) return &.{};
    const typing = (try Typing.of(c, function, replacement, body)) orelse return &.{};
    const result = try typing.result(forward.catches_null);
    if (result == .other) return &.{};

    // The body's names, by their first token.
    const first = tree.firstToken(body);
    const last = tree.lastToken(body);
    var names: std.AutoHashMapUnmanaged(Ast.TokenIndex, Ast.Node.Index) = .empty;
    var chains: std.ArrayList(Ast.Node.Index) = .empty;
    var calls: usize = 0;
    // Those of them that are of a function, the replacement's own among them.
    var functions: usize = 0;
    for (tree.nodes.items(.tag), 0..) |tag, n| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(n));
        if (tree.firstToken(node) < first or tree.lastToken(node) > last) continue;
        switch (tag) {
            .identifier => try names.put(c.allocator, tree.nodeMainToken(node), node),
            .field_access => try chains.append(c.allocator, node),
            .@"return", .@"break", .@"continue" => return &.{},
            .call, .call_comma, .call_one, .call_one_comma => {
                calls += 1;
                functions += 1;
            },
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
    const site_model = &c.project.at(c.file).model;
    const uses = try c.allocator.alloc(u32, params.len);
    @memset(uses, 0);
    // Whether the body evaluates each on some of its ways only (`x orelse y`'s `y`).
    const conditional = try c.allocator.alloc(bool, params.len);
    @memset(conditional, false);
    var order: std.ArrayList(Evaluated) = .empty;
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
                if (onSomeWays(tree, model, body, node)) conditional[i] = true;
                try order.append(c.allocator, .{ .argument = i, .by_body = readThrough(tree, model, body, node) });
                try text.appendSlice(c.allocator, (try typing.placed(node, i, site, args[i], i == 0 and call.receiver == .bound)) orelse return &.{});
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
        const spelled = (try spelledFrom(c, function.file, chains.items, token, node)) orelse return &.{};
        if (mutable(c, spelled.decl)) try order.append(c.allocator, .{ .argument = null, .by_body = true });
        try text.appendSlice(c.allocator, spelled.text);
        cursor = tree.tokenToSpan(spelled.through).end;
        token = spelled.through;
    }
    try text.appendSlice(c.allocator, tree.source[cursor..tree.tokenToSpan(last).end]);

    // Each argument the call evaluated once: one evaluated more or fewer times than once, or
    // out of its order, only where it reads and writes nothing.
    var effects: usize = 0;
    for (args, uses, conditional) |arg, count, on_some| {
        if (pure(site, arg)) continue;
        if (count != 1 or on_some) return &.{};
        effects += 1;
    }
    // The body's own calls ran after every argument: none may now run between them.
    if (effects != 0 and calls != 1) return &.{};
    // Nor may one a call of the body's may change be read after it.
    if (functions > 1) for (args) |arg| if (!steady(site, site_model, arg)) return &.{};
    for (order.items, 0..) |later, n| {
        const i = later.argument orelse continue;
        const effect = !pure(site, args[i]);
        for (order.items[0..n]) |earlier| {
            // The body read its own after every argument was evaluated.
            if (effect and earlier.by_body) return &.{};
            const before = earlier.argument orelse continue;
            if (before <= i or (pure(site, args[before]) and !effect)) continue;
            if (!steady(site, site_model, args[before]) and !steady(site, site_model, args[i])) return &.{};
        }
    }
    return edited(c, call.node, text.items, if (!forward.catches_null) .none else if (result == .optional) .kept else .merged);
}

/// Whether the body evaluates the parameter named at `node` on some of its ways only: under the
/// right side of an `orelse`, a `catch`, an `and` or an `or`, a branch, or a loop.
fn onSomeWays(tree: *const Ast, model: *const Model, body: Ast.Node.Index, node: Ast.Node.Index) bool {
    var at = node;
    while (at != body) {
        const parent = model.parentOf(at) orelse return true;
        switch (tree.nodeTag(parent)) {
            .@"orelse", .@"catch", .bool_and, .bool_or => if (tree.nodeData(parent).node_and_node[1] == at) return true,
            .if_simple, .@"if" => if (tree.fullIf(parent).?.ast.cond_expr != at) return true, // unreachable: an `if` by its tag
            .switch_case_one, .switch_case_inline_one, .switch_case, .switch_case_inline => return true,
            .while_simple, .while_cont, .@"while", .for_simple, .@"for" => return true,
            else => {},
        }
        at = parent;
    }
    return false;
}

/// Whether an argument has a type of its own wherever it is written: no cast, literal or branch
/// that takes one from its place.
fn ownType(tree: *const Ast, node: Ast.Node.Index) bool {
    return switch (tree.nodeTag(node)) {
        .identifier, .field_access, .call, .call_comma, .call_one, .call_one_comma, .array_access, .deref, .unwrap_optional => true,
        .grouped_expression => ownType(tree, tree.nodeData(node).node_and_token[0]),
        .address_of, .@"try" => ownType(tree, tree.nodeData(node).node),
        else => false,
    };
}

/// The types a deprecated function writes for its parameters and its result, beside those the
/// replacement writes for the places its body gives them to. The call converted each argument to
/// its parameter's type; the replacement's call converts it to the place's.
const Typing = struct {
    c: *Context,
    function: binding.Decl,
    replacement: binding.Decl,
    params: []const ?Ast.Node.Index,
    /// The replacement's parameters' types, null for an `anytype`.
    places: []const ?Ast.Node.Index,
    body: Ast.Node.Index,
    /// The body's arguments in the replacement's order, a receiver it binds first.
    given: []const Ast.Node.Index,

    /// A type as a file writes it; `node` null for an `anytype`.
    const Written = struct { file: Project.FileId, node: ?Ast.Node.Index };
    /// The result the replacement gives, held against the function's: the same type; the function's
    /// `?T` where the statement catches the replacement's errors (`E!?T`); or another.
    const Result = enum { same, optional, other };

    fn of(c: *Context, function: binding.Decl, replacement: binding.Decl, body: Ast.Node.Index) Context.Error!?Typing {
        const made = (try c.callAt(function.file, body)) orelse return null;
        const given = switch (made.args) {
            .known => |known| known,
            .unknown => return null,
        };
        const callee = switch (try c.origin(replacement)) {
            .decl => |found| found,
            .none => replacement,
            .unknown => return null,
        };
        const params = (try typesOf(c, function)) orelse return null;
        const places = (try typesOf(c, callee)) orelse return null;
        if (places.len != given.len) return null;
        return .{ .c = c, .function = function, .replacement = callee, .params = params, .places = places, .body = body, .given = given };
    }

    /// The types a function writes for its parameters; null for a declaration that is no function,
    /// and one that takes any number of arguments.
    fn typesOf(c: *Context, function: binding.Decl) Context.Error!?[]const ?Ast.Node.Index {
        const tree = &c.project.at(function.file).file.tree;
        var buffer: [1]Ast.Node.Index = undefined;
        const proto = prototype(c, function, &buffer) orelse return null;
        var found: std.ArrayList(?Ast.Node.Index) = .empty;
        var it = proto.iterate(tree);
        while (it.next()) |param| {
            if (param.anytype_ellipsis3) |token| if (tree.tokenTag(token) == .ellipsis3) return null;
            try found.append(c.allocator, param.type_expr);
        }
        return found.items;
    }

    fn prototype(c: *Context, function: binding.Decl, buffer: *[1]Ast.Node.Index) ?Ast.full.FnProto {
        const source = c.project.at(function.file);
        const record = source.model.declarations[@backingInt(function.index)];
        if (record.kind != .function) return null;
        return source.file.tree.fullFnProto(buffer, record.node);
    }

    /// Whether the place the body gives the parameter to, at `node`, is of the parameter's type.
    fn takes(t: Typing, node: Ast.Node.Index, param: usize) Context.Error!bool {
        const place = (try t.placeOf(node)) orelse return false;
        const written = t.params[param] orelse return place.node == null;
        return t.same(written, .{ .file = place.file, .node = place.node orelse return false });
    }

    /// The argument `arg` of the calling file, written for the parameter at `node` of the body: as it
    /// stands where the body gives the parameter to a place of its own type, or reads through a
    /// value that has its type already (`bound`, a receiver a method was found on, has); anywhere
    /// else converted as the call converted it. Null where that type is not `portable`.
    fn placed(t: Typing, node: Ast.Node.Index, param: usize, site: *const Ast, arg: Ast.Node.Index, bound: bool) Context.Error!?[]const u8 {
        const source = t.c.project.at(t.function.file);
        const tree = &source.file.tree;
        const held = heldBy(tree, &source.model, node) or readThrough(tree, &source.model, t.body, node);
        if ((held and (bound or ownType(site, arg))) or try t.takes(node, param))
            return if (standsWhole(tree, &source.model, node)) try wholeText(t.c, site, arg) else try argumentText(t.c, site, arg);
        const as = (try t.portable(param)) orelse return null;
        return try t.c.allocator.print("@as({s}, {s})", .{ as, try wholeText(t.c, site, arg) });
    }

    /// The type of the place `node` fills: a parameter of the replacement, or a field of a literal
    /// that fills one; null for any other.
    fn placeOf(t: Typing, node: Ast.Node.Index) Context.Error!?Written {
        for (t.given, t.places) |given, place| if (given == node) return .{ .file = t.replacement.file, .node = place };
        if (node == t.body) return null;
        const source = t.c.project.at(t.function.file);
        const tree = &source.file.tree;
        const parent = source.model.parentOf(node) orelse return null;
        if (tree.nodeTag(parent) == .grouped_expression) return t.placeOf(parent);
        var buffer: [2]Ast.Node.Index = undefined;
        const literal = tree.fullStructInit(&buffer, parent) orelse return null;
        if (std.mem.findScalar(Ast.Node.Index, literal.ast.fields, node) == null) return null;
        const outer: Written = if (literal.ast.type_expr.unwrap()) |named| .{ .file = t.function.file, .node = named } else (try t.placeOf(parent)) orelse return null;
        const holder = try t.c.resolveIn(outer.file, outer.node orelse return null);
        if (holder != .container) return null;
        const name = try Model.identifier(t.c.allocator, tree.tokenSlice(tree.firstToken(node) - 2));
        const field = t.c.member(holder.container, name) orelse return null;
        return .{ .file = field.file, .node = Typed.writtenType(t.c.project, field) orelse return null };
    }

    /// What the replacement's written result is to the function's.
    fn result(t: Typing, catches_null: bool) Context.Error!Result {
        const tree = &t.c.project.at(t.function.file).file.tree;
        const other = &t.c.project.at(t.replacement.file).file.tree;
        var buffer: [1]Ast.Node.Index = undefined;
        var other_buffer: [1]Ast.Node.Index = undefined;
        const proto = prototype(t.c, t.function, &buffer) orelse return .other;
        const made = prototype(t.c, t.replacement, &other_buffer) orelse return .other;
        const ours = proto.ast.return_type.unwrap() orelse return .other;
        const theirs = made.ast.return_type.unwrap() orelse return .other;
        const inferred = tree.tokenTag(tree.firstToken(ours) - 1) == .bang;
        const made_inferred = other.tokenTag(other.firstToken(theirs) - 1) == .bang;
        if (!catches_null)
            return if (inferred == made_inferred and try t.same(ours, .{ .file = t.replacement.file, .node = theirs })) .same else .other;
        const payload = if (made_inferred) theirs else if (other.nodeTag(theirs) == .error_union) other.nodeData(theirs).node_and_node[1] else return .other;
        if (inferred or tree.nodeTag(ours) != .optional_type) return .other;
        if (try t.same(tree.nodeData(ours).node, .{ .file = t.replacement.file, .node = payload })) return .same;
        return if (try t.same(ours, .{ .file = t.replacement.file, .node = payload })) .optional else .other;
    }

    /// Whether `ours`, a type the function writes, and `theirs`, one the replacement's side writes,
    /// are one type: the same pointers, optionals, arrays and error unions around the same names. A
    /// type written any other way (a call, a computed length) is not compared.
    fn same(t: Typing, ours: Ast.Node.Index, theirs: struct { file: Project.FileId, node: Ast.Node.Index }) Context.Error!bool {
        const tree = &t.c.project.at(t.function.file).file.tree;
        const other = &t.c.project.at(theirs.file).file.tree;
        const a = syntax.ungrouped(tree, ours);
        const b = syntax.ungrouped(other, theirs.node);
        if (tree.fullPtrType(a)) |p| {
            const q = other.fullPtrType(b) orelse return false;
            if (p.size != q.size) return false;
            for ([_][2]?Ast.TokenIndex{ .{ p.const_token, q.const_token }, .{ p.volatile_token, q.volatile_token }, .{ p.allowzero_token, q.allowzero_token } }) |tokens| {
                if ((tokens[0] == null) != (tokens[1] == null)) return false;
            }
            for ([_]Ast.Node.OptionalIndex{ p.ast.align_node, q.ast.align_node, p.ast.addrspace_node, q.ast.addrspace_node }) |computed| if (computed != .none) return false;
            return try t.sameSentinel(p.ast.sentinel, theirs.file, q.ast.sentinel) and try t.same(p.ast.child_type, .{ .file = theirs.file, .node = q.ast.child_type });
        }
        if (tree.fullArrayType(a)) |p| {
            const q = other.fullArrayType(b) orelse return false;
            return try t.sameSentinel(p.ast.sentinel, theirs.file, q.ast.sentinel) and
                try t.same(p.ast.elem_count, .{ .file = theirs.file, .node = q.ast.elem_count }) and
                try t.same(p.ast.elem_type, .{ .file = theirs.file, .node = q.ast.elem_type });
        }
        const tag = tree.nodeTag(a);
        if (tag != other.nodeTag(b) and !(isName(tag) and isName(other.nodeTag(b)))) return false;
        return switch (tag) {
            .optional_type => t.same(tree.nodeData(a).node, .{ .file = theirs.file, .node = other.nodeData(b).node }),
            .error_union => try t.same(tree.nodeData(a).node_and_node[0], .{ .file = theirs.file, .node = other.nodeData(b).node_and_node[0] }) and
                try t.same(tree.nodeData(a).node_and_node[1], .{ .file = theirs.file, .node = other.nodeData(b).node_and_node[1] }),
            .number_literal => std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(a)), other.tokenSlice(other.nodeMainToken(b))),
            .identifier, .field_access => t.sameName(a, theirs.file, b),
            else => false,
        };
    }

    fn isName(tag: Ast.Node.Tag) bool {
        return tag == .identifier or tag == .field_access;
    }

    fn sameSentinel(t: Typing, ours: Ast.Node.OptionalIndex, file: Project.FileId, theirs: Ast.Node.OptionalIndex) Context.Error!bool {
        const a = ours.unwrap() orelse return theirs == .none;
        const b = theirs.unwrap() orelse return false;
        return t.same(a, .{ .file = file, .node = b });
    }

    /// Whether two names in written types name one thing: the language's, one declaration through
    /// its aliases, one container, or a parameter of the function (`comptime T: type`) and the one
    /// of the replacement's the body gives it to.
    fn sameName(t: Typing, ours: Ast.Node.Index, file: Project.FileId, theirs: Ast.Node.Index) Context.Error!bool {
        const tree = &t.c.project.at(t.function.file).file.tree;
        const other = &t.c.project.at(file).file.tree;
        const a = switch (try t.c.definition(t.function.file, ours)) {
            .decl => |decl| decl,
            .none => return tree.nodeTag(ours) == .identifier and other.nodeTag(theirs) == .identifier and try t.c.definition(file, theirs) == .none and
                std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(ours)), other.tokenSlice(other.nodeMainToken(theirs))),
            .unknown => return false,
        };
        const b = switch (try t.c.definition(file, theirs)) {
            .decl => |decl| decl,
            .none, .unknown => return false,
        };
        if (std.meta.eql(try t.through(a), try t.through(b))) return true;
        if (t.parameterOf(t.replacement, b)) |at| {
            const given = syntax.ungrouped(tree, t.given[at]);
            if (tree.nodeTag(given) != .identifier) return false;
            return switch (try t.c.definition(t.function.file, given)) {
                .decl => |decl| t.parameterOf(t.function, decl) != null and std.meta.eql(decl, a),
                .none, .unknown => false,
            };
        }
        const held = try t.c.resolveIn(t.function.file, ours);
        return held == .container and Typed.same(held, try t.c.resolveIn(file, theirs));
    }

    fn through(t: Typing, decl: binding.Decl) Context.Error!binding.Decl {
        return switch (try t.c.origin(decl)) {
            .decl => |origin| origin,
            .none, .unknown => decl,
        };
    }

    /// Which parameter of `function` a declaration is; null where it is none.
    fn parameterOf(t: Typing, function: binding.Decl, decl: binding.Decl) ?usize {
        if (decl.file != function.file) return null;
        const source = t.c.project.at(function.file);
        const record = source.model.declarations[@backingInt(decl.index)];
        if (record.kind != .parameter) return null;
        var buffer: [1]Ast.Node.Index = undefined;
        const proto = prototype(t.c, function, &buffer) orelse return null;
        var it = proto.iterate(&source.file.tree);
        var at: usize = 0;
        while (it.next()) |param| : (at += 1) if (param.name_token == record.token) return at;
        return null;
    }

    /// The type of a parameter as any file may write it: the language's names, pointers, slices
    /// and optionals of them; null for any other.
    fn portable(t: Typing, param: usize) Context.Error!?[]const u8 {
        const written = t.params[param] orelse return null;
        const tree = &t.c.project.at(t.function.file).file.tree;
        var token = tree.firstToken(written);
        while (token <= tree.lastToken(written)) : (token += 1) switch (tree.tokenTag(token)) {
            .identifier => if (!std.zig.primitives.isPrimitive(tree.tokenSlice(token))) return null,
            .question_mark, .asterisk, .asterisk_asterisk, .l_bracket, .r_bracket, .colon, .number_literal, .keyword_const => {},
            else => return null,
        };
        return tree.getNodeSource(written);
    }
};

/// What the rewritten call evaluates at one place of its text: an argument, by its position in the
/// call (null, a variable the body names); and whether the body itself reads what may change
/// there, as it did once every argument was evaluated.
const Evaluated = struct { argument: ?usize, by_body: bool };

/// Whether the body reads through the parameter named at `node` (`p.count`, `p.*`, `p[0]`): what a
/// pointer it holds points at. The callee of the body's one call is no read (`p.fresh(x)`).
fn readThrough(tree: *const Ast, model: *const Model, body: Ast.Node.Index, node: Ast.Node.Index) bool {
    const parent = model.parentOf(node) orelse return false;
    if (tree.fullSlice(parent)) |slice| return slice.ast.sliced == node;
    switch (tree.nodeTag(parent)) {
        .field_access => {
            var buffer: [1]Ast.Node.Index = undefined;
            return tree.fullCall(&buffer, body).?.ast.fn_expr != parent; // unreachable: a forward's body is a call
        },
        .deref => return true,
        .array_access => return tree.nodeData(parent).node_and_node[0] == node,
        else => return false,
    }
}

/// Whether `decl` is a `var`.
fn mutable(c: *Context, decl: binding.Decl) bool {
    const source = c.project.at(decl.file);
    const record = source.model.declarations[@backingInt(decl.index)];
    if (record.kind != .variable) return false;
    const declared = source.file.tree.fullVarDecl(record.node) orelse return true;
    return source.file.tree.tokenTag(declared.ast.mut_token) == .keyword_var;
}

/// The declaration a body's name at `token` starts: the longest member path from it that
/// resolves, spelled from the calling file, and the token it ends at; null where none is.
fn spelledFrom(c: *Context, file: Project.FileId, chains: []const Ast.Node.Index, token: Ast.TokenIndex, node: Ast.Node.Index) Context.Error!?struct { text: []const u8, through: Ast.TokenIndex, decl: binding.Decl } {
    const tree = &c.project.at(file).file.tree;
    var spelled: ?[]const u8 = null;
    var named: binding.Decl = undefined; // set wherever `spelled` is
    var through = token;
    for (chains) |chain| {
        if (tree.firstToken(chain) != token or (spelled != null and tree.lastToken(chain) <= through)) continue;
        const decl = switch (try c.definition(file, chain)) {
            .decl => |decl| decl,
            .none, .unknown => continue,
        };
        spelled = (try Spelling.throughImports(c, PackageRules.Identity.of(c.project, decl.file), decl)) orelse continue;
        named = decl;
        through = tree.lastToken(chain);
    }
    if (spelled) |text| return .{ .text = text, .through = through, .decl = named };
    const decl = switch (try c.definition(file, node)) {
        .decl => |decl| decl,
        .none, .unknown => return null,
    };
    return .{ .text = (try Spelling.throughImports(c, PackageRules.Identity.of(c.project, decl.file), decl)) orelse return null, .through = token, .decl = decl };
}

/// What the fix does with the errors a forward catches as null: it catches none; `old(...) orelse
/// x` becomes `new(...) catch x`; or the replacement's payload may be null itself, and its errors
/// are caught as null wherever it is read.
const Caught = enum { none, merged, kept };

/// The edit writing the call `call_node` as `text`, the replacement's call: where the forward
/// catches every error as null, `old(...) orelse x` is `new(...) catch x` (`Caught.merged`), and
/// any other read takes `new(...) catch null`.
fn edited(c: *Context, call_node: Ast.Node.Index, text: []const u8, caught: Caught) Context.Error![]const Report.Edit {
    const site = &c.project.at(c.file).file.tree;
    const start = site.tokenStart(site.firstToken(call_node));
    if (caught == .none) return c.allocator.dupe(Report.Edit, &.{.{ .start = start, .end = site.tokenToSpan(site.lastToken(call_node)).end, .text = text }});
    const model_site = &c.project.at(c.file).model;
    if (caught == .merged) if (model_site.parentOf(call_node)) |parent| if (site.nodeTag(parent) == .@"orelse" and site.nodeData(parent).node_and_node[0] == call_node) {
        const otherwise = site.nodeData(parent).node_and_node[1];
        const handler = site.source[site.tokenStart(site.firstToken(otherwise))..site.tokenToSpan(site.lastToken(otherwise)).end];
        return c.allocator.dupe(Report.Edit, &.{.{ .start = start, .end = site.tokenToSpan(site.lastToken(parent)).end, .text = try c.allocator.print("{s} catch {s}", .{ text, handler }) }});
    };
    const bare = standsWhole(site, model_site, call_node);
    return c.allocator.dupe(Report.Edit, &.{.{
        .start = start,
        .end = site.tokenToSpan(site.lastToken(call_node)).end,
        .text = if (bare) try c.allocator.print("{s} catch null", .{text}) else try c.allocator.print("({s} catch null)", .{text}),
    }});
}

/// Whether `node` is a whole expression where it stands, no operator's operand: a declaration's
/// value, a returned value, a condition, an argument or an assignment's value.
fn standsWhole(tree: *const Ast, model: *const Model, node: Ast.Node.Index) bool {
    const parent = model.parentOf(node) orelse return false;
    if (tree.fullVarDecl(parent)) |variable| return variable.ast.init_node.unwrap() == node;
    if (tree.fullIf(parent)) |branch| return branch.ast.cond_expr == node;
    if (tree.fullWhile(parent)) |loop| return loop.ast.cond_expr == node;
    var buffer: [1]Ast.Node.Index = undefined;
    if (tree.fullCall(&buffer, parent)) |call| return std.mem.findScalar(Ast.Node.Index, call.ast.params, node) != null;
    return switch (tree.nodeTag(parent)) {
        .@"return" => true,
        .assign => tree.nodeData(parent).node_and_node[1] == node,
        else => false,
    };
}

/// The call of the checked file whose callee is `callee_expr`.
pub fn callOf(c: *Context, callee_expr: Ast.Node.Index) Context.Error!?Typed.calls.Call {
    for (try c.callsIn(c.file)) |call| {
        if (call.callee_expr == callee_expr) return call;
    }
    return null;
}

/// What a forward's one statement holds: the call of its replacement, and whether the statement
/// catches every error that call returns as null (`return f(...) catch null`, or a `catch |e|
/// switch (e)` each of whose prongs is `null`), where the function returns `?T` for `f`'s `E!T`.
const Forwarded = struct { call: Ast.Node.Index, catches_null: bool };

/// The call `function`'s one statement makes, where that is a call of `replacement`: `return
/// replacement(...)`, `replacement(...);`, or `return replacement(...) catch null`.
fn forwarded(c: *Context, function: binding.Decl, replacement: binding.Decl) Context.Error!?Forwarded {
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
    const catches_null = tree.nodeTag(expression) == .@"catch" and nullForEvery(tree, tree.nodeData(expression).node_and_node[1]);
    const made = if (catches_null) tree.nodeData(expression).node_and_node[0] else expression;
    var call_buffer: [1]Ast.Node.Index = undefined;
    const call = tree.fullCall(&call_buffer, made) orelse return null;
    return switch (try c.definition(function.file, call.ast.fn_expr)) {
        .decl => |callee| if (std.meta.eql(callee, replacement)) .{ .call = made, .catches_null = catches_null } else null,
        .none, .unknown => null,
    };
}

/// Whether a `catch`'s handler is `null` whatever the error: `null`, or a switch each of whose
/// prongs is `null`.
fn nullForEvery(tree: *const Ast, handler: Ast.Node.Index) bool {
    if (isNull(tree, handler)) return true;
    const whole = tree.fullSwitch(handler) orelse return false;
    if (whole.ast.cases.len == 0) return false;
    for (whole.ast.cases) |case| {
        if (!isNull(tree, tree.fullSwitchCase(case).?.ast.target_expr)) return false;
    }
    return true;
}

fn isNull(tree: *const Ast, node: Ast.Node.Index) bool {
    return tree.nodeTag(node) == .identifier and std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(node)), "null");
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

/// An argument as the calling file writes it, for a place no operator binds into, its line ended
/// where it ends in a multiline string's: what follows it is no part of the string.
fn wholeText(c: *Context, tree: *const Ast, node: Ast.Node.Index) Context.Error![]const u8 {
    return c.allocator.print("{s}{s}", .{ tree.getNodeSource(node), syntax.lineClose(tree.tokenTag(tree.lastToken(node))) });
}

/// `wholeText` for any place: bracketed where an operator could bind into it.
pub fn argumentText(c: *Context, tree: *const Ast, node: Ast.Node.Index) Context.Error![]const u8 {
    const written = try wholeText(c, tree, node);
    return switch (tree.nodeTag(node)) {
        .multiline_string_literal, .identifier, .field_access, .call, .call_comma, .call_one, .call_one_comma, .builtin_call, .builtin_call_comma, .builtin_call_two, .builtin_call_two_comma, .number_literal, .string_literal, .char_literal, .enum_literal, .error_value, .grouped_expression, .array_access, .slice_open, .slice, .slice_sentinel, .deref, .unwrap_optional, .struct_init_dot, .struct_init_dot_comma, .struct_init_dot_two, .struct_init_dot_two_comma, .array_init_dot, .array_init_dot_comma, .array_init_dot_two, .array_init_dot_two_comma, .struct_init, .struct_init_comma, .struct_init_one, .struct_init_one_comma, .array_init, .array_init_comma, .array_init_one, .array_init_one_comma => written,
        else => c.allocator.print("({s})", .{written}),
    };
}

/// Whether evaluating `node` reads and writes nothing a reordering could change: a name, a
/// member path, a literal, an address of one, or an anonymous literal of them.
pub fn pure(tree: *const Ast, node: Ast.Node.Index) bool {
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

/// Whether a `pure` argument is one value however late it is read: a literal, the name of a
/// `const`, a parameter, a capture or a function, an address of a name, or an anonymous literal of
/// them. A `var`, and a member read, which may go through a pointer, are what other code writes.
fn steady(tree: *const Ast, model: *const Model, node: Ast.Node.Index) bool {
    switch (tree.nodeTag(node)) {
        .identifier => {
            const reference = model.reference(node) orelse return false;
            const id = reference.declaration orelse return reference.unknown == .primitive;
            const record = model.declarations[@backingInt(id)];
            if (record.kind != .variable) return true;
            const declared = tree.fullVarDecl(record.node) orelse return false;
            return tree.tokenTag(declared.ast.mut_token) == .keyword_const;
        },
        .number_literal, .string_literal, .char_literal, .enum_literal, .error_value => return true,
        .address_of => {
            const operand = syntax.ungrouped(tree, tree.nodeData(node).node);
            return tree.nodeTag(operand) == .identifier or steady(tree, model, operand);
        },
        .grouped_expression => return steady(tree, model, tree.nodeData(node).node_and_token[0]),
        else => {},
    }
    var buffer: [2]Ast.Node.Index = undefined;
    if (tree.fullStructInit(&buffer, node)) |literal| {
        if (literal.ast.type_expr != .none) return false;
        for (literal.ast.fields) |field| if (!steady(tree, model, field)) return false;
        return true;
    }
    if (tree.fullArrayInit(&buffer, node)) |literal| {
        if (literal.ast.type_expr != .none) return false;
        for (literal.ast.elements) |element| if (!steady(tree, model, element)) return false;
        return true;
    }
    return false;
}
