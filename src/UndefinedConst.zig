//! Hygiene: `const x: T = undefined;`: a constant is never written, so every read of it reads
//! undefined memory. A name read only inside `@TypeOf` (a type spelled through a value:
//! `@TypeOf(x.f)`) reads no value, and is not reported; nor is one read only as an array's `.len`,
//! its own or a part's, which the type states, nor one only its address is taken
//! of, or a part's (`p == &x`, `x[0..]`), nor one never named at all (D001's). A `.len` whose
//! holder's type is not known is undecided.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const Model = @import("Model.zig");
const binding = @import("binding.zig");
const syntax = @import("syntax.zig");
const Typed = @import("Typed.zig");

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
            try c.at(rule, decl.token, try c.allocator.print("constant '{s}' is `undefined` and never written: each read of it is undefined behaviour", .{decl.name}));
        } else if (undecided) |why| try c.undecidedAt(rule, decl.token, why);
    }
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

const breadth = @import("breadth_test.zig");

test "breadth: undefined const: a constant read as a value reported; one read only in @TypeOf, or a var, not" {
    try breadth.expectFindings(check, "pub fn f() u32 { const x: u32 = undefined; return x; }", 1);
    try breadth.expectFindings(check, "const S = struct { f: u8 }; pub fn f() type { const x: S = undefined; return @TypeOf(x.f); }", 0);
    try breadth.expectFindings(check, "pub fn f() u32 { var x: u32 = undefined; x = 1; return x; }", 0);
    try breadth.expectFindings(check, "const scratch: [16]u8 = undefined; pub fn f() usize { return scratch.len; }", 0);
    try breadth.expectFindings(check, "const scratch: [16]u8 = undefined; pub fn f() u8 { return scratch[0]; }", 1);
}

test "breadth: undefined const: a length a part's type states and an address taken read no byte; a slice's length and a member through a pointer do" {
    try breadth.expectFindings(check, "const S = struct { path: [108]u8 }; const probe: S = undefined; pub fn f() usize { return probe.path.len; }", 0);
    try breadth.expectFindings(check, "const Buffer = [16]u8; const scratch: Buffer = undefined; pub fn f() usize { return scratch.len; }", 0);
    try breadth.expectFindings(check, "const p: *const [4]u8 = undefined; pub fn f() usize { return p.len; }", 0);
    try breadth.expectFindings(check, "const N = struct { n: u32 }; const tombstone: N = undefined; pub fn f(p: *const N) bool { return p == &tombstone or &p.n == &tombstone.n; }", 0);
    try breadth.expectFindings(check, "const none: [0]u8 = undefined; pub fn f() []const u8 { return none[0..]; }", 0);
    try breadth.expectFindings(check, "const s: []const u8 = undefined; pub fn f() usize { return s.len; }", 1);
    try breadth.expectFindings(check, "const S = struct { len: usize }; const s: S = undefined; pub fn f() usize { return s.len; }", 1);
    try breadth.expectFindings(check, "const S = struct { len: usize }; const s: S = undefined; pub fn f(p: *const usize) bool { return p == &s.len or p == &(s.len); }", 0);
    try breadth.expectFindings(check, "const N = struct { n: u32 }; const p: *const N = undefined; pub fn f() *const u32 { return &p.n; }", 1);
    try breadth.expectFindings(check, "const S = struct { path: [108]u8 }; const probe: S = undefined; pub fn f(i: usize) u8 { return probe.path[i]; }", 1);
}
