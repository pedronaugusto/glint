//! Hygiene, opt-in: an `if` or `else` body written `{}` with nothing between its braces, not even
//! a comment: what it protects against is a branch whose body was forgotten. A comment inside is
//! the author's stated reason (as Z026 reads a written one). Loops are not read (a spin or a drain
//! loop is legitimate), nor `switch` prongs (an empty prong is how Zig says "nothing here").
//! Nor is an `if` whose value is used (`return if (done) {} else error.Late`, a field that is
//! `void` on some systems): there `{}` is the value `void` has, and nothing was forgotten.
//! Comments are not tokens, so the bytes between the braces are read.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Model = @import("Model.zig");
const Rule = @import("Rule.zig").Rule;

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    for (0..tree.nodes.len) |i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const branch = tree.fullIf(node) orelse continue;
        if (!isStatement(tree, model, node)) continue;
        try body(c, rule, tree, branch.ast.then_expr, "an empty if body with no comment: write what it is for, or remove the branch");
        if (branch.ast.else_expr.unwrap()) |otherwise| try body(c, rule, tree, otherwise, "an empty else body with no comment: write what it is for, or remove it");
    }
}

/// Whether nothing takes what `branch` gives: it stands in a block or is the body of a loop or a
/// `defer`, by itself or as a branch or a prong of what does.
fn isStatement(tree: *const Ast, model: *const Model, branch: Ast.Node.Index) bool {
    var at = branch;
    while (model.parentOf(at)) |parent| : (at = parent) switch (tree.nodeTag(parent)) {
        .block, .block_semicolon, .block_two, .block_two_semicolon, .@"defer", .@"errdefer" => return true,
        .if_simple, .@"if" => if (tree.fullIf(parent).?.ast.cond_expr == at) return false,
        .while_simple, .while_cont, .@"while" => {
            const loop = tree.fullWhile(parent).?;
            if (loop.ast.then_expr == at) return true;
            if (loop.ast.else_expr.unwrap() != at) return false;
        },
        .for_simple, .@"for" => {
            const loop = tree.fullFor(parent).?;
            if (loop.ast.then_expr == at) return true;
            if (loop.ast.else_expr.unwrap() != at) return false;
        },
        .switch_case_one, .switch_case_inline_one, .switch_case, .switch_case_inline => if (tree.fullSwitchCase(parent).?.ast.target_expr != at) return false,
        .@"switch", .switch_comma => if (tree.fullSwitch(parent).?.ast.condition == at) return false,
        .grouped_expression, .@"comptime", .@"nosuspend" => {},
        else => return false,
    };
    return false;
}

fn body(c: *Context, rule: Rule, tree: *const Ast, node: Ast.Node.Index, message: []const u8) Context.Error!void {
    var buffer: [2]Ast.Node.Index = undefined;
    const statements = tree.blockStatements(&buffer, node) orelse return;
    if (statements.len != 0) return;
    const open = tree.firstToken(node);
    const close = tree.lastToken(node);
    const between = tree.source[tree.tokenToSpan(open).end..tree.tokenStart(close)];
    if (std.mem.find(u8, between, "//") != null) return;
    try c.at(rule, open, message);
}

const one_rule = @import("one_rule_test.zig");

test "empty branch: an empty if or else body reported; one with a comment, a loop, a prong not" {
    try one_rule.expectFindings(check, "pub fn f(a: bool) void { if (a) {} }", 1);
    try one_rule.expectFindings(check, "fn g() void {} pub fn f(a: bool) void { if (a) g() else {} }", 1);
    try one_rule.expectFindings(check, "pub fn f(a: bool) void { if (a) {\n    // nothing to do when a holds\n} }", 0);
    try one_rule.expectFindings(check, "pub fn f(a: *bool) void { while (a.*) {} }", 0);
    try one_rule.expectFindings(check, "pub fn f(a: u8) void { switch (a) { 0 => {}, else => {} } }", 0);
}

test "empty branch: where the value of the if is used, `{}` is that value; under a loop, a prong or an else it is a body" {
    try one_rule.expectFindings(check, "pub fn f(a: bool) error{Late}!void { return if (a) {} else error.Late; }", 0);
    try one_rule.expectFindings(check, "pub fn f(a: bool) error{Late}!void { return if (a) error.Late else {}; }", 0);
    try one_rule.expectFindings(check, "const on = false; pub const S = struct { log: if (on) u8 else void = if (on) 0 else {} };", 0);
    try one_rule.expectFindings(check, "fn g(_: void) void {} pub fn f(comptime a: bool) void { g(if (a) {} else {}); }", 0);
    try one_rule.expectFindings(check, "pub fn f(a: u8) error{Late}!void { const r: error{Late}!void = switch (a) { 0 => if (a == 0) {} else error.Late, else => {} }; return r; }", 0);
    try one_rule.expectFindings(check, "fn g() error{Late}!void {} pub fn f(a: bool) error{Late}!void { g() catch |err| return if (a) {} else err; }", 0);
    try one_rule.expectFindings(check, "pub fn f(a: u8) void { switch (a) { 0 => if (a == 0) {}, else => {} } }", 1);
    try one_rule.expectFindings(check, "pub fn f(a: u8) void { for (0..a) |i| if (i == 3) {}; }", 1);
    try one_rule.expectFindings(check, "fn g() void {} pub fn f(a: u8) void { if (a == 0) g() else if (a == 1) {} else g(); }", 1);
    try one_rule.expectFindings(check, "pub fn f(a: bool) void { defer if (a) {}; }", 1);
}
