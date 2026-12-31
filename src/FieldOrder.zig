//! Hygiene, a style a project may choose: the fields of a struct or a union and the tags of an
//! enum by the alphabet, whatever their case. Fields on lines that follow one another, or on one
//! line, are a group and each group has its own order; a doc comment is its field's, and a blank
//! line or any other comment ends the group, so fields that belong together stay so.
//! Not read, as the order means something there: an `extern` or `packed` container, a tuple, an
//! enum with a tag type or a value written, and test code. An enum compared by `@backingInt` or
//! laid out by a table has an order too, and no writing says so: that is for its project to say.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const order = @import("order.zig");

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    if (tree.mode != .zig) return;
    for (0..tree.nodes.len) |i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i)); // safe: a tree's nodes are counted in u32
        var buffer: [2]Ast.Node.Index = undefined;
        const container = tree.fullContainerDecl(&buffer, node) orelse continue;
        if (container.layout_token != null or container.ast.arg != .none) continue;
        if (i != 0 and c.inTest(container.ast.main_token)) continue;
        if (meant(tree, container)) continue;
        try ordered(c, rule, tree, container.ast.members);
    }
}

/// Whether a member says that the order is no choice: a tuple's place, an enum's value.
fn meant(tree: *const Ast, container: Ast.full.ContainerDecl) bool {
    const of_enum = tree.tokenTag(container.ast.main_token) == .keyword_enum;
    for (container.ast.members) |member| {
        const field = tree.fullContainerField(member) orelse continue;
        if (!of_enum and field.ast.tuple_like) return true;
        if (of_enum and field.ast.value_expr != .none) return true;
    }
    return false;
}

fn ordered(c: *Context, rule: Rule, tree: *const Ast, members: []const Ast.Node.Index) Context.Error!void {
    var above: ?struct { name: []const u8, last: Ast.TokenIndex } = null;
    // One finding a group: the fields after a misplaced one are judged by their neighbours alone.
    var told = false;
    for (members) |member| {
        const field = tree.fullContainerField(member) orelse {
            above = null;
            continue;
        };
        const token = field.ast.main_token;
        const name = tree.tokenSlice(token);
        // `_` ends an enum's tags whatever they are.
        if (std.mem.eql(u8, name, "_")) continue;
        var last = tree.lastToken(member);
        if (last + 1 < tree.tokens.len and tree.tokenTag(last + 1) == .comma) last += 1;
        defer above = .{ .name = name, .last = last };
        const before = above orelse {
            told = false;
            continue;
        };
        if (!together(tree, before.last, field.firstToken())) {
            told = false;
            continue;
        }
        if (told or !order.sorted(name, before.name)) continue;
        told = true;
        try c.at(rule, token, try c.allocator.print("'{s}' belongs before '{s}': the names of a group are by the alphabet", .{ name, before.name }));
    }
}

/// Whether nothing but a line's end and the field's own doc comment stand between the two tokens.
fn together(tree: *const Ast, before: Ast.TokenIndex, after: Ast.TokenIndex) bool {
    var at = before;
    while (at < after) : (at += 1) {
        if (!order.adjacent(tree, at, at + 1)) return false;
        if (at + 1 != after and tree.tokenTag(at + 1) != .doc_comment) return false;
    }
    return true;
}

const one_rule = @import("one_rule_test.zig");

test "field order: a name before its neighbour's is reported, once a group; an order that means something, or another group, not" {
    try one_rule.expectFindings(check, "pub const S = struct { b: u8, a: u8 };", 1);
    try one_rule.expectFindings(check, "pub const S = struct { a: u8, B: u8, c: u8 };", 0);
    try one_rule.expectFindings(check, "pub const E = enum { read, open, close };", 1);
    try one_rule.expectFindings(check, "pub const U = union(enum) {\n    b: u8,\n    /// The first.\n    a: u8,\n};", 1);
    try one_rule.expectFindings(check, "b: u8,\na: u8,\n", 1);
    try one_rule.expectFindings(check, "pub const S = struct {\n    b: u8,\n\n    a: u8,\n};", 0);
    try one_rule.expectFindings(check, "pub const S = struct {\n    b: u8,\n    // the rest\n    a: u8,\n};", 0);
    try one_rule.expectFindings(check, "pub const S = struct {\n    b: u8,\n    const n = 1;\n    a: u8,\n};", 0);
    try one_rule.expectFindings(check, "pub const S = extern struct { b: u8, a: u8 };", 0);
    try one_rule.expectFindings(check, "pub const E = enum(u8) { b, a };", 0);
    try one_rule.expectFindings(check, "pub const E = enum { a, b, _ };", 0);
    try one_rule.expectFindings(check, "pub const T = struct { u16, u8 };", 0);
    try one_rule.expectFindings(check, "test { const S = struct { b: u8, a: u8 }; _ = S; }", 0);
}
