//! Hygiene: an operation whose two operands are written alike, so its result is fixed by the
//! operator, or a store that changes nothing.
//! - `a OP a` for OP in `and` `or` `-` `^` `|` `&`, the two sides written with the same tokens.
//! - `a OP a` for a comparison (`==` `!=` `<` `<=` `>` `>=`) where `a` is a name whose declaration
//!   writes an integer or `bool` type: a float's `x != x` is its NaN test, and an operand whose
//!   type is not written is not read.
//! - `x = x`, a place assigned itself.
//! - `a = b; b = a;` as consecutive statements: the swap written without a temporary, which
//!   leaves both holding `b`. Not where `b` names `a` (`x = parent[x]; parent[x] = x;`, `node =
//!   node.next; node.next = node;`): the first store moves the place the second writes.
//! An operand that may run code (a call, a dereference: `Written.mayRun`) or reads a member or an
//! element through a pointer to volatile memory (`regs.status = regs.status`, which acknowledges a
//! register's flags: `Written.steady`) is not read: two evaluations of it may differ. Only what is
//! certain is reported; a miss reports nothing.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const Written = @import("Written.zig");

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    for (tree.nodes.items(.tag), 0..) |tag, i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        switch (tag) {
            .bool_and, .bool_or, .sub, .bit_xor, .bit_or, .bit_and, .equal_equal, .bang_equal, .less_than, .less_or_equal, .greater_than, .greater_or_equal => {
                const lhs, const rhs = tree.nodeData(node).node_and_node;
                if (Written.mayRun(tree, lhs) or !Written.sameTokens(tree, lhs, rhs)) continue;
                switch (tag) {
                    .equal_equal, .bang_equal, .less_than, .less_or_equal, .greater_than, .greater_or_equal, .sub => {
                        // Not a float, by the type its declaration writes: `x != x` tests a float
                        // for NaN, and `x - x` of an infinity is NaN.
                        const written = Written.typeOf(tree, model, lhs) orelse continue;
                        switch (Written.primitive(tree, written) orelse continue) {
                            .sized, .integer, .boolean => {},
                            .float => continue,
                        }
                    },
                    else => {},
                }
                if (!try Written.steady(c, rule, tree.nodeMainToken(node), lhs)) continue;
                try c.at(rule, tree.nodeMainToken(node), try c.allocator.print("both operands of `{s}` are written alike: its result does not depend on them", .{tree.tokenSlice(tree.nodeMainToken(node))}));
            },
            .assign => {
                const target, const value = tree.nodeData(node).node_and_node;
                if (tree.nodeTag(target) == .identifier and std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(target)), "_")) continue;
                if (Written.mayRun(tree, target) or !Written.sameTokens(tree, target, value)) continue;
                if (!try Written.steady(c, rule, tree.nodeMainToken(node), target)) continue;
                try c.at(rule, tree.nodeMainToken(node), "a place assigned itself: the store changes nothing");
            },
            .block, .block_semicolon, .block_two, .block_two_semicolon => {
                var buffer: [2]Ast.Node.Index = undefined;
                const statements = tree.blockStatements(&buffer, node) orelse continue;
                if (statements.len < 2) continue;
                for (statements[0 .. statements.len - 1], statements[1..]) |first, second| {
                    if (tree.nodeTag(first) != .assign or tree.nodeTag(second) != .assign) continue;
                    const a, const b = tree.nodeData(first).node_and_node;
                    const b2, const a2 = tree.nodeData(second).node_and_node;
                    if (Written.mayRun(tree, a) or Written.mayRun(tree, b)) continue;
                    if (Written.sameTokens(tree, a, b)) continue; // `x = x` is reported above.
                    if (!Written.sameTokens(tree, a, a2) or !Written.sameTokens(tree, b, b2)) continue;
                    // `x = parent[x]; parent[x] = x;`: the first store moves the second place.
                    if (names(tree, b, a)) continue;
                    if (!try Written.steady(c, rule, tree.nodeMainToken(second), first)) continue;
                    try c.at(rule, tree.nodeMainToken(second), "the second half of a swap written without a temporary: both places now hold the same value");
                }
            },
            else => {},
        }
    }
}

/// Whether the place `place` is written, token for token, inside `node`.
fn names(tree: *const Ast, node: Ast.Node.Index, place: Ast.Node.Index) bool {
    const opens = tree.firstToken(node);
    const closes = tree.lastToken(node);
    for (0..tree.nodes.len) |i| {
        const part: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const at = tree.nodeMainToken(part);
        if (at < opens or at > closes or tree.nodeTag(part) != tree.nodeTag(place)) continue;
        if (Written.sameTokens(tree, part, place)) return true;
    }
    return false;
}

const one_rule = @import("one_rule_test.zig");

test "same operands: each form reported, a float compared with itself and an operand that runs code not" {
    try one_rule.expectFindings(check, "pub fn f(a: u32, b: bool) bool { return a == a or (b and b); }", 2);
    try one_rule.expectFindings(check, "pub fn f(a: u32) u32 { return (a ^ a) | (a & a); }", 2);
    try one_rule.expectFindings(check, "pub fn f(a: u32) u32 { return a - a; }", 1);
    try one_rule.expectFindings(check, "pub fn f(x: f64) bool { return x != x; }", 0);
    try one_rule.expectFindings(check, "pub fn f(x: f64) f64 { return x - x; }", 0);
    try one_rule.expectFindings(check, "fn g() u32 { return 1; } pub fn f() bool { return g() == g(); }", 0);
    try one_rule.expectFindings(check, "pub fn f(g: ?*const fn () bool) bool { return g.?() and g.?(); }", 0);
    try one_rule.expectFindings(check, "pub fn f(a: ?bool) bool { return a.? and a.?; }", 1);
    try one_rule.expectFindings(check, "pub fn f() bool { return asm volatile (\"rdrand\" : [r] \"=r\" (-> bool)) and asm volatile (\"rdrand\" : [r] \"=r\" (-> bool)); }", 0);
    try one_rule.expectFindings(check, "pub fn f(p: *u32) bool { return p.* == p.*; }", 0);
    // A comparison whose operand's type is not written is not read.
    try one_rule.expectFindings(check, "pub fn f(a: anytype) bool { return a == a; }", 0);
    try one_rule.expectFindings(check, "pub fn f(a: u32, b: u32) bool { return a == b; }", 0);
}

test "same operands: a self-assignment and a swap written without a temporary" {
    try one_rule.expectFindings(check, "pub fn f() void { var x: u32 = 1; x = x; _ = &x; }", 1);
    try one_rule.expectFindings(check, "pub fn f() void { var a: u32 = 1; var b: u32 = 2; a = b; b = a; _ = &a; _ = &b; }", 1);
    try one_rule.expectFindings(check, "pub fn f() void { var a: u32 = 1; var b: u32 = 2; const t = a; a = b; b = t; _ = &a; _ = &b; }", 0);
    try one_rule.expectFindings(check, "pub fn f(s: *[2]u32) void { s[0] = s[1]; s[1] = s[0]; }", 1);
}

test "same operands: a member or an element read through a pointer to volatile memory is not reported, through any other it is" {
    try one_rule.expectFindings(check, "const R = struct { s: u32 }; pub fn f(r: *volatile R) void { r.s = r.s; }", 0);
    try one_rule.expectFindings(check, "const R = struct { s: u32 }; pub fn f(r: *volatile R) u32 { return r.s | r.s; }", 0);
    try one_rule.expectFindings(check, "pub fn f(p: [*]volatile u32) void { p[0] = p[0]; p[1] = p[2]; p[2] = p[1]; }", 0);
    try one_rule.expectFindings(check, "const R = struct { s: u32 }; pub fn f(p: []const *volatile R) void { p[0].s = p[0].s; }", 0);
    // A pointer whose type is not written, and a field's, which only a compilation gives.
    try one_rule.expectFindings(check, "pub fn f(r: anytype) void { r.s = r.s; }", 0);
    try one_rule.expectFindings(check, "const R = struct { s: u32 }; const B = struct { r: *volatile R }; pub fn f(b: B) void { b.r.s = b.r.s; }", 0);
    try one_rule.expectFindings(check, "const R = struct { s: u32 }; pub fn f(r: *R) void { r.s = r.s; }", 1);
    try one_rule.expectFindings(check, "const R = struct { s: u32 }; pub fn f() void { var r: R = .{ .s = 1 }; r.s = r.s; }", 1);
    try one_rule.expectFindings(check, "const R = struct { s: u32 }; pub fn f(p: []const *R) void { p[0].s = p[0].s; }", 1);
}

test "same operands: a second place the first store moves is no swap" {
    // The root of a set made its own parent, a node linked to itself, an index followed and marked.
    try one_rule.expectFindings(check, "pub fn f(parent: []u32) u32 { var x: u32 = 3; x = parent[x]; parent[x] = x; return x; }", 0);
    try one_rule.expectFindings(check, "const N = struct { next: *N }; pub fn f(first: *N) *N { var n: *N = first; n = n.next; n.next = n; return n; }", 0);
    try one_rule.expectFindings(check, "const S = struct { i: u32, t: [4]u32 }; pub fn f(s: *S) void { s.i = s.t[s.i]; s.t[s.i] = s.i; }", 0);
    // The first place names the second, which the first store leaves where it is.
    try one_rule.expectFindings(check, "pub fn f(t: []u32) u32 { var i: u32 = 3; t[i] = i; i = t[i]; return i; }", 1);
}
