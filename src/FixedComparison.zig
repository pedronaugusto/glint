//! Hygiene: a comparison whose result is fixed by its operand's type: an unsigned value compared
//! with `0` by `<` (never true) or `>=` (always true), either side: `x < 0`, `0 > x`, `x >= 0`,
//! `0 <= x`. The `0` is one fixed at compile time (Typed.comptimeValue: written, or a `const`
//! written as one). The value is unsigned where the compilation types it an unsigned integer in
//! every build (a slice's or an array's `len` is a `usize`), or, where it gives no type, a name
//! whose declaration writes an unsigned integer type; one written by another name (`x: Word`) is
//! undecided there. In generic code a type the caller chooses
//! may be signed in an instance the run did not compile, so it is not read. Zig compiles both forms.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const Typed = @import("Typed.zig");
const Written = @import("Written.zig");

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    for (tree.nodes.items(.tag), 0..) |tag, i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const lhs, const rhs = switch (tag) {
            .less_than, .greater_than, .less_or_equal, .greater_or_equal => tree.nodeData(node).node_and_node,
            else => continue,
        };
        // The unsigned operand and whether the comparison is `value < 0` (else `value >= 0`).
        const right = try zero(c, rhs);
        const left = if (right == .no) try zero(c, lhs) else .no;
        const value: Ast.Node.Index, const never: bool = if (right != .no) switch (tag) {
            .less_than => .{ lhs, true },
            .greater_or_equal => .{ lhs, false },
            else => continue,
        } else if (left != .no) switch (tag) {
            .greater_than => .{ rhs, true },
            .less_or_equal => .{ rhs, false },
            else => continue,
        } else continue;
        if (right == .not_reached or left == .not_reached) {
            try c.undecidedAt(rule, tree.nodeMainToken(node), .not_reached);
            continue;
        }
        if (!try unsigned(c, rule, tree, tree.nodeMainToken(node), value)) continue;
        try c.at(rule, tree.nodeMainToken(node), if (never) "an unsigned value compared below 0: this is never true" else "an unsigned value compared at or above 0: this is always true");
    }
}

/// Whether `node` is the integer 0, fixed at compile time: `not_reached` where it is written as
/// one in code no compiled root holds, where nothing types what it is compared with.
fn zero(c: *Context, node: Ast.Node.Index) Context.Error!enum { no, yes, not_reached } {
    return switch (try c.comptimeValue(c.file, node)) {
        .value => |value| if (value == .integer and value.integer == 0) .yes else .no,
        .open => .no,
        .not_reached => |written| if (written) |value| if (value == .integer and value.integer == 0) .not_reached else .no else .no,
    };
}

/// Whether `node` is unsigned: by the compilation's type of it, an unsigned integer in every
/// build; where it gives none, a name declared `uN` / `usize` / an unsigned C integer. Where
/// neither says, the comparison at `site` is undecided.
fn unsigned(c: *Context, rule: Rule, tree: *const Ast, site: Ast.TokenIndex, node: Ast.Node.Index) Context.Error!bool {
    const at = Written.ungrouped(tree, node);
    const value = try c.resolveIn(c.file, at);
    if (value != .unknown) {
        var each: Typed.Join = .{};
        for (Typed.valueParts(&value)) |part| each.add(part, switch (Typed.integerType(part, 64)) {
            .int => |int| !int.signed and !int.either,
            .literal, .unknown => false,
        });
        return each.all() == true and !try chosen(c, tree, at);
    }
    const written = Written.typeOf(tree, &c.project.at(c.file).model, at);
    return switch ((if (written) |spelled| Written.primitive(tree, spelled) else null) orelse {
        try c.undecidedAt(rule, site, value.unknown);
        return false;
    }) {
        .sized => |sized| !sized.signed,
        .integer => |integer| !integer.signed,
        .float, .boolean => false,
    };
}

/// Whether a caller may choose the type of `node`: a function around it takes a `comptime` or
/// `anytype` parameter, and the instances the run compiled are not every caller's. A name whose
/// declaration writes a primitive type, and a member of a slice or an array (its `len`), are one
/// type in every instance.
fn chosen(c: *Context, tree: *const Ast, node: Ast.Node.Index) Context.Error!bool {
    const model = &c.project.at(c.file).model;
    if (Written.typeOf(tree, model, node)) |written| if (Written.primitive(tree, written) != null) return false;
    if (tree.nodeTag(node) == .field_access) {
        const holder = try c.resolveIn(c.file, tree.nodeData(node).node_and_token[0]);
        var each: Typed.Join = .{};
        for (Typed.valueParts(&holder)) |part| each.add(part, switch (part) {
            .array => true,
            .pointer => |pointer| pointer.size == .slice or pointer.child.* == .array,
            .unknown, .primitive, .container, .instance, .function, .optional, .error_union, .error_set, .alternatives => false,
        });
        if (each.all() == true) return false;
    }
    var at = node;
    while (model.parentOf(at)) |parent| : (at = parent) {
        if (tree.nodeTag(parent) != .fn_decl) continue;
        var buffer: [1]Ast.Node.Index = undefined;
        const proto = tree.fullFnProto(&buffer, parent) orelse continue;
        var it = proto.iterate(tree);
        while (it.next()) |param| {
            if (param.type_expr == null) return true;
            if (param.comptime_noalias) |token| if (tree.tokenTag(token) == .keyword_comptime) return true;
        }
    }
    return false;
}

const one_rule = @import("one_rule_test.zig");

test "fixed comparison: an unsigned name against 0 reported both ways and either side; a len the compilation types, signed, other fields, other bounds not" {
    try one_rule.expectFindings(check, "pub fn f(x: u32) bool { return x < 0; }", 1);
    try one_rule.expectFindings(check, "pub fn f(x: usize) bool { return x >= 0; }", 1);
    try one_rule.expectFindings(check, "pub fn f(x: u8) bool { return 0 > x or 0 <= x; }", 2);
    // A `len` is a `usize` only where the holder's type says so, which a plain run does not have.
    try one_rule.expectFindings(check, "pub fn f(s: []const u8) bool { return s.len < 0; }", 0);
    try one_rule.expectFindings(check, "pub fn f(a: [4]u8) bool { return a.len >= 0; }", 0);
    try one_rule.expectFindings(check, "pub fn f(x: i32) bool { return x < 0; }", 0);
    try one_rule.expectFindings(check, "pub fn f(x: u32) bool { return x > 0 and x <= 0; }", 0);
    try one_rule.expectFindings(check, "const S = struct { len: i32 }; pub fn f(s: S) bool { return s.len < 0; }", 0);
    try one_rule.expectFindings(check, "pub fn f(x: anytype) bool { return x < 0; }", 0);
}

test "fixed comparison: a name whose type another name writes is counted where nothing types it, a name of a written primitive decided" {
    try one_rule.expectNotReached(check, "const Word = u32; pub fn f(x: Word) bool { return x < 0; }", 1);
    try one_rule.expectNotReached(check, "const c = struct { const Word = i32; }; pub fn f(x: c.Word) bool { return 0 <= x; }", 1);
    try one_rule.expectNotReached(check, "pub fn f(x: i32) bool { return x < 0; }", 0);
    try one_rule.expectNotReached(check, "const Word = u32; pub fn f(x: Word) bool { return x < 1; }", 0);
}
