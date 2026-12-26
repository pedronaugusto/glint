//! Hygiene: a loop counter narrower than the bound it counts to: `while (i < n) : (i += 1)` where
//! `i`'s declaration writes `uN`/`iN` whose largest value is below `n`'s (the sign takes a bit, so
//! a `u31` counts to any `i32`). Where `n` passes what `i` can hold, `i`
//! overflows before the loop ends: a safe build panics, a fast one loops on. Read: a `while` whose
//! condition is `i < n`, `i <= n`, `n > i` or `n >= i` with both names' types written, and whose
//! continue expression is `i += …` on the same name. A bound of `usize` or `isize` is at least 16
//! bits on every target Zig builds for, so a counter of fewer is narrower than it.
//! A bound and step the program states as it compiles (`const n: usize = 10;`) that the counter
//! holds through its last step is no overflow, and not reported. Nor is a loop that runs as the
//! program compiles (`inline while`, one under `comptime`, one in a function called only as it
//! compiles), where Zig refuses an overflow.
const std = @import("std");
const Ast = std.zig.Ast;
const CompileTimeCalls = @import("CompileTimeCalls.zig");
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const Written = @import("Written.zig");
const syntax = @import("syntax.zig");

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    for (0..tree.nodes.len) |i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const loop = tree.fullWhile(node) orelse continue;
        if (loop.inline_token != null) continue;
        const step = loop.ast.cont_expr.unwrap() orelse continue;
        const stepping = syntax.assignment(tree, step) orelse continue;
        if (stepping.operator != .add) continue;
        const stepped = stepping.target;
        const condition = Written.ungrouped(tree, loop.ast.cond_expr);
        const lhs, const rhs = switch (tree.nodeTag(condition)) {
            .less_than, .less_or_equal, .greater_than, .greater_or_equal => tree.nodeData(condition).node_and_node,
            else => continue,
        };
        const counter, const bound = switch (tree.nodeTag(condition)) {
            .less_than, .less_or_equal => .{ lhs, rhs },
            else => .{ rhs, lhs },
        };
        if (!Written.sameTokens(tree, counter, stepped)) continue;
        // The bits a value has beside its sign: none in `u0` or `i0`, which hold only 0.
        const bits = switch (Written.primitive(tree, Written.typeOf(tree, model, counter) orelse continue) orelse continue) {
            .sized => |sized| sized.bits -| @intFromBool(sized.signed),
            else => continue,
        };
        const narrower = switch (Written.primitive(tree, Written.typeOf(tree, model, bound) orelse continue) orelse continue) {
            .sized => |sized| bits < sized.bits -| @intFromBool(sized.signed),
            .integer => |integer| bits < @as(u16, 16) - @intFromBool(integer.signed),
            .float, .boolean => false,
        };
        if (!narrower or Written.atCompileTime(tree, model, node)) continue;
        // A bound the program states, which the counter holds through its last step: the
        // loop ends before the counter can overflow.
        if (Written.constantInteger(tree, model, bound)) |limit| if (Written.constantInteger(tree, model, tree.nodeData(step).node_and_node[1])) |by| {
            // Past 128 bits it holds the sum of any bound and step read here.
            if (bits > 128) continue;
            const max: u128 = if (bits == 128) std.math.maxInt(u128) else (@as(u128, 1) << @intCast(bits)) - 1;
            // The last value the condition lets through, and the step after it.
            const last = switch (tree.nodeTag(condition)) {
                .less_than, .greater_than => if (limit == 0) 0 else limit - 1,
                else => limit,
            };
            // A sum past 128 bits is past what a counter of as many holds.
            const reached: ?u128 = std.math.add(u128, last, by) catch null;
            if (reached) |value| if (value <= max) continue;
        };
        if (try CompileTimeCalls.holds(c, node)) continue;
        try c.at(rule, loop.ast.while_token, try c.allocator.print("the counter holds {d} bits beside a sign and its bound more: where the bound passes what the counter holds, it overflows before the loop ends", .{bits}));
    }
}

const one_rule = @import("one_rule_test.zig");

test "narrow counter: a u8 counter to a u16 or usize bound reported; as wide, or another step, not" {
    try one_rule.expectFindings(check, "pub fn f(n: u16) void { var i: u8 = 0; while (i < n) : (i += 1) {} }", 1);
    try one_rule.expectFindings(check, "pub fn f(n: usize) void { var i: u8 = 0; while (n > i) : (i += 1) {} }", 1);
    try one_rule.expectFindings(check, "pub fn f(n: u16) void { var i: u16 = 0; while (i < n) : (i += 1) {} }", 0);
    try one_rule.expectFindings(check, "pub fn f(n: usize) void { var i: u32 = 0; while (i < n) : (i += 1) {} }", 0);
    try one_rule.expectFindings(check, "pub fn f(n: u16) void { var i: u8 = 0; var j: u8 = 0; while (i < n) : (j += 1) { i += 1; } }", 0);
    // The largest i32 is the largest u31, and half the largest u32.
    try one_rule.expectFindings(check, "pub fn f(n: i32) void { var i: u31 = 0; while (i < n) : (i += 1) {} }", 0);
    try one_rule.expectFindings(check, "pub fn f(n: u32) void { var i: i32 = 0; while (i < n) : (i += 1) {} }", 1);
    try one_rule.expectFindings(check, "pub fn f(n: isize) void { var i: u15 = 0; while (i < n) : (i += 1) {} }", 0);
    // A constant bound the counter holds through its last step, and one it does not.
    try one_rule.expectFindings(check, "const n: usize = 10; pub fn f() void { var i: u8 = 0; while (i < n) : (i += 1) {} }", 0);
    try one_rule.expectFindings(check, "const n: usize = 255; pub fn f() void { var i: u8 = 0; while (i <= n) : (i += 1) {} }", 1);
    try one_rule.expectFindings(check, "const n: usize = 255; pub fn f() void { var i: u8 = 0; while (i < n) : (i += 1) {} }", 0);
}

test "narrow counter: a loop that runs as the program compiles is not reported" {
    try one_rule.expectFindings(check, "pub fn f(comptime n: usize) u32 { comptime var total: u32 = 0; comptime var i: u8 = 0; inline while (i < n) : (i += 1) total += i; return total; }", 0);
    try one_rule.expectFindings(check, "pub fn f(comptime n: usize) u32 { return comptime blk: { var total: u32 = 0; var i: u8 = 0; while (i < n) : (i += 1) total += i; break :blk total; }; }", 0);
    try one_rule.expectFindings(check, "pub fn G(comptime n: usize) type { var i: u8 = 0; while (i < n) : (i += 1) {} return [i]u8; }", 0);
    try one_rule.expectFindings(check, "pub fn f(comptime n: usize) void { var i: u8 = 0; while (i < n) : (i += 1) {} }", 1);
    try one_rule.expectFindings(check, "test { var n: usize = 9; n += 1; var i: u8 = 0; while (i < n) : (i += 1) {} }", 1);
}

test "narrow counter: a counter of any width Zig has is read, against a constant bound" {
    // The most a u128 holds.
    const most = "(1 << 64) * 18446744073709551615 + 18446744073709551615";
    try one_rule.expectFindings(check, "const n: u256 = 10; pub fn f() void { var i: u128 = 0; while (i < n) : (i += 1) {} }", 0);
    try one_rule.expectFindings(check, "const n: u256 = 10; pub fn f() void { var i: i129 = 0; while (i < n) : (i += 1) {} }", 0);
    try one_rule.expectFindings(check, "const n: u256 = " ++ most ++ "; pub fn f() void { var i: u128 = 0; while (i <= n) : (i += 1) {} }", 1);
    try one_rule.expectFindings(check, "const n: u256 = " ++ most ++ "; pub fn f() void { var i: u200 = 0; while (i <= n) : (i += 1) {} }", 0);
    try one_rule.expectFindings(check, "const n: u8 = 1; pub fn f() void { var i: i0 = 0; while (i < n) : (i += 1) {} }", 1);
    try one_rule.expectFindings(check, "const n: u8 = 1; pub fn f() void { var i: u0 = 0; while (i < n) : (i += 1) {} }", 1);
}

test "narrow counter: a loop in a function called only as the program compiles is not reported" {
    const total = "fn total(n: usize) u32 { var sum: u32 = 0; var i: u8 = 0; while (i < n) : (i += 1) sum += i; return sum; } ";
    try one_rule.expectFindings(check, total ++ "pub const ten = total(10);", 0);
    try one_rule.expectFindings(check, total ++ "pub fn f(n: usize) u32 { return total(n); }", 1);
}
