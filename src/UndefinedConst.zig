//! Hygiene: `const x: T = undefined;`: a constant is never written, so every read of it reads
//! undefined memory. A name read only inside `@TypeOf` (a type spelled through a value:
//! `@TypeOf(x.f)`) reads no value, and is not reported; nor is one read only as an array's `.len`,
//! its own or a part's, which the type states, nor one only its address is taken
//! of, or a part's (`p == &x`, `x[0..]`), nor one never named at all (D001's), nor one of a type
//! that holds no byte (`const context: Context = undefined;`, `Context` a struct of no fields). A
//! `.len` whose holder's type is not known is undecided, as is a type that may hold none.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const Model = @import("Model.zig");
const binding = @import("binding.zig");
const syntax = @import("syntax.zig");
const Project = @import("Project.zig");
const Typed = @import("Typed.zig");
const Written = @import("Written.zig");

/// The types of types a constant's bytes are looked for through.
const max_depth = 16;

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    for (model.declarations, 0..) |decl, d| {
        if (decl.kind != .variable) continue;
        const declared = tree.fullVarDecl(decl.node) orelse continue;
        if (tree.tokenTag(declared.ast.mut_token) != .keyword_const) continue;
        const value = declared.ast.init_node.unwrap() orelse continue;
        if (tree.nodeTag(value) != .identifier or !std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(value)), "undefined")) continue;
        const written = declared.ast.type_node.unwrap();
        var undecided: ?binding.Unknown = null;
        const read = for (model.references) |reference| {
            if (reference.declaration != @as(Model.Declaration.Id, @fromBackingInt(@intCast(d)))) continue;
            switch (try readsValue(c, tree, model, reference.node, written)) {
                .yes => break true,
                .no => {},
                .unknown => |why| undecided = why,
            }
        } else false;
        if (read) {
            // A type that holds no byte has none to read undefined.
            if (written) |type_node| switch (try holdsBytes(c, .{ .file = c.file, .index = @fromBackingInt(@intCast(d)) }, type_node)) { // safe: declarations are counted in u32
                .yes => {},
                .no => continue,
                .unknown => |why| {
                    try c.undecidedAt(rule, decl.token, why);
                    continue;
                },
            };
            try c.at(rule, decl.token, try c.allocator.print("constant '{s}' is `undefined` and never written: each read of it is undefined behaviour", .{decl.name}));
        } else if (undecided) |why| try c.undecidedAt(rule, decl.token, why);
    }
}

/// Whether a value of the type `node` writes for the constant `constant` holds a byte a read can
/// find undefined: by the type written, else by the one the compilation gives the constant.
fn holdsBytes(c: *Context, constant: binding.Decl, node: Ast.Node.Index) Context.Error!binding.Is {
    const by_source = try typeHoldsBytes(c, c.file, node, 0);
    if (by_source != .unknown) return by_source;
    const value = try c.declaration(constant);
    var each: Typed.Join = .{};
    for (Typed.valueParts(&value)) |part| each.add(part, switch (part) {
        .instance => |held| switch (try containerHoldsBytes(c, held, 0)) {
            .yes => true,
            .no => false,
            .unknown => null,
        },
        .primitive => |name| primitiveHoldsBytes(name),
        .pointer, .optional, .error_union, .error_set => true,
        .array, .unknown, .container, .function, .alternatives => null,
    });
    const holds = each.agreed() orelse return by_source;
    return if (holds) .yes else .no;
}

/// `holdsBytes` of the type written at `node` of `file`: `void`, `u0`, an array of none and a
/// struct, an enum or a union whose parts leave nothing to tell apart hold none.
fn typeHoldsBytes(c: *Context, file: Project.FileId, node: Ast.Node.Index, depth: u8) Context.Error!binding.Is {
    if (depth == max_depth) return .{ .unknown = .cycle };
    const source = c.project.at(file);
    const tree = &source.file.tree;
    const at = syntax.ungrouped(tree, node);
    if (tree.fullPtrType(at) != null) return .yes;
    switch (tree.nodeTag(at)) {
        .optional_type, .error_union, .anyframe_type => return .yes,
        .array_type, .array_type_sentinel => {
            const array = tree.fullArrayType(at).?; // unreachable: the tag is an array type's
            const element = try typeHoldsBytes(c, file, array.ast.elem_type, depth + 1);
            if (element == .no) return .no;
            // A sentinel is an element past the length, whatever the length is.
            if (array.ast.sentinel != .none) return element;
            const length = Written.constantInteger(tree, &source.model, array.ast.elem_count) orelse return .{ .unknown = .comptime_dependent };
            return if (length == 0) .no else element;
        },
        else => {},
    }
    const named = try c.spelled(file, at);
    var each: Typed.Join = .{};
    for (Typed.valueParts(&named)) |part| each.add(part, switch (part) {
        .primitive => |name| primitiveHoldsBytes(name),
        .container => |held| switch (try containerHoldsBytes(c, held, depth + 1)) {
            .yes => true,
            .no => false,
            .unknown => null,
        },
        .instance, .pointer, .array, .optional, .error_union, .error_set, .function, .unknown, .alternatives => null,
    });
    if (each.agreed()) |holds| return if (holds) .yes else .no;
    // `const Buffer = [16]u8;`: a name for a type that is no container's.
    return switch (try Written.typeNamed(c, file, at)) {
        .at => |named_at| typeHoldsBytes(c, named_at.file, named_at.node, depth + 1),
        .unknown => |why| .{ .unknown = if (named == .unknown) named.unknown else why },
    };
}

/// Whether a primitive holds a byte; null for one no constant of it is read as the program runs, and
/// for `undefined`, the value a declaration of no known type gives (`Context.declaration`).
fn primitiveHoldsBytes(name: []const u8) ?bool {
    for ([_][]const u8{ "void", "u0", "i0" }) |none| if (std.mem.eql(u8, name, none)) return false;
    for ([_][]const u8{ "type", "noreturn", "anyopaque", "comptime_int", "comptime_float", "@Int", "undefined" }) |other| if (std.mem.eql(u8, name, other)) return null;
    return true;
}

/// `holdsBytes` of a container: a struct with a field that does; an enum of two values or more, or
/// one that writes its tag's type; a union of two fields or more.
fn containerHoldsBytes(c: *Context, held: Typed.Container, depth: u8) Context.Error!binding.Is {
    if (depth == max_depth) return .{ .unknown = .cycle };
    const source = c.project.at(held.file);
    const tree = &source.file.tree;
    const node = source.model.scopes[@backingInt(held.scope)].node;
    var buffer: [2]Ast.Node.Index = undefined;
    const written = tree.fullContainerDecl(&buffer, node);
    const kind = if (written) |container| tree.tokenTag(container.ast.main_token) else .keyword_struct;
    const members = if (written) |container| container.ast.members else tree.rootDecls();
    if (kind == .keyword_opaque) return .{ .unknown = .untyped };
    if (kind != .keyword_struct and written.?.ast.arg != .none) return .yes; // unreachable: only a file has no container written, and it is a struct
    var fields: usize = 0;
    var unknown: ?binding.Unknown = null;
    for (members) |member| {
        const field = source.model.containerField(tree, member) orelse continue;
        if (field.comptime_token != null) continue;
        fields += 1;
        if (kind == .keyword_enum) continue;
        const type_node = field.ast.type_expr.unwrap() orelse continue;
        switch (try typeHoldsBytes(c, held.file, type_node, depth + 1)) {
            .yes => return .yes,
            .no => {},
            .unknown => |why| unknown = why,
        }
    }
    if (kind != .keyword_struct and fields > 1) return .yes;
    return if (unknown) |why| .{ .unknown = why } else .no;
}

/// Whether the reference at `node` to a constant whose type is written as `written` reads bytes
/// of it: not inside a `@TypeOf`, as an array's `.len`, or where only an address in it is taken.
fn readsValue(c: *Context, tree: *const Ast, model: *const Model, node: Ast.Node.Index, written: ?Ast.Node.Index) Context.Error!binding.Is {
    var around = node;
    while (model.parentOf(around)) |parent| : (around = parent) if (syntax.isBuiltin(tree, parent, "@TypeOf")) return .no;
    // A pointer's member, element or slice is read through the pointer, the constant itself.
    const points = if (written) |type_node| tree.fullPtrType(syntax.ungrouped(tree, type_node)) != null else false;
    // Whether `at` is a part of the constant, not all of it.
    var part = false;
    // What a read of a value named `len` on the way is; the address of one may still be all taken.
    var read: binding.Is = .yes;
    var at = node;
    while (model.parentOf(at)) |parent| : (at = parent) switch (tree.nodeTag(parent)) {
        .grouped_expression => {},
        .address_of => return .no,
        .field_access => {
            if (std.mem.eql(u8, tree.tokenSlice(tree.nodeData(parent).node_and_token[1]), "len")) {
                read = try readsLength(c, tree, at, if (part) null else written);
                if (read == .no) return .no;
            }
            if (points) return read;
            part = true;
        },
        .array_access => {
            if (points or tree.nodeData(parent).node_and_node[0] != at) return .yes;
            part = true;
        },
        .slice_open, .slice, .slice_sentinel => {
            const sliced = tree.fullSlice(parent).?.ast.sliced; // unreachable: the tag is a slice's
            return if (points or sliced != at) .yes else .no;
        },
        else => return read,
    };
    return read;
}

/// Whether `.len` of `holder` is a value the program holds, a slice's or a field's, and not the
/// length an array's type states: by the type `written` for the constant `holder` is, else by the
/// one the compilation gives it, where every build's says the same.
fn readsLength(c: *Context, tree: *const Ast, holder: Ast.Node.Index, written: ?Ast.Node.Index) Context.Error!binding.Is {
    if (written) |type_node| {
        var held = syntax.ungrouped(tree, type_node);
        if (tree.fullPtrType(held)) |pointer| {
            if (pointer.size != .one) return .yes;
            held = syntax.ungrouped(tree, pointer.ast.child_type);
        }
        if (tree.fullArrayType(held) != null) return .no;
        if (try c.spelled(c.file, held) == .container) return .yes;
    }
    const value = try c.resolveIn(c.file, holder);
    var why: binding.Unknown = .untyped;
    var each: Typed.Join = .{};
    for (Typed.valueParts(&value)) |part| {
        const held = if (part == .pointer and part.pointer.size == .one) part.pointer.child.* else part;
        each.add(held, switch (held) {
            .pointer, .instance => true,
            .array => false,
            .unknown => |unknown| blk: {
                why = unknown;
                break :blk null;
            },
            .primitive, .container, .function, .optional, .error_union, .error_set, .alternatives => null,
        });
    }
    const read = each.agreed() orelse return .{ .unknown = why };
    return if (read) .yes else .no;
}

const one_rule = @import("one_rule_test.zig");

test "undefined const: a constant read as a value reported; one read only in @TypeOf, or a var, not" {
    try one_rule.expectFindings(check, "pub fn f() u32 { const x: u32 = undefined; return x; }", 1);
    try one_rule.expectFindings(check, "const S = struct { f: u8 }; pub fn f() type { const x: S = undefined; return @TypeOf(x.f); }", 0);
    try one_rule.expectFindings(check, "pub fn f() u32 { var x: u32 = undefined; x = 1; return x; }", 0);
    try one_rule.expectFindings(check, "const scratch: [16]u8 = undefined; pub fn f() usize { return scratch.len; }", 0);
    try one_rule.expectFindings(check, "const scratch: [16]u8 = undefined; pub fn f() u8 { return scratch[0]; }", 1);
}

test "undefined const: a length a part's type states and an address taken read no byte; a slice's length and a member through a pointer do" {
    try one_rule.expectFindings(check, "const S = struct { path: [108]u8 }; const probe: S = undefined; pub fn f() usize { return probe.path.len; }", 0);
    try one_rule.expectFindings(check, "const Buffer = [16]u8; const scratch: Buffer = undefined; pub fn f() usize { return scratch.len; }", 0);
    try one_rule.expectFindings(check, "const p: *const [4]u8 = undefined; pub fn f() usize { return p.len; }", 0);
    try one_rule.expectFindings(check, "const N = struct { n: u32 }; const tombstone: N = undefined; pub fn f(p: *const N) bool { return p == &tombstone or &p.n == &tombstone.n; }", 0);
    try one_rule.expectFindings(check, "const none: [0]u8 = undefined; pub fn f() []const u8 { return none[0..]; }", 0);
    try one_rule.expectFindings(check, "const s: []const u8 = undefined; pub fn f() usize { return s.len; }", 1);
    try one_rule.expectFindings(check, "const S = struct { len: usize }; const s: S = undefined; pub fn f() usize { return s.len; }", 1);
    try one_rule.expectFindings(check, "const S = struct { len: usize }; const s: S = undefined; pub fn f(p: *const usize) bool { return p == &s.len or p == &(s.len); }", 0);
    try one_rule.expectFindings(check, "const N = struct { n: u32 }; const p: *const N = undefined; pub fn f() *const u32 { return &p.n; }", 1);
    try one_rule.expectFindings(check, "const S = struct { path: [108]u8 }; const probe: S = undefined; pub fn f(i: usize) u8 { return probe.path[i]; }", 1);
}

test "undefined const: a constant of a type that holds no byte has none to read" {
    try one_rule.expectFindings(check, "const Context = struct { pub fn hash(_: Context, n: u32) u32 { return n; } }; pub fn f(n: u32) u32 { const context: Context = undefined; return context.hash(n); }", 0);
    try one_rule.expectFindings(check, "const Context = struct { inner: struct {}, none: void, no_bytes: [0]u32 }; pub fn f() Context { const context: Context = undefined; return context; }", 0);
    try one_rule.expectFindings(check, "pub fn f() void { const nothing: void = undefined; return nothing; }", 0);
    try one_rule.expectFindings(check, "pub fn f() u0 { const nothing: u0 = undefined; return nothing; }", 0);
    try one_rule.expectFindings(check, "pub fn f() [0]u8 { const none: [0]u8 = undefined; return none; }", 0);
    try one_rule.expectFindings(check, "const One = enum { only }; pub fn f() One { const one: One = undefined; return one; }", 0);
    // A type a caller gives may hold none.
    try one_rule.expectFindings(check, "pub fn f(comptime Context: type) Context { const context: Context = undefined; return context; }", 0);
    try one_rule.expectFindings(check, "const S = struct { none: void, n: u32 }; pub fn f() S { const s: S = undefined; return s; }", 1);
    try one_rule.expectFindings(check, "const Two = enum { a, b }; pub fn f() Two { const two: Two = undefined; return two; }", 1);
    try one_rule.expectFindings(check, "const N = struct { next: ?*N }; pub fn f() N { const n: N = undefined; return n; }", 1);
}
