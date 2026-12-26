//! Hygiene: a local array so large that one call's frame may not fit the stack it runs on, a
//! thread's above all: a `var` in a function body whose written type is `[N]T`, with `N` an
//! integer literal or literal arithmetic and `T` a primitive whose size its spelling states
//! (`u8`, `i32`, `f64`, `bool`), of more than the configured bytes (`max_stack_array`, 64 KiB by default). Zig compiles a 64 MiB local array and
//! the program aborts when it runs. A `const` local holding a value known as it compiles is not in
//! the frame, so only `var` is read, and nothing inside `comptime` or in a function returning
//! `type` or one the program calls only as it compiles (`const table = build();`). A length or element whose size is not written leaves the site unread.
const std = @import("std");
const Ast = std.zig.Ast;
const CompileTimeCalls = @import("CompileTimeCalls.zig");
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const Written = @import("Written.zig");

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const most = c.config.max_stack_array;
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    for (tree.nodes.items(.tag), 0..) |tag, i| {
        switch (tag) {
            .simple_var_decl, .local_var_decl, .aligned_var_decl => {},
            else => continue,
        }
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const declared = tree.fullVarDecl(node) orelse continue;
        if (tree.tokenTag(declared.ast.mut_token) != .keyword_var or declared.comptime_token != null) continue;
        const written = declared.ast.type_node.unwrap() orelse continue;
        const bytes = arrayBytes(tree, written) orelse continue;
        if (bytes <= most) continue;
        if (!inRuntimeFunction(tree, model, node) or try CompileTimeCalls.holds(c, node)) continue;
        try c.at(rule, declared.ast.mut_token + 1, try c.allocator.print("a local array of {d} bytes, above the {d} a frame is allowed here: a thread's stack may not hold it; allocate it, or keep it in a container", .{ bytes, most }));
    }
}

/// The bytes `[N]T` takes, `N` a literal integer and `T` a primitive of written size, nested
/// arrays multiplied; null for any other type.
fn arrayBytes(tree: *const Ast, node: Ast.Node.Index) ?u64 {
    const at = Written.ungrouped(tree, node);
    switch (tree.nodeTag(at)) {
        .array_type => {
            const length, const element = tree.nodeData(at).node_and_node;
            const n = Written.literalInteger(tree, length) orelse return null;
            const each = arrayBytes(tree, element) orelse return null;
            return std.math.mul(u64, std.math.cast(u64, n) orelse return null, each) catch null;
        },
        else => {},
    }
    return switch (Written.primitive(tree, at) orelse return null) {
        .sized => |sized| (@as(u64, sized.bits) + 7) / 8,
        .boolean => 1,
        .float => {
            const name = tree.tokenSlice(tree.nodeMainToken(at));
            for ([_]struct { []const u8, u64 }{ .{ "f16", 2 }, .{ "f32", 4 }, .{ "f64", 8 }, .{ "f128", 16 } }) |known| {
                if (std.mem.eql(u8, name, known[0])) return known[1];
            }
            return null;
        },
        .integer => null,
    };
}

/// Whether `node` is in a function body that runs: not inside a `comptime` block or expression,
/// and not in a function whose written return type is `type`.
fn inRuntimeFunction(tree: *const Ast, model: *const @import("Model.zig"), node: Ast.Node.Index) bool {
    var at = node;
    while (model.parentOf(at)) |parent| : (at = parent) {
        // A container's own `var` (a struct declared in a function) is static, not the frame's.
        var members: [2]Ast.Node.Index = undefined;
        if (tree.fullContainerDecl(&members, parent) != null) return false;
        switch (tree.nodeTag(parent)) {
            .@"comptime" => return false,
            .fn_decl => return !Written.returnsType(tree, parent),
            else => {},
        }
    }
    return false;
}

const one_rule = @import("one_rule_test.zig");

test "large stack array: a local var over the limit reported; a const, a small one, a container's, a type function's not" {
    try one_rule.expectFindings(check, "pub fn f() u8 { var buf: [1 << 20]u8 = undefined; buf[0] = 1; return buf[0]; }", 1);
    try one_rule.expectFindings(check, "pub fn f() u32 { var buf: [256][256]u32 = undefined; buf[0][0] = 1; return buf[0][0]; }", 1);
    try one_rule.expectFindings(check, "pub fn f() u8 { var buf: [4096]u8 = undefined; buf[0] = 1; return buf[0]; }", 0);
    try one_rule.expectFindings(check, "pub fn f() u8 { const buf: [1 << 20]u8 = @splat(0); return buf[0]; }", 0);
    try one_rule.expectFindings(check, "var buf: [1 << 20]u8 = undefined; pub fn f() u8 { return buf[0]; }", 0);
    try one_rule.expectFindings(check, "pub fn T() type { var n: [1 << 20]u8 = undefined; _ = &n; return u8; }", 0);
    try one_rule.expectFindings(check, "const N = 1 << 20; pub fn f() u8 { var buf: [N]u8 = undefined; buf[0] = 1; return buf[0]; }", 0);
}

test "large stack array: the limit is the configuration's" {
    var tight: @import("Rule.zig").Config = .none();
    tight.max_stack_array = 1024;
    try one_rule.expectFindingsWith(check, tight, "pub fn f() u8 { var buf: [4096]u8 = undefined; buf[0] = 1; return buf[0]; }", 1);
    var loose: @import("Rule.zig").Config = .none();
    loose.max_stack_array = 2 << 20;
    try one_rule.expectFindingsWith(check, loose, "pub fn f() u8 { var buf: [1 << 20]u8 = undefined; buf[0] = 1; return buf[0]; }", 0);
}

test "large stack array: a local of a function called only as the program compiles is in no stack" {
    const table = "fn table() [1 << 17]u8 { var t: [1 << 17]u8 = undefined; for (&t) |*b| b.* = 1; return t; } ";
    try one_rule.expectFindings(check, table ++ "const made = table(); pub fn f(i: usize) u8 { return made[i]; }", 0);
    try one_rule.expectFindings(check, table ++ "pub fn f(i: usize) u8 { const made = comptime table(); return made[i]; }", 0);
    try one_rule.expectFindings(check, table ++ "pub fn f(i: usize) u8 { return table()[i]; }", 1);
    // Called by nothing the run reads: it may be called as the program runs.
    try one_rule.expectFindings(check, "pub " ++ table, 1);
}
