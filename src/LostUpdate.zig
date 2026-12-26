//! Correctness: a compound assignment whose right side calls a function handed the place it
//! updates. Zig loads the left side before it evaluates the right, so what the call writes there
//! is lost: `at.* += (try f(bytes, at)).bytes` adds to the `at.*` from before `f` ran.
//! The left side is read when it is a name followed by field accesses, dereferences and indexes
//! whose index runs no code (`x`, `x.f`, `p.*`, `p.f`, `a[i].f`). A call anywhere on the right is
//! handed the place when one of its arguments, past casts that keep the address (`@as`,
//! `@ptrCast`, `@alignCast`, `@constCast`, `@volatileCast`: `x += f(@as(*u32, &x))`), is:
//! - `&q`, for `q` the left side or a place it is written through (`x += f(&x)`,
//!   `x.a.b += f(&x.a)`);
//! - a pointer the left side dereferences (`p.* += f(p)`, `p.*.f += f(p)`);
//! - the name the left side starts with, where that name's declaration writes a pointer type and
//!   the left side reaches through it (`p: *S` and `p.n += f(p)`, `s: []u32` and
//!   `s[i] += f(s)`; not `s.len += f(s)`, whose `len` is the name's own).
//! Hygiene: a call handed the place is reported whether or not its body writes there, but not where
//! the function takes it by a pointer to a constant (`b[0] ^= sum(b)`, `fn sum(s: []const u8)`),
//! which writes nothing, unless the left side dereferences a pointer held there. What the
//! syntax does not show is silent, so the silence claims nothing. An alias the
//! syntax does not show is not read: a pointer copied into another name, a method's receiver, and
//! an address held in a field of an argument (`x += f(.{ .p = &x })`, excluded: an aggregate's
//! fields are not searched).
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const Written = @import("Written.zig");
const Model = @import("Model.zig");
const syntax = @import("syntax.zig");
const Typed = @import("Typed.zig");
const binding = @import("binding.zig");

/// The most steps a left side is read through; a longer one is not read.
const max_steps = 16;

/// A left side: the places it is written through, itself first and its name last.
const Place = struct {
    steps: [max_steps]Ast.Node.Index = undefined,
    step_count: usize = 0,

    fn root(p: *const Place) Ast.Node.Index {
        return p.steps[p.step_count - 1];
    }

    /// Whether the left side is reached from its step `step` through a pointer it dereferences by
    /// name (`p.*.n` from `p`): memory a constant holding that pointer leaves writable.
    fn throughPointer(p: *const Place, tree: *const Ast, step: usize) bool {
        for (p.steps[0..step]) |each| if (tree.nodeTag(each) == .deref) return true;
        return false;
    }
};

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    const calls = try c.callsIn(c.file);
    for (0..tree.nodes.len) |i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const assigned = syntax.assignment(tree, node) orelse continue;
        if (assigned.operator == null) continue;
        const target = assigned.target;
        const value = assigned.value;
        const place = read(tree, target) orelse continue;
        const first = tree.firstToken(value);
        const last = tree.lastToken(value);
        for (calls) |made| {
            const call_node = made.node;
            if (tree.firstToken(call_node) < first or tree.lastToken(call_node) > last) continue;
            var buffer: [1]Ast.Node.Index = undefined;
            const call = tree.fullCall(&buffer, call_node) orelse continue;
            const handed = for (call.ast.params, 0..) |argument, position| {
                const step = hands(tree, model, &place, argument) orelse continue;
                if (try onlyReads(c, made, position) and !place.throughPointer(tree, step)) continue;
                break argument;
            } else continue;
            try c.at(rule, tree.nodeMainToken(node), try c.allocator.print(
                "`{s}` is loaded before the call on the right runs, and the call is handed `{s}`: what it writes there is lost; name the call's result in a statement before",
                .{ tree.getNodeSource(target), tree.getNodeSource(handed) },
            ));
            break;
        }
    }
}

/// The left side's steps, or null where it is not a name followed by field accesses,
/// dereferences and indexes that run no code.
fn read(tree: *const Ast, target: Ast.Node.Index) ?Place {
    var place: Place = .{};
    var at = Written.ungrouped(tree, target);
    while (true) {
        if (place.step_count == max_steps) return null;
        place.steps[place.step_count] = at;
        place.step_count += 1;
        switch (tree.nodeTag(at)) {
            .identifier => return place,
            .field_access => at = tree.nodeData(at).node_and_token[0],
            .deref => at = tree.nodeData(at).node,
            .array_access => {
                const indexed, const index = tree.nodeData(at).node_and_node;
                if (Written.mayRun(tree, index)) return null;
                at = indexed;
            },
            else => return null,
        }
        at = Written.ungrouped(tree, at);
    }
}

/// Whether each function `made` may call takes its argument at `position` (as the call writes
/// them) by a pointer to a constant, optional or not (`*const T`, `[]const u8`): it writes nothing
/// there. A callee or a parameter's type not known is no answer: false.
fn onlyReads(c: *Context, made: Typed.calls.Call, position: usize) Context.Error!bool {
    const functions: []const binding.Decl = switch (made.callee) {
        .function => |*function| function[0..1],
        .choice => |each| each,
        .any => return false,
    };
    const received: usize = switch (made.receiver) {
        .none => 0,
        .bound => 1,
        .unknown => return false,
    };
    for (functions) |function| {
        const source = c.project.at(function.file);
        const tree = &source.file.tree;
        var buffer: [1]Ast.Node.Index = undefined;
        const proto = tree.fullFnProto(&buffer, source.model.declarations[@backingInt(function.index)].node) orelse return false;
        var parameters = proto.iterate(tree);
        var at: usize = 0;
        const written = while (parameters.next()) |parameter| : (at += 1) {
            if (at == position + received) break parameter.type_expr orelse return false;
        } else return false;
        var held = Written.ungrouped(tree, written);
        if (tree.nodeTag(held) == .optional_type) held = Written.ungrouped(tree, tree.nodeData(held).node);
        const pointer = tree.fullPtrType(held) orelse return false;
        if (pointer.const_token == null) return false;
    }
    return functions.len != 0;
}

/// The step of `place` that `argument` hands a call the memory of, in one of the forms the file's
/// comment lists; null where it hands none.
fn hands(tree: *const Ast, model: *const Model, place: *const Place, argument: Ast.Node.Index) ?usize {
    const handed = uncast(tree, argument);
    if (tree.nodeTag(handed) == .address_of) {
        const operand = Written.ungrouped(tree, tree.nodeData(handed).node);
        for (place.steps[0..place.step_count], 0..) |step, i| {
            if (Written.sameTokens(tree, operand, step)) return i;
        }
        return null;
    }
    for (place.steps[0..place.step_count], 0..) |step, i| {
        if (tree.nodeTag(step) == .deref and Written.sameTokens(tree, handed, tree.nodeData(step).node)) return i;
    }
    if (place.step_count < 2 or tree.nodeTag(handed) != .identifier) return null;
    if (!Written.sameTokens(tree, handed, place.root())) return null;
    const written = Written.typeOf(tree, model, place.root()) orelse return null;
    const pointer = tree.fullPtrType(written) orelse return null;
    // A slice's own `len` or `ptr` is in the name itself: the call is handed a copy of it.
    if (pointer.size != .one and place.step_count == 2 and tree.nodeTag(place.steps[0]) == .field_access) return null;
    return place.step_count - 2;
}

/// `argument` past parentheses and the casts that keep an address: `@as(T, a)`'s `a`, and the one
/// operand of `@ptrCast`, `@alignCast`, `@constCast` and `@volatileCast`.
fn uncast(tree: *const Ast, argument: Ast.Node.Index) Ast.Node.Index {
    var node = Written.ungrouped(tree, argument);
    for (0..max_steps) |_| {
        const name = syntax.builtinName(tree, node) orelse return node;
        var buffer: [2]Ast.Node.Index = undefined;
        const args = syntax.builtinArgs(tree, node, &buffer);
        if (std.mem.eql(u8, name, "@as") and args.len == 2) {
            node = Written.ungrouped(tree, args[1]);
            continue;
        }
        const keeps = for ([_][]const u8{ "@ptrCast", "@alignCast", "@constCast", "@volatileCast" }) |each| {
            if (std.mem.eql(u8, name, each)) break true;
        } else false;
        if (!keeps or args.len != 1) return node;
        node = Written.ungrouped(tree, args[0]);
    }
    return node;
}

const one_rule = @import("one_rule_test.zig");

test "lost update: a call on the right handed the place the left side updates" {
    // The form packages met: a pointer the left side dereferences, handed to the call.
    try one_rule.expectFindings(check, "fn f(b: []const u8, at: *usize) usize { at.* += 1; return b.len; } pub fn g(b: []const u8, at: *usize) void { at.* += f(b, at); }", 1);
    try one_rule.expectFindings(check, "const R = struct { bytes: usize }; fn f(at: *usize) !R { at.* += 1; return .{ .bytes = 2 }; } pub fn g(at: *usize) !void { at.* += (try f(at)).bytes; }", 1);
    // The address of the left side, or of a place it is written through.
    try one_rule.expectFindings(check, "fn f(x: *u32) u32 { x.* = 0; return 1; } pub fn g() u32 { var x: u32 = 1; x += f(&x); return x; }", 1);
    try one_rule.expectFindings(check, "const S = struct { a: struct { b: u32 } }; fn f(a: anytype) u32 { _ = a; return 1; } pub fn g(s: *S) void { var x: S = s.*; x.a.b -= f(&x.a); s.* = x; }", 1);
    // A field reached through a pointer the name's declaration writes, or an index into a slice.
    try one_rule.expectFindings(check, "const S = struct { n: u32 }; fn f(s: *S) u32 { s.n = 0; return 1; } pub fn g(s: *S) void { s.n += f(s); }", 1);
    try one_rule.expectFindings(check, "fn f(s: []u32) u32 { s[0] = 0; return 1; } pub fn g(s: []u32) void { s[0] |= f(s); }", 1);
    try one_rule.expectFindings(check, "const S = struct { n: u32 }; fn f(p: *S) u32 { _ = p; return 1; } pub fn g(p: *S) void { p.*.n *= f(p); }", 1);
    // The address behind a cast that keeps it.
    try one_rule.expectFindings(check, "fn f(x: *u32) u32 { x.* = 0; return 1; } pub fn g() u32 { var x: u32 = 1; x += f(@as(*u32, &x)); return x; }", 1);
}

test "lost update: a slice's own len is no place a copy of the slice reaches; its elements, and the len a pointer to it reaches, are" {
    const f = "fn f(s: []u8) u8 { return s[0]; }\nfn g(s: *[]u8) usize { return s.len; }\n";
    try one_rule.expectFindings(check, f ++ "pub fn h(b: []u8) void { var s: []u8 = b[0..0]; s.len += f(s); _ = &s; }", 0);
    try one_rule.expectFindings(check, f ++ "pub fn h(b: []u8) void { b[0] += f(b); }", 1);
    try one_rule.expectFindings(check, f ++ "pub fn h(b: []u8) void { b.ptr[0] += f(b); }", 1);
    try one_rule.expectFindings(check, f ++ "pub fn h(b: *[]u8) void { b.len += g(b); }", 1);
}

test "lost update: what the syntax does not show is not read" {
    // The call is handed something else, or a copy.
    try one_rule.expectFindings(check, "fn f(b: []const u8, at: usize) usize { return b.len + at; } pub fn g(b: []const u8, at: *usize) void { at.* += f(b, at.*); }", 0);
    try one_rule.expectFindings(check, "const S = struct { n: u32 }; fn f(s: S) u32 { return s.n; } pub fn g() void { var s: S = .{ .n = 1 }; s.n += f(s); _ = &s; }", 0);
    try one_rule.expectFindings(check, "fn f(a: [2]u32) u32 { return a[0]; } pub fn g() void { var a: [2]u32 = .{ 1, 2 }; a[0] += f(a); _ = &a; }", 0);
    // The call's result named first: the load comes after it.
    try one_rule.expectFindings(check, "fn f(at: *usize) usize { at.* += 1; return 1; } pub fn g(at: *usize) void { const n = f(at); at.* += n; }", 0);
    // A pointer whose type is not written, a method's receiver, and a plain assignment.
    try one_rule.expectFindings(check, "fn f(p: *u32) u32 { p.* = 0; return 1; } pub fn g(x: *u32) void { const q = x; q.* += f(x); }", 0);
    try one_rule.expectFindings(check, "const S = struct { n: u32, fn f(s: *S) u32 { s.n = 0; return 1; } }; pub fn g(s: *S) void { s.n += s.f(); }", 0);
    try one_rule.expectFindings(check, "fn f(at: *usize) usize { at.* += 1; return 1; } pub fn g(at: *usize) void { at.* = at.* + f(at); }", 0);
    // An address held in a field of an argument: excluded, an aggregate's fields are not searched.
    try one_rule.expectFindings(check, "const W = struct { p: *u32 }; fn fw(w: W) u32 { w.p.* = 0; return 1; } pub fn g() u32 { var x: u32 = 1; x += fw(.{ .p = &x }); return x; }", 0);
    // An index that runs code is not read.
    try one_rule.expectFindings(check, "fn i() usize { return 0; } fn f(s: []u32) u32 { _ = s; return 1; } pub fn g(s: []u32) void { s[i()] += f(s); }", 0);
}

test "lost update: a call whose parameter points at a constant writes nothing there" {
    try one_rule.expectFindings(check, "fn sum(s: []const u8) u8 { return s[0]; } pub fn g(b: []u8) void { b[0] ^= sum(b); }", 0);
    try one_rule.expectFindings(check, "fn size(x: *const u32) u32 { return x.*; } pub fn g() u32 { var x: u32 = 1; x += size(&x); return x; }", 0);
    try one_rule.expectFindings(check, "const S = struct { n: u32, fn of(k: u32, s: *const S) u32 { return s.n + k; } }; pub fn g(s: *S) void { s.n += S.of(1, s); }", 0);
    try one_rule.expectFindings(check, "fn size(x: ?*const u32) u32 { return x.?.*; } pub fn g() u32 { var x: u32 = 1; x += size(&x); return x; }", 0);
    // The other parameter is the constant one.
    try one_rule.expectFindings(check, "fn f(a: *const u32, x: *u32) u32 { x.* = a.*; return 1; } pub fn g(a: *const u32) u32 { var x: u32 = 1; x += f(a, &x); return x; }", 1);
    try one_rule.expectFindings(check, "pub fn g(f: *const fn (*u32) u32) u32 { var x: u32 = 1; x += f(&x); return x; }", 1);
}
