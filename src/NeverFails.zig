//! Hygiene: a private function whose inferred error set (`!T`) is empty, so each `try` and `catch`
//! of a call of it handles nothing, and a reader looks for an error that never comes.
//! Read from the source, which says it for every system and option at once, as the code of one
//! build does not: the function's text holds no `try`, and each `return` of its own gives nothing
//! or a value whose form can be no error (`settled`): a literal, a comparison, arithmetic, a
//! pointer or a slice, a name declared with a type that is no error union, or a call of a function
//! written to return such a type. A `return` of anything else leaves the function unread.
//! Each use of the name in the file must be a call that resolves to the function, and one must be
//! there: one handed on as a value (`&run`, a table's field) may owe its `!` to the type it is
//! handed to, and one whose name another member or function of the file has may owe it to code
//! that calls either. Not read: a `pub` or exported function, whose callers are not all in the
//! file, and a file that names a declaration by a string computed (`@field(T, name)`).
//! No fix: the callers' `try` and `catch` go with the `!`.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Model = @import("Model.zig");
const Rule = @import("Rule.zig").Rule;
const Written = @import("Written.zig");
const syntax = @import("syntax.zig");

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    for (model.declarations, 0..) |declaration, i| {
        if (declaration.kind != .function or declaration.public or declaration.exported) continue;
        const whole = model.parentOf(declaration.node) orelse continue;
        if (tree.nodeTag(whole) != .fn_decl) continue;
        var buffer: [1]Ast.Node.Index = undefined;
        const proto = tree.fullFnProto(&buffer, declaration.node) orelse continue;
        const result = proto.ast.return_type.unwrap() orelse continue;
        if (!Model.inferredErrors(tree, result)) continue;
        if (!try neverFails(c, whole)) continue;
        if (!try onlyCalled(c, rule, @fromBackingInt(@intCast(i)))) continue;
        try c.at(rule, tree.firstToken(result) - 1, try c.allocator.print("`{s}` never returns an error: without the `!`, its callers need no `try` or `catch`", .{declaration.name}));
    }
}

/// Whether no error leaves the function `whole` (its `fn_decl`) in any build. A `try` anywhere in
/// its text ends the reading, one of a function declared inside it too.
fn neverFails(c: *Context, whole: Ast.Node.Index) Context.Error!bool {
    const tree = &c.project.at(c.file).file.tree;
    const body = tree.nodeData(whole).node_and_node[1];
    for (tree.firstToken(body)..tree.lastToken(body)) |token| if (tree.tokenTag(@intCast(token)) == .keyword_try) return false;
    for (c.project.at(c.file).model.returnsOf(whole)) |each| {
        const value = tree.nodeData(each.node).opt_node.unwrap() orelse continue;
        if (!try settled(c, value)) return false;
    }
    return true;
}

/// Whether the value of `node` is no error and no error union in any build, by its form alone.
fn settled(c: *Context, node: Ast.Node.Index) Context.Error!bool {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    const at = syntax.ungrouped(tree, node);
    var literal: [2]Ast.Node.Index = undefined;
    if (tree.fullStructInit(&literal, at) != null or tree.fullArrayInit(&literal, at) != null) return true;
    if (tree.fullIf(at)) |choice| {
        const otherwise = choice.ast.else_expr.unwrap() orelse return false;
        return try settled(c, choice.ast.then_expr) and try settled(c, otherwise);
    }
    if (tree.fullSwitch(at)) |choice| {
        for (choice.ast.cases) |case| if (!try settled(c, tree.fullSwitchCase(case).?.ast.target_expr)) return false; // unreachable: a switch's cases are prongs
        return true;
    }
    switch (tree.nodeTag(at)) {
        .number_literal, .char_literal, .string_literal, .multiline_string_literal, .unreachable_literal => return true,
        .equal_equal, .bang_equal, .less_than, .greater_than, .less_or_equal, .greater_or_equal, .bool_and, .bool_or, .bool_not => return true,
        .add, .sub, .mul, .div, .mod, .add_wrap, .sub_wrap, .mul_wrap, .add_sat, .sub_sat, .mul_sat, .negation, .negation_wrap => return true,
        .shl, .shl_sat, .shr, .bit_and, .bit_or, .bit_xor, .bit_not, .array_cat => return true,
        .address_of, .slice, .slice_open, .slice_sentinel => return true,
        .identifier => {
            const name = tree.tokenSlice(tree.nodeMainToken(at));
            for ([_][]const u8{ "true", "false", "null", "undefined" }) |each| if (std.mem.eql(u8, name, each)) return true;
            return Written.neverError(tree, Written.typeOf(tree, model, at) orelse return false);
        },
        .call, .call_comma, .call_one, .call_one_comma => return answersNoError(c, at),
        else => return if (syntax.builtinName(tree, at)) |name| plain.has(name) else false,
    }
}

/// The builtins whose value is a number, and those that give none.
const plain: std.StaticStringMap(void) = .initComptime(.{ .{"@intCast"}, .{"@truncate"}, .{"@floatCast"}, .{"@floatFromInt"}, .{"@intFromFloat"}, .{"@intFromBool"}, .{"@backingInt"}, .{"@min"}, .{"@max"}, .{"@popCount"}, .{"@clz"}, .{"@ctz"}, .{"@panic"}, .{"@compileError"} });

/// Whether the call at `node` is of one function, written to return a type that is no error union.
fn answersNoError(c: *Context, node: Ast.Node.Index) Context.Error!bool {
    const call = (try c.callAt(c.file, node)) orelse return false;
    const function = switch (call.callee) {
        .function => |function| function,
        .choice, .any => return false,
    };
    const source = c.project.at(function.file);
    const tree = &source.file.tree;
    var buffer: [1]Ast.Node.Index = undefined;
    const proto = tree.fullFnProto(&buffer, source.model.declarations[@backingInt(function.index)].node) orelse return false;
    const result = proto.ast.return_type.unwrap() orelse return false;
    return !Model.inferredErrors(tree, result) and Written.neverError(tree, result);
}

/// Whether the file uses the name of `declaration` in calls of that function alone, once at least.
fn onlyCalled(c: *Context, rule: Rule, declaration: Model.Declaration.Id) Context.Error!bool {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    const wanted = model.declarations[@backingInt(declaration)];
    for (0..tree.nodes.len) |n| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(n)); // safe: a tree's nodes are counted in u32
        if (syntax.isBuiltin(tree, node, "@field") or syntax.isBuiltin(tree, node, "@hasDecl")) {
            var buffer: [2]Ast.Node.Index = undefined;
            const args = syntax.builtinArgs(tree, node, &buffer);
            if (args.len != 2) return false;
            const name = (try syntax.stringText(c.allocator, tree, args[1])) orelse return false;
            if (std.mem.eql(u8, name, wanted.name)) return false;
        }
    }
    for (model.declarations, 0..) |other, i| {
        if (i == @backingInt(declaration) or !std.mem.eql(u8, other.name, wanted.name)) continue;
        if (other.kind == .function or other.kind == .field) return false;
    }
    // The callee's last token of each call that resolves to the function.
    var called: std.AutoHashMapUnmanaged(Ast.TokenIndex, void) = .empty;
    for (try c.callsIn(c.file)) |call| {
        const token = tree.lastToken(call.callee_expr);
        switch (call.callee) {
            .function => |function| if (function.file == c.file and function.index == declaration) try called.put(c.allocator, token, {}),
            .choice => {},
            .any => |why| if (std.mem.eql(u8, try Model.identifier(c.allocator, tree.tokenSlice(token)), wanted.name)) {
                try c.undecidedAt(rule, token, why);
                return false;
            },
        }
    }
    var others: std.AutoHashMapUnmanaged(Ast.TokenIndex, void) = .empty;
    for (model.references) |reference| {
        const to = reference.declaration orelse continue;
        if (to != declaration) try others.put(c.allocator, reference.token, {});
    }
    for (model.declarations) |each| try others.put(c.allocator, each.token, {});
    var used = false;
    for (0..tree.tokens.len) |t| {
        const token: Ast.TokenIndex = @intCast(t); // safe: a tree's tokens are counted in u32
        if (tree.tokenTag(token) != .identifier or others.contains(token)) continue;
        if (!std.mem.eql(u8, try Model.identifier(c.allocator, tree.tokenSlice(token)), wanted.name)) continue;
        if (!called.contains(token)) return false;
        used = true;
    }
    return used;
}

const one_rule = @import("one_rule_test.zig");

test "never fails: a private function that gives no error in any build, called and nothing else" {
    try one_rule.expectFindings(check, "fn g() !void {} pub fn f() void { g() catch {}; }", 1);
    try one_rule.expectFindings(check, "fn g(n: u8) !u8 { if (n == 0) return 1; return n; } pub fn f() !u8 { return try g(2); }", 1);
    try one_rule.expectFindings(check, "fn g(n: u8) !bool { return if (n == 0) n < 1 else switch (n) { 1 => true, else => !false }; } pub fn f() !bool { return try g(2); }", 1);
    try one_rule.expectFindings(check, "fn h() []const u8 { return \"a\"; } fn g() ![]const u8 { return h(); } pub fn f() ![]const u8 { return try g(); }", 1);
    try one_rule.expectFindings(check, "const S = struct { n: u8, fn g(s: S) !u8 { return s.n + 1; } }; pub fn f() !u8 { return try S.g(.{ .n = 1 }); }", 1);
    try one_rule.expectFindings(check, "fn g() !struct { u8 } { return .{1}; } pub fn f() !void { _ = try g(); }", 1);
}

test "never fails: a method called through a value is read by the value's type, so no run without compiled roots decides it" {
    try one_rule.expectNotReached(check, "const S = struct { n: u8, fn g(s: S) !u8 { return s.n + 1; } }; pub fn f() !u8 { const s: S = .{ .n = 1 }; return try s.g(); }", 1);
}

test "never fails: an error by any way, or a value that may be one, is no finding" {
    try one_rule.expectFindings(check, "fn g(n: u8) !void { if (n == 0) return error.Zero; } pub fn f() !void { try g(1); }", 0);
    try one_rule.expectFindings(check, "fn h() !void { return error.No; } fn g() !void { try h(); } pub fn f() !void { try g(); }", 0);
    try one_rule.expectFindings(check, "fn h() !void { return error.No; } fn g() !void { return h(); } pub fn f() !void { try g(); }", 0);
    try one_rule.expectFindings(check, "fn h() !void { return error.No; } fn g() !void { h() catch |err| return err; } pub fn f() !void { try g(); }", 0);
    try one_rule.expectFindings(check, "const No = error{No}; fn g(e: No) !void { return e; } pub fn f() !void { try g(error.No); }", 0);
    try one_rule.expectFindings(check, "fn g(n: u8) !u8 { return switch (n) { 0 => error.Zero, else => n }; } pub fn f() !u8 { return try g(1); }", 0);
    try one_rule.expectFindings(check, "const S = struct { n: u8, const first: error{No}!S = error.No; }; fn g() !S { return .first; } pub fn f() !void { _ = try g(); }", 0);
    try one_rule.expectFindings(check, "const S = struct { n: u8, fn init() !S { return error.No; } }; fn g() !S { return .init(); } pub fn f() !void { _ = try g(); }", 0);
    try one_rule.expectFindings(check, "fn g(a: ?u8, b: error{No}!u8) !u8 { return a orelse b; } pub fn f() !u8 { return try g(null, 1); }", 0);
}

test "never fails: a written set, a function others can call, and one that is a value are no finding" {
    try one_rule.expectFindings(check, "fn g() error{No}!void {} pub fn f() void { g() catch {}; }", 0);
    try one_rule.expectFindings(check, "pub fn g() !void {} pub fn f() void { g() catch {}; }", 0);
    try one_rule.expectFindings(check, "fn g() !void {}", 0);
    try one_rule.expectFindings(check, "fn g() !void {} pub const run: *const fn () anyerror!void = &g; pub fn f() void { g() catch {}; }", 0);
    try one_rule.expectFindings(check, "fn g() !void {} pub fn f() void { each(g); g() catch {}; } fn each(comptime run: anytype) void { run() catch {}; }", 0);
    try one_rule.expectFindings(check, "const A = struct { fn step(_: A) !void {} }; const B = struct { fn step(_: B) !void { return error.No; } }; fn all(x: anytype) void { x.step() catch {}; } pub fn f() void { all(A{}); all(B{}); }", 0);
    try one_rule.expectFindings(check, "const A = struct { fn step(_: A) !void {} }; fn all(x: anytype) void { x.step() catch {}; } pub fn f() void { all(A{}); }", 0);
    try one_rule.expectFindings(check, "const A = struct { fn g() !void {} }; pub fn f() void { @field(A, \"g\")() catch {}; A.g() catch {}; }", 0);
}
