//! P008: two identifying integers of one type meeting in one public signature or one public
//! struct, where nothing keeps one from standing for the other, read from the shape alone.
const std = @import("std");
const Context = @import("RuleContext.zig");
const Typed = @import("Typed.zig");
const binding = @import("binding.zig");
const Model = @import("Model.zig");
const Rule = @import("Rule.zig").Rule;
const Ast = std.zig.Ast;

/// Two or more identifying integers of one type meeting in one public signature or one
/// public struct, where nothing keeps one from standing for the other. A signature is a
/// function's or a function type's (`*const fn (parent_id: u32, child_id: u32) void`), a public
/// function being a `pub` or an `export` one (`exported`), and a
/// struct any container `reached` from outside the file: by a `pub` name, a name a reached
/// declaration uses (`pub const Link = Edge;`), a public signature's (an anonymous struct
/// parameter) or what a reached type function returns. Two names are one integer when their
/// types resolve to it, or are spelled the same and are an integer whatever a build chooses
/// (`const Id = if (wide) u64 else u32`), or one is an integer in every build that a build's
/// choice of the other picks (`Id` against `u32`: both are `u32` in the build that picks it).
/// P008 is hygiene: a type that does not resolve, or two choices whose parts meet (each build
/// chooses on its own), is not shown to be one, and is silent.
pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    const reaches = try reached(c, tree, model);
    for (model.declarations, 0..) |decl, index| {
        if (decl.kind != .function or !(decl.public or reaches[index] or exported(tree, decl)) or c.inTest(decl.token)) continue;
        var buffer: [1]Ast.Node.Index = undefined;
        const proto = tree.fullFnProto(&buffer, decl.node) orelse continue;
        try signature(c, rule, tree, proto, decl.token);
    }
    for (0..tree.nodes.len) |raw| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(raw));
        switch (tree.nodeTag(node)) {
            .fn_proto_simple, .fn_proto_multi, .fn_proto_one, .fn_proto => {},
            else => continue,
        }
        const parent = model.parentOf(node) orelse continue;
        if (tree.nodeTag(parent) == .fn_decl or c.inTest(tree.firstToken(node)) or !try reachedFrom(c, tree, model, reaches, node)) continue;
        var buffer: [1]Ast.Node.Index = undefined;
        try signature(c, rule, tree, tree.fullFnProto(&buffer, node) orelse continue, tree.firstToken(node));
    }
    for (model.scopes) |scope| {
        if (scope.kind != .container and scope.kind != .file) continue;
        // One of a union's fields is active, and what is read of it says which.
        if (scope.kind == .container and tree.tokenTag(tree.nodeMainToken(scope.node)) == .keyword_union) continue;
        if (scope.kind == .container and !publicContainer(tree, model, scope.node) and !try reachedFrom(c, tree, model, reaches, scope.node)) continue;
        var names: std.ArrayList(Ast.TokenIndex) = .empty;
        var kinds: std.ArrayList(Kind) = .empty;
        for (model.declarations, 0..) |decl, field_index| {
            if (decl.kind != .field or decl.scope != scope.id or c.inTest(decl.token) or !identifies(decl.name)) continue;
            const written = (model.containerField(tree, decl.node) orelse continue).ast.type_expr.unwrap() orelse continue;
            const field: binding.Decl = .{ .file = c.file, .index = @fromBackingInt(@intCast(field_index)) }; // safe: declarations are counted in u32
            const kind = (try declaredKind(c, tree, field, written)) orelse continue;
            try names.append(c.allocator, decl.token);
            try kinds.append(c.allocator, kind);
        }
        const pair = meet(names.items, kinds.items) orelse {
            try undecided(c, rule, names.items, kinds.items);
            continue;
        };
        try c.at(rule, pair.second, try c.allocator.print("fields '{s}' and '{s}' are both {s} that identify: one may be stored for the other; a distinct type for each (an enum, or a package's id type) keeps them apart", .{ tree.tokenSlice(pair.first), tree.tokenSlice(pair.second), pair.kind }));
    }
}

/// A016 over one signature's parameters, reported at `at`.
fn signature(c: *Context, rule: Rule, tree: *const Ast, proto: Ast.full.FnProto, at: Ast.TokenIndex) Context.Error!void {
    var names: std.ArrayList(Ast.TokenIndex) = .empty;
    var kinds: std.ArrayList(Kind) = .empty;
    // A generic function's parameters are each instance's own: what the compiled instances give
    // them is not every call's, so only the type written is read.
    var generic = false;
    var scan = proto.iterate(tree);
    while (scan.next()) |param| {
        if (param.type_expr == null) generic = true;
        if (param.comptime_noalias) |token| if (tree.tokenTag(token) == .keyword_comptime) {
            generic = true;
        };
    }
    var it = proto.iterate(tree);
    while (it.next()) |param| {
        const name = param.name_token orelse continue;
        // By the name it declares: `@"parent_id"` is `parent_id`.
        if (param.comptime_noalias != null or !identifies(try Model.identifier(c.allocator, tree.tokenSlice(name)))) continue;
        // `anytype` is whatever a caller gives, an integer among them; a compiled function's
        // parameter is the type its compilation gives it.
        const kind: Kind = if (param.type_expr) |written| (if (generic) try kindOf(c, tree, written) else if (parameter(c, name)) |decl| try declaredKind(c, tree, decl, written) else try kindOf(c, tree, written)) orelse continue else .{ .spelled = "anytype", .unknown = true };
        try names.append(c.allocator, name);
        try kinds.append(c.allocator, kind);
    }
    const pair = meet(names.items, kinds.items) orelse return undecided(c, rule, names.items, kinds.items);
    try c.at(rule, at, try c.allocator.print("'{s}' and '{s}' are both {s} that identify: one may be passed for the other; a distinct type for each (an enum, or a package's id type) keeps them apart", .{ tree.tokenSlice(pair.first), tree.tokenSlice(pair.second), pair.kind }));
}

/// What an identifying name's type may be as an integer (`kindOf`): the integers it resolves
/// to, one or a build's choice; whether each choice is one (`all`); whether which one it is
/// does not resolve (`unknown`).
const Kind = struct {
    spelled: []const u8,
    integers: []const []const u8 = &.{},
    all: bool = false,
    unknown: bool = false,
    /// Why the type does not resolve, where it does not.
    why: ?binding.Unknown = null,
};

/// The parameter of this file `name` declares.
fn parameter(c: *Context, name: Ast.TokenIndex) ?binding.Decl {
    const model = &c.project.at(c.file).model;
    for (model.declarations, 0..) |decl, i| if (decl.kind == .parameter and decl.token == name) return .{ .file = c.file, .index = @fromBackingInt(@intCast(i)) }; // safe: declarations are counted in u32
    return null;
}

/// What a parameter's or field's type may be as an integer: the build's choice the source
/// writes, else the type its compilation gives `decl`, else the type written (`kindOf`).
fn declaredKind(c: *Context, tree: *const Ast, decl: binding.Decl, written: Ast.Node.Index) Context.Error!?Kind {
    // A type the source writes as a build's choice (`if (wide) u64 else u32`) is each build's,
    // where one compilation gives only its own.
    const chosen = try kindOf(c, tree, written);
    if (chosen) |kind| if (kind.integers.len > 1) return kind;
    const value = try c.declaration(decl);
    if (value == .unknown) return chosen;
    return kindOfValue(c, spelledAt(tree, written), value);
}

fn spelledAt(tree: *const Ast, node: Ast.Node.Index) []const u8 {
    const first = tree.firstToken(node);
    const last = tree.lastToken(node);
    return tree.source[tree.tokenStart(first) .. tree.tokenStart(last) + tree.tokenSlice(last).len];
}

/// The integers a type written at `node` may be, or the optional of it may hold; null for a type
/// that is none in any build.
fn kindOf(c: *Context, tree: *const Ast, node: Ast.Node.Index) Context.Error!?Kind {
    return kindOfValue(c, spelledAt(tree, node), try c.resolveIn(c.file, node));
}

/// The integers `resolved` may be, spelled `spelled`.
fn kindOfValue(c: *Context, spelled: []const u8, resolved: Typed.Value) Context.Error!?Kind {
    // An optional id is the id's integer where it is one (`parent_id: ?u32, child_id: ?u32`).
    var value = resolved;
    while (value == .optional) value = value.optional.*;
    switch (value) {
        .unknown => |why| return .{ .spelled = spelled, .unknown = true, .why = why },
        // `@Int` of a width computed as the program compiles: an integer, which one unread.
        .primitive => |name| return if (std.mem.eql(u8, name, "@Int")) .{ .spelled = spelled, .all = true, .unknown = true } else .{ .spelled = spelled, .integers = try c.allocator.dupe([]const u8, &.{integer(value) orelse return null}), .all = true },
        .alternatives => |each| {
            var integers: std.ArrayList([]const u8) = .empty;
            var computed: usize = 0;
            for (each) |alternative| {
                if (integer(alternative)) |name| try integers.append(c.allocator, name);
                if (alternative == .primitive and std.mem.eql(u8, alternative.primitive, "@Int")) computed += 1;
            }
            if (integers.items.len + computed == 0) return null;
            return .{ .spelled = spelled, .integers = integers.items, .all = integers.items.len + computed == each.len, .unknown = computed != 0 };
        },
        else => return null,
    }
}

/// The first two names that are one integer in every build, or in a build one's choice picks.
fn meet(names: []const Ast.TokenIndex, kinds: []const Kind) ?struct { first: Ast.TokenIndex, second: Ast.TokenIndex, kind: []const u8 } {
    for (kinds, 0..) |kind, i| for (kinds[0..i], 0..) |earlier, j| {
        if (oneInteger(earlier, kind)) return .{ .first = names[j], .second = names[i], .kind = if (kind.integers.len == 1) kind.integers[0] else if (earlier.integers.len == 1) earlier.integers[0] else kind.spelled };
    };
    return null;
}

/// Two or more identifying names no two of which are known to be one integer, where a type of
/// theirs does not resolve: undecided at the first such name.
fn undecided(c: *Context, rule: Rule, names: []const Ast.TokenIndex, kinds: []const Kind) Context.Error!void {
    if (names.len < 2) return;
    for (names, kinds) |name, kind| if (kind.why) |why| return c.undecidedAt(rule, name, why);
}

/// Whether two types are one integer in some build, certainly: spelled alike and an integer
/// whatever a build chooses; each the one same integer; or one integer in every build that the
/// other's choice, read part by part, holds (the build that picks it).
fn oneInteger(a: Kind, b: Kind) bool {
    if (a.all and b.all and std.mem.eql(u8, a.spelled, b.spelled)) return true;
    return picks(a, b) or picks(b, a);
}

/// Whether `one` is a single integer in every build and `choice` holds it among its parts.
fn picks(one: Kind, choice: Kind) bool {
    if (one.integers.len != 1 or !one.all or one.unknown) return false;
    for (choice.integers) |part| if (std.mem.eql(u8, part, one.integers[0])) return true;
    return false;
}

/// Which of a file's declarations at container level code outside the file may reach (by
/// declaration): a `pub` one in a place that is reached, and one a reached place names
/// (`pub const Link = Edge;`, a public signature's type). A test's names reach nothing.
fn reached(c: *Context, tree: *const Ast, model: *const Model) Context.Error![]const bool {
    const out = try c.allocator.alloc(bool, model.declarations.len);
    @memset(out, false);
    var changed = true;
    while (changed) {
        changed = false;
        for (model.declarations, 0..) |decl, index| {
            if (out[index] or !(decl.public or exported(tree, decl)) or !atContainerLevel(model, decl)) continue;
            if (model.parentOf(decl.node)) |parent| if (!try reachedFrom(c, tree, model, out, parent)) continue;
            out[index] = true;
            changed = true;
        }
        for (model.references) |reference| {
            const decl = reference.declaration orelse continue;
            if (out[@backingInt(decl)] or !atContainerLevel(model, model.declarations[@backingInt(decl)]) or c.inTest(reference.token)) continue;
            if (!try reachedFrom(c, tree, model, out, reference.node)) continue;
            out[@backingInt(decl)] = true;
            changed = true;
        }
    }
    return out;
}

/// Whether a declaration is an `export` one, which code outside the program reaches by its
/// symbol: a function or a variable.
fn exported(tree: *const Ast, decl: Model.Declaration) bool {
    var buffer: [1]Ast.Node.Index = undefined;
    const token = if (decl.kind == .function)
        (tree.fullFnProto(&buffer, decl.node) orelse return false).extern_export_inline_token
    else if (decl.kind == .variable)
        (tree.fullVarDecl(decl.node) orelse return false).extern_export_token
    else
        return false;
    return tree.tokenTag(token orelse return false) == .keyword_export;
}

/// Whether a declaration is a container's or the file's own: a constant, variable or function.
fn atContainerLevel(model: *const Model, decl: Model.Declaration) bool {
    if (decl.kind != .variable and decl.kind != .function) return false;
    const kind = model.scopes[@backingInt(decl.scope)].kind;
    return kind == .container or kind == .file;
}

/// Whether code outside the file may reach the place `node` is in: the declaration at container
/// level that holds it is reached (`reached`), and a function's body is passed only in a type
/// function, whose result is what it returns.
fn reachedFrom(c: *Context, tree: *const Ast, model: *const Model, out: []const bool, node: Ast.Node.Index) Context.Error!bool {
    var child = node;
    while (model.parentOf(child)) |parent| : (child = parent) {
        const name = switch (tree.nodeTag(parent)) {
            .fn_decl => name: {
                var buffer: [1]Ast.Node.Index = undefined;
                const proto = tree.fullFnProto(&buffer, parent).?;
                if (tree.nodeData(parent).node_and_node[1] == child) {
                    const result = proto.ast.return_type.unwrap() orelse return false;
                    const value = try c.resolveIn(c.file, result);
                    if (value != .primitive or !std.mem.eql(u8, value.primitive, "type")) return false;
                }
                break :name proto.name_token orelse continue;
            },
            .global_var_decl, .local_var_decl, .simple_var_decl, .aligned_var_decl => tree.fullVarDecl(parent).?.ast.mut_token + 1,
            // A container's `comptime` block has no name code outside the file can reach it by
            // (`comptime { _ = &f; }` keeps `f` analysed, and reaches it from nowhere).
            .@"comptime" => {
                const holder = model.parentOf(parent) orelse return false;
                var buffer: [2]Ast.Node.Index = undefined;
                if (holder == .root or tree.fullContainerDecl(&buffer, holder) != null) return false;
                continue;
            },
            else => continue,
        };
        const decl = model.lookup(model.scopeOf(name), try Model.identifier(c.allocator, tree.tokenSlice(name)), name) orelse continue;
        if (model.declarations[@backingInt(decl)].node != parent or !atContainerLevel(model, model.declarations[@backingInt(decl)])) continue;
        return out[@backingInt(decl)];
    }
    return true;
}

/// Whether a name says what it holds identifies something: `id`, `index`, `idx` or `handle`, in
/// any case alone, or as the last word: after `_` in lower or upper case (`node_id`,
/// `node_ID`, `NODE_ID`), or camelCase (`nodeIndex`, `nodeID`).
fn identifies(name: []const u8) bool {
    for ([_][]const u8{ "id", "index", "handle", "idx" }) |word| {
        if (std.ascii.eqlIgnoreCase(name, word)) return true;
        if (name.len <= word.len) continue;
        const head = name[0 .. name.len - word.len];
        const tail = name[name.len - word.len ..];
        if (head.len == 0) continue;
        const before = head[head.len - 1];
        if (before == '_' and (std.mem.eql(u8, tail, word) or (upper(tail) and std.ascii.eqlIgnoreCase(tail, word)))) return true;
        // camelCase: the word starts upper case, or is all upper case (`parentID`), after a
        // lower-case letter or digit.
        if (std.ascii.isUpper(tail[0]) and std.ascii.eqlIgnoreCase(tail, word) and (std.mem.eql(u8, tail[1..], word[1..]) or upper(tail)) and (std.ascii.isLower(before) or std.ascii.isDigit(before))) return true;
    }
    return false;
}

/// Whether every byte of a word is an upper-case letter.
fn upper(word: []const u8) bool {
    for (word) |byte| if (!std.ascii.isUpper(byte)) return false;
    return true;
}

/// The integer type a resolved value names, by its spelling in Zig (`u32`, `usize`, `c_uint`).
fn integer(value: Typed.Value) ?[]const u8 {
    const name = switch (value) {
        .primitive => |name| name,
        // Its callers read a choice part by part: a choice is no one integer type.
        .alternatives => return null,
        else => return null,
    };
    // By `Typed.integerType`, the one reading of a primitive integer: Zig's `uN`, `iN`,
    // `usize`, `isize` and C's (`c_uint`); `comptime_int` is no type a value is held in.
    return switch (Typed.integerType(value, 64)) {
        .int => name,
        .literal, .unknown => null,
    };
}

/// Whether a container is declared `pub` (`pub const S = struct { ... }`).
fn publicContainer(tree: *const Ast, model: *const Model, node: Ast.Node.Index) bool {
    const parent = model.parentOf(node) orelse return true;
    const variable = tree.fullVarDecl(parent) orelse return false;
    return variable.visib_token != null;
}
