//! Hygiene: four spellings that say no more than a shorter one, each with the shorter as its fix.
//!
//! - Z062: `x catch |e| return e`, which is `try x`.
//! - Z063: `return try f()`, which is `return f()`.
//! - Z064: `x == true` of a bool, which is `x`, and `x == false`, `!x`.
//! - Z065: `@as(T, v)` where `v` has the type `T` as it stands: the value of a declaration written `: T`,
//!   what a function written to return `T` returns, or a name whose declaration writes the primitive `T`.
//!
//! A site is reported only where the program is certainly the same after the fix, and every site reported
//! has its fix: what the types or the syntax leave open is no finding, nor is one with a comment in what
//! the fix takes away.
const std = @import("std");
const Ast = std.zig.Ast;
const Node = Ast.Node.Index;
const Context = @import("RuleContext.zig");
const Model = @import("Model.zig");
const Report = @import("Report.zig");
const Rule = @import("Rule.zig").Rule;
const Typed = @import("Typed.zig");
const Written = @import("Written.zig");
const binding = @import("binding.zig");
const syntax = @import("syntax.zig");

/// Z062. The handler is only `return` of the error it caught, in a test or in a function written to return
/// an error union, where `try` returns the same error by the same `errdefer`s. What is tried is a call, a
/// name or another operand `try` binds to as a whole.
pub fn caughtReturned(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    for (tree.nodes.items(.tag), 0..) |tag, i| {
        if (tag != .@"catch") continue;
        const node: Node = @fromBackingInt(@intCast(i));
        const operand, const handler = tree.nodeData(node).node_and_node;
        const bar = tree.nodeMainToken(node) + 1;
        if (tree.tokenTag(bar) != .pipe or tree.nodeTag(handler) != .@"return" or !bindsWhole(tree, operand)) continue;
        const returned = tree.nodeData(handler).opt_node.unwrap() orelse continue;
        if (tree.nodeTag(returned) != .identifier or !std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(returned)), tree.tokenSlice(bar + 1))) continue;
        if (!returnsError(tree, &c.project.at(c.file).model, node)) continue;
        try replace(c, rule, node, operand, "try ", "`catch |e| return e` is what `try` says: write `try`");
    }
}

/// Z063. The call's function and the one that returns it are each written to return an error union of one
/// payload, a type written with primitives alone: `return` then gives the same value, or the same error by
/// the same `errdefer`s. Another payload may be one that only the value coerces from.
pub fn returnedTry(c: *Context, rule: Rule) Context.Error!void {
    const source = c.project.at(c.file);
    const tree = &source.file.tree;
    for (tree.nodes.items(.tag), 0..) |tag, i| {
        if (tag != .@"return") continue;
        const node: Node = @fromBackingInt(@intCast(i));
        const tried = tree.nodeData(node).opt_node.unwrap() orelse continue;
        if (tree.nodeTag(tried) != .@"try") continue;
        const own = holderOf(tree, &source.model, node) orelse continue;
        const mine = try plainPayload(c, tree, own) orelse continue;
        const operand = tree.nodeData(tried).node;
        const call = try c.callAt(c.file, operand) orelse continue;
        const callee = switch (call.callee) {
            .function => |decl| decl,
            .choice => continue,
            .any => |why| {
                try c.undecidedAt(rule, tree.nodeMainToken(tried), why);
                continue;
            },
        };
        const called = c.project.at(callee.file);
        const declared = called.model.declarations[@backingInt(callee.index)].node;
        // A call of the function itself is in the set its result infers.
        if (callee.file == c.file and called.model.parentOf(declared) == own) continue;
        const theirs = try plainPayload(c, &called.file.tree, declared) orelse continue;
        if (!std.mem.eql(u8, mine, theirs)) continue;
        try replace(c, rule, tried, operand, "", "`return try` of a call with this function's own result: `return` gives its error and its value alike");
    }
}

/// Z064. The other side is a bool by its form (a comparison, `and`, `or`, `!`), by its declaration or its
/// function's result, or by the compiled type of every build where no caller's type decides it; an
/// optional bool is not one. `expect(x == true)` is left to Z040.
pub fn comparedWithBool(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    for (tree.nodes.items(.tag), 0..) |tag, i| {
        if (tag != .equal_equal and tag != .bang_equal) continue;
        const node: Node = @fromBackingInt(@intCast(i));
        const lhs, const rhs = tree.nodeData(node).node_and_node;
        const left = boolLiteral(tree, lhs);
        const right = boolLiteral(tree, rhs);
        if ((left == null) == (right == null)) continue;
        const operand = if (left == null) lhs else rhs;
        const same = (left orelse right.?) == (tag == .equal_equal); // unreachable: one side is a literal
        const prefixed = tree.nodeTag(operand) == .bool_not or tree.nodeTag(operand) == .@"try";
        if (!bindsWhole(tree, operand) and !(same and prefixed)) continue;
        if (model.parentOf(node)) |parent| {
            var buffer: [1]Node = undefined;
            if (tree.fullCall(&buffer, parent)) |call| if (std.mem.eql(u8, tree.tokenSlice(tree.lastToken(call.ast.fn_expr)), "expect")) continue;
        }
        switch (try isBool(c, tree, model, operand)) {
            .yes => try replace(c, rule, node, operand, if (same) "" else "!", if (same) "a bool compared with the value it has where it holds: write the bool alone" else "a bool compared with the value it has where it does not hold: write `!` before the bool"),
            .no => {},
            .unknown => |why| try c.undecidedAt(rule, tree.nodeMainToken(node), why),
        }
    }
}

/// Z065. Both types are written with the same names, which one scope reads alike as nothing shadows in Zig;
/// one that a call or a container in it makes anew is left.
pub fn castToItsType(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    for (0..tree.nodes.len) |i| {
        const node: Node = @fromBackingInt(@intCast(i));
        if (!syntax.isBuiltin(tree, node, "@as")) continue;
        var buffer: [2]Node = undefined;
        const args = syntax.builtinArgs(tree, node, &buffer);
        if (args.len != 2 or !named(tree, args[0])) continue;
        const parent = model.parentOf(node) orelse continue;
        // A line of a multiline string ends with its line, which what follows it would join.
        if (syntax.lineClose(tree.tokenTag(tree.lastToken(args[1]))).len != 0) continue;
        const why = if (declaredSo(tree, parent, node, args[0]))
            "`@as` of the type the declaration is written with: the value is given that type as it stands"
        else if (returnedSo(tree, model, parent, args[0]))
            "`@as` of the type the function is written to return: the value is given that type as it stands"
        else if (nameHas(tree, model, parent, node, args[0], args[1]))
            "`@as` of the type the name is declared with"
        else
            continue;
        try replace(c, rule, node, args[1], "", why);
    }
}

/// Reports `node`, whose fix puts `before` and then `kept`, which is in it, in its place.
fn replace(c: *Context, rule: Rule, node: Node, kept: Node, before: []const u8, message: []const u8) Context.Error!void {
    const file = c.project.at(c.file).file;
    const tree = &file.tree;
    const start, const end = .{ tree.tokenStart(tree.firstToken(node)), endOf(tree, node) };
    const from, const to = .{ tree.tokenStart(tree.firstToken(kept)), endOf(tree, kept) };
    for (file.comments) |comment| if ((comment.start >= start and comment.start < from) or (comment.start >= to and comment.start < end)) return;
    var edits: std.ArrayList(Report.Edit) = .empty;
    if (start != from or before.len != 0) try edits.append(c.allocator, .{ .start = start, .end = from, .text = before });
    if (to != end) try edits.append(c.allocator, .{ .start = to, .end = end, .text = "" });
    try c.fixedAt(rule, tree.nodeMainToken(node), message, edits.items);
}

fn endOf(tree: *const Ast, node: Node) u32 {
    return tree.tokenToSpan(tree.lastToken(node)).end;
}

/// Whether a prefix (`try`, `!`) written before `node` holds for all of it.
fn bindsWhole(tree: *const Ast, node: Node) bool {
    var buffer: [1]Node = undefined;
    if (tree.fullCall(&buffer, node) != null or syntax.builtinName(tree, node) != null) return true;
    return switch (tree.nodeTag(node)) {
        .identifier, .field_access, .array_access, .deref, .unwrap_optional, .grouped_expression => true,
        else => false,
    };
}

/// The function or the test whose code `node` is in; null for a container's.
fn holderOf(tree: *const Ast, model: *const Model, node: Node) ?Node {
    var at = model.parentOf(node);
    while (at) |parent| : (at = model.parentOf(parent)) {
        if (tree.nodeTag(parent) == .fn_decl or tree.nodeTag(parent) == .test_decl) return parent;
        var buffer: [2]Node = undefined;
        if (tree.fullContainerDecl(&buffer, parent) != null) return null;
    }
    return null;
}

/// The result `function` is written with, and whether it is of an error union, whose payload it then is.
const Result = struct { type: Node, fails: bool };

fn resultOf(tree: *const Ast, function: Node) ?Result {
    var buffer: [1]Node = undefined;
    const proto = tree.fullFnProto(&buffer, function) orelse return null;
    const written = proto.ast.return_type.unwrap() orelse return null;
    if (tree.nodeTag(written) == .error_union) return .{ .type = tree.nodeData(written).node_and_node[1], .fails = true };
    return .{ .type = written, .fails = tree.tokenTag(tree.firstToken(written) - 1) == .bang };
}

/// Whether what holds `node` returns an error: a test, or a function written `!T` or `E!T`.
fn returnsError(tree: *const Ast, model: *const Model, node: Node) bool {
    const holder = holderOf(tree, model, node) orelse return false;
    if (tree.nodeTag(holder) == .test_decl) return true;
    return (resultOf(tree, holder) orelse return false).fails;
}

/// The payload of the error union `function` is written to return, as its tokens spell it, where they are
/// primitives' names and what makes pointers, slices, arrays and optionals of them; null for any other.
/// A test's is `void`.
fn plainPayload(c: *Context, tree: *const Ast, function: Node) error{OutOfMemory}!?[]const u8 {
    if (tree.nodeTag(function) == .test_decl) return "void";
    const result = resultOf(tree, function) orelse return null;
    if (!result.fails) return null;
    var text: std.ArrayList(u8) = .empty;
    var token = tree.firstToken(result.type);
    while (token <= tree.lastToken(result.type)) : (token += 1) {
        const spelled = tree.tokenSlice(token);
        switch (tree.tokenTag(token)) {
            .identifier => if (!std.zig.primitives.isPrimitive(spelled) or std.mem.eql(u8, spelled, "noreturn")) return null,
            .l_bracket, .r_bracket, .asterisk, .question_mark, .colon, .keyword_const, .number_literal => {},
            else => return null,
        }
        if (text.items.len != 0) try text.append(c.allocator, ' ');
        try text.appendSlice(c.allocator, spelled);
    }
    return text.items;
}

fn boolLiteral(tree: *const Ast, node: Node) ?bool {
    if (tree.nodeTag(node) != .identifier) return null;
    const spelled = tree.tokenSlice(tree.nodeMainToken(node));
    if (std.mem.eql(u8, spelled, "true")) return true;
    return if (std.mem.eql(u8, spelled, "false")) false else null;
}

/// Whether `operand` is a bool in every program that has this code.
fn isBool(c: *Context, tree: *const Ast, model: *const Model, operand: Node) Context.Error!binding.Is {
    const at = Written.ungrouped(tree, operand);
    switch (tree.nodeTag(at)) {
        .bool_not, .bool_and, .bool_or, .equal_equal, .bang_equal, .less_than, .greater_than, .less_or_equal, .greater_or_equal => return .yes,
        else => {},
    }
    if (Written.typeOf(tree, model, at)) |written| if (Written.primitive(tree, written)) |primitive| return if (primitive == .boolean) .yes else .no;
    if (try c.callAt(c.file, at)) |call| switch (call.callee) {
        .function => |decl| {
            const called = c.project.at(decl.file);
            const result = resultOf(&called.file.tree, called.model.declarations[@backingInt(decl.index)].node);
            if (result) |of| if (Written.primitive(&called.file.tree, of.type)) |primitive| return if (primitive == .boolean and !of.fails) .yes else .no;
        },
        .choice, .any => {},
    };
    // The compiled types are those of the callers in this program: another's may give an optional.
    if (generic(tree, model, at)) return .{ .unknown = .generic };
    const value = try c.resolveIn(c.file, at);
    for (Typed.valueParts(&value)) |part| switch (part) {
        .primitive => |name| if (!std.mem.eql(u8, name, "bool")) return .no,
        .unknown => |why| return .{ .unknown = why },
        else => return .no,
    };
    return .yes;
}

/// Whether a type a caller gives may decide one at `node`: a function around it takes a `comptime` or an
/// `anytype` parameter.
fn generic(tree: *const Ast, model: *const Model, node: Node) bool {
    var at = model.parentOf(node);
    while (at) |parent| : (at = model.parentOf(parent)) {
        if (tree.nodeTag(parent) != .fn_decl) continue;
        var buffer: [1]Node = undefined;
        const proto = tree.fullFnProto(&buffer, parent) orelse return true;
        var parameters = proto.iterate(tree);
        while (parameters.next()) |parameter| {
            if (parameter.anytype_ellipsis3 != null) return true;
            if (parameter.comptime_noalias) |token| if (tree.tokenTag(token) == .keyword_comptime) return true;
        }
    }
    return false;
}

/// Whether a type is written with names and what makes pointers, slices, arrays and optionals of them:
/// two such written alike in one scope are one type.
fn named(tree: *const Ast, written: Node) bool {
    var token = tree.firstToken(written);
    while (token <= tree.lastToken(written)) : (token += 1) switch (tree.tokenTag(token)) {
        .identifier, .period, .l_bracket, .r_bracket, .asterisk, .question_mark, .colon, .keyword_const, .number_literal => {},
        else => return false,
    };
    return true;
}

/// Whether `node` is the value of the declaration `parent`, which is written with the type `written`.
fn declaredSo(tree: *const Ast, parent: Node, node: Node, written: Node) bool {
    const declaration = tree.fullVarDecl(parent) orelse return false;
    if (declaration.ast.init_node.unwrap() != node) return false;
    return Written.sameTokens(tree, declaration.ast.type_node.unwrap() orelse return false, written);
}

/// Whether `parent` returns from a function written to return `written`. An error union's payload is
/// left: a value with no type of its own (`.{}`) may be given another there.
fn returnedSo(tree: *const Ast, model: *const Model, parent: Node, written: Node) bool {
    if (tree.nodeTag(parent) != .@"return") return false;
    const result = resultOf(tree, holderOf(tree, model, parent) orelse return false) orelse return false;
    return !result.fails and Written.sameTokens(tree, result.type, written);
}

/// Whether `value` is a name declared with the primitive `written`, where `parent` reads its value and no
/// more: an address, a capture or an argument could tell the name from a copy of it.
fn nameHas(tree: *const Ast, model: *const Model, parent: Node, node: Node, written: Node, value: Node) bool {
    if (Written.primitive(tree, written) == null) return false;
    const declared = Written.typeOf(tree, model, value) orelse return false;
    if (tree.nodeTag(value) != .identifier or !Written.sameTokens(tree, declared, written)) return false;
    return switch (tree.nodeTag(parent)) {
        .add, .sub, .mul, .div, .mod, .bit_and, .bit_or, .bit_xor, .equal_equal, .bang_equal, .less_than, .greater_than, .less_or_equal, .greater_or_equal, .@"return" => true,
        else => if (tree.fullVarDecl(parent)) |declaration| declaration.ast.init_node.unwrap() == node else false,
    };
}

const one_rule = @import("one_rule_test.zig");

/// Runs `check` over `source` and expects one finding whose edits write `texts`.
fn expectOne(comptime check: one_rule.Check, source: []const u8, texts: []const []const u8) !void {
    try one_rule.expectFixes(check, source, 1, texts);
}

test "redundant: catch that returns its error is try, where the function returns one" {
    try expectOne(caughtReturned, "fn f() !u8 { return 1; } fn g() !void { const x = f() catch |e| return e; _ = x; }", &.{ "try ", "" });
    try expectOne(caughtReturned, "fn f() !u8 { return 1; } test { _ = f() catch |err| return err; }", &.{ "try ", "" });
    for ([_][]const u8{
        // Another error, a value, a block that does more, or no payload.
        "fn f() !u8 { return 1; } fn g() !void { _ = f() catch |e| return h(e); } fn h(e: anyerror) anyerror { return e; }",
        "fn f() !u8 { return 1; } fn g() !void { _ = f() catch return error.Bad; }",
        "fn f() !u8 { return 1; } fn g() !void { _ = f() catch |e| { return e; }; }",
        // The function returns the error as a value.
        "fn f() !u8 { return 1; } fn g() anyerror { _ = f() catch |e| return e; return error.Bad; }",
        // A binary operand, which `try` would take a part of.
        "fn g(x: ?anyerror!u8, y: anyerror!u8) !void { _ = x orelse y catch |e| return e; }",
        // A comment says why.
        "fn f() !u8 { return 1; } fn g() !void { _ = f() // kept\n catch |e| return e; }",
    }) |source| try one_rule.expectFindings(caughtReturned, source, 0);
}

test "redundant: return try of a call with the same result is return" {
    try expectOne(returnedTry, "fn f() !void {} fn g() !void { return try f(); }", &.{""});
    try expectOne(returnedTry, "const E = error{Bad}; fn f() E![]const u8 { return \"\"; } fn g() E![]const u8 { return try f(); }", &.{""});
    try expectOne(returnedTry, "fn f() !void {} test { return try f(); }", &.{""});
    for ([_][]const u8{
        // The value coerces to the result, and the error union would not.
        "fn f() !u8 { return 1; } fn g() !u16 { return try f(); }",
        "fn f() !*[4]u8 { return error.Bad; } fn g() ![]u8 { return try f(); }",
        // A type by name is not followed.
        "const T = struct {}; fn f() !T { return .{}; } fn g() !T { return try f(); }",
        "fn g(n: u8) !void { if (n == 0) return; return try g(n - 1); }",
        "fn g(x: anyerror!void) !void { return try x; }",
    }) |source| try one_rule.expectFindings(returnedTry, source, 0);
}

test "redundant: a bool compared with true or false is the bool or its negation" {
    try expectOne(comparedWithBool, "fn f(x: bool) u8 { return if (x == true) 1 else 0; }", &.{""});
    try expectOne(comparedWithBool, "fn f(x: bool) u8 { return if (true == x) 1 else 0; }", &.{""});
    try expectOne(comparedWithBool, "fn f(x: bool) u8 { return if (x == false) 1 else 0; }", &.{ "!", "" });
    try expectOne(comparedWithBool, "fn f(x: bool) u8 { return if (x != true) 1 else 0; }", &.{ "!", "" });
    try expectOne(comparedWithBool, "fn is() bool { return true; } fn f() u8 { return if (is() != false) 1 else 0; }", &.{""});
    try expectOne(comparedWithBool, "fn f(a: u8, b: u8) u8 { return if ((a < b) == true) 1 else 0; }", &.{""});
    for ([_][]const u8{
        "fn f(x: ?bool) u8 { return if (x == true) 1 else 0; }",
        "fn is() ?bool { return true; } fn f() u8 { return if (is() == true) 1 else 0; }",
        "fn f(x: anytype) u8 { return if (x == true) 1 else 0; }",
        "fn f(x: bool, y: bool) u8 { return if (x == y) 1 else 0; }",
        "const std = @import(\"std\"); test { const x: bool = true; try std.testing.expect(x == true); }",
    }) |source| try one_rule.expectFindings(comparedWithBool, source, 0);
}

test "redundant: @as of the type its place has is its value" {
    try expectOne(castToItsType, "fn f(y: u8) void { const x: u32 = @as(u32, y); _ = x; }", &.{ "", "" });
    try expectOne(castToItsType, "const S = struct { a: u8 }; fn f() S { return @as(S, .{ .a = 1 }); }", &.{ "", "" });
    try expectOne(castToItsType, "fn f(y: u32) u64 { return @as(u32, y) + 1; }", &.{ "", "" });
    for ([_][]const u8{
        // It widens, or gives a type where there is none.
        "fn f(y: u8) void { const x = @as(u32, y); _ = x; }",
        "fn f(y: u8) u64 { return @as(u32, y) << 8; }",
        "fn f(y: u8) void { const x: u64 = @as(u32, y); _ = x; }",
        // The payload of an error union, a type made anew, an address.
        "const S = struct { a: u8 }; fn f() !S { return @as(S, .{ .a = 1 }); }",
        "fn L(T: type) type { return struct { a: T }; } fn f() void { const x: L(u8) = @as(L(u8), .{ .a = 1 }); _ = x; }",
        "fn f(y: u32) *const u32 { return &@as(u32, y); }",
        "fn f() void { const x: []const u8 = @as([]const u8,\n    \\\\x\n); _ = x; }",
    }) |source| try one_rule.expectFindings(castToItsType, source, 0);
}
