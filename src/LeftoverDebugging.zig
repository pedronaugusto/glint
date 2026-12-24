//! Ban, opt-in: debugging left in the code: every `@breakpoint()`, and a `@panic` whose argument
//! is a string literal (or literals joined by `++`, or a `const` written as one, through the
//! consts that alias it) starting, in any case, with one of `todo`, `fixme`, `unimplemented` or
//! `not implemented` (a closed list: work not done, not a state the program can reach), and std's
//! formatted `std.debug.panic` whose format so starts. Test code included: a stub left there is
//! left too.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const syntax = @import("syntax.zig");
const Governed = @import("Governed.zig");
const binding = @import("binding.zig");

const unfinished = [_][]const u8{ "todo", "fixme", "unimplemented", "not implemented" };

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    for (0..tree.nodes.len) |i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const name = syntax.builtinName(tree, node) orelse continue;
        const token = tree.nodeMainToken(node);
        if (std.mem.eql(u8, name, "@breakpoint")) {
            try c.at(rule, token, "@breakpoint() left in the code");
            continue;
        }
        if (!std.mem.eql(u8, name, "@panic")) continue;
        var buffer: [2]Ast.Node.Index = undefined;
        const args = syntax.builtinArgs(tree, node, &buffer);
        if (args.len != 1) continue;
        switch (try marksUnfinished(c, args[0])) {
            .no => {},
            .yes => try c.at(rule, token, "a panic that marks work not done: finish it, or return an error"),
            .unknown => |why| try c.unknownAt(rule, token, why),
        }
    }
    // std's formatted panic, `std.debug.panic(format, args)`: the same panic, its message the
    // format. The callee is asked only where the first argument marks one, or may: a call glint
    // cannot name is no pass only where it is written so (`Context.unknownAt`), for the callee's
    // reason whether or not the message reads, and a message glint cannot read is none where the
    // callee is another function.
    for (try c.callsIn(c.file)) |call| {
        var buffer: [1]Ast.Node.Index = undefined;
        const written = tree.fullCall(&buffer, call.node) orelse continue;
        if (written.ast.params.len != 2) continue;
        const marks = try marksUnfinished(c, written.ast.params[0]);
        if (marks == .no) continue;
        const token = tree.nodeMainToken(call.node);
        switch (try Governed.mayCallStd(c, call.node, "debug.panic")) {
            .no => {},
            .yes => if (marks == .unknown)
                try c.unknownAt(rule, token, marks.unknown)
            else
                try c.at(rule, token, "a panic that marks work not done: finish it, or return an error"),
            .unknown => |why| try c.unknownAt(rule, token, why),
        }
    }
}

/// Whether `node` is a string literal starting, in any case and past spaces, with one of the
/// `unfinished` markers: a literal written whole, or literals joined by `++` (through parentheses),
/// read as the one text the compiler makes of them; or a name of a `const` written so (`message`).
/// Unknown where a name does not resolve.
fn marksUnfinished(c: *Context, node: Ast.Node.Index) Context.Error!binding.Is {
    const tree, const at = switch (try message(c, node)) {
        .text => |text| text,
        .none => return .no,
        .unknown => |why| return .{ .unknown = why },
    };
    var buffer: [32]u8 = undefined;
    var written: usize = 0;
    // A part that is no literal leaves what follows it unknown: the text read so far is all.
    _ = appendLiteral(tree, at, &buffer, &written);
    const text = std.mem.trimStart(u8, buffer[0..written], " ");
    for (unfinished) |word| if (text.len >= word.len and std.ascii.eqlIgnoreCase(text[0..word.len], word)) return .yes;
    return .no;
}

/// Where a message's text is written: `node` itself, or where it is a name of a `const`, through
/// the consts that alias it (by binding alone), the value that const is written with, in its own
/// file. None where the name names anything else: a call's, a comptime block's or a runtime
/// value, a member of one (`const list = self.list;`) among them, is no message written in the
/// source, and not the construct.
const Message = union(enum) { text: struct { *const Ast, Ast.Node.Index }, none, unknown: binding.Unknown };
fn message(c: *Context, node: Ast.Node.Index) Context.Error!Message {
    var file = c.file;
    var at = node;
    for (0..binding.depth_limit) |_| {
        const tree = &c.project.at(file).file.tree;
        const named = syntax.ungrouped(tree, at);
        switch (tree.nodeTag(named)) {
            .identifier, .field_access => {},
            else => return .{ .text = .{ tree, at } },
        }
        const decl = switch (try binding.definition(c.allocator, c.project, file, named)) {
            .decl => |decl| decl,
            .none, .typed => return .none,
            .unknown => |why| return .{ .unknown = why },
        };
        const record = c.project.at(decl.file).model.declarations[@backingInt(decl.index)];
        if (record.kind != .variable) return .none;
        const declaring = &c.project.at(decl.file).file.tree;
        const variable = declaring.fullVarDecl(record.node) orelse return .none;
        if (declaring.tokenTag(variable.ast.mut_token) != .keyword_const) return .none;
        at = variable.ast.init_node.unwrap() orelse return .none;
        file = decl.file;
    }
    // More aliases than are followed: uncertain, as a cycle is.
    return .{ .unknown = .cycle };
}

/// Appends what the string literals of `node` spell, left to right, to `buffer` up to its length;
/// false at the first part that is no string literal, a `++` of them, or parentheses around one.
fn appendLiteral(tree: *const Ast, node: Ast.Node.Index, buffer: *[32]u8, written: *usize) bool {
    switch (tree.nodeTag(node)) {
        .grouped_expression => return appendLiteral(tree, tree.nodeData(node).node_and_token[0], buffer, written),
        .array_cat => {
            const left, const right = tree.nodeData(node).node_and_node;
            return appendLiteral(tree, left, buffer, written) and appendLiteral(tree, right, buffer, written);
        },
        .string_literal => {
            const literal = tree.tokenSlice(tree.nodeMainToken(node));
            if (literal.len < 2) return false;
            const inner = literal[1 .. literal.len - 1];
            const room = @min(inner.len, buffer.len - written.*);
            @memcpy(buffer[written.*..][0..room], inner[0..room]);
            written.* += room;
            return true;
        },
        else => return false,
    }
}

const one_rule = @import("one_rule_test.zig");

test "leftover debugging: a breakpoint and an unfinished panic reported; a real panic message not" {
    try one_rule.expectFindings(check, "pub fn f() void { @breakpoint(); }", 1);
    try one_rule.expectFindings(check, "pub fn f() void { @panic(\"TODO: decode\"); }", 1);
    try one_rule.expectFindings(check, "pub fn f() void { @panic(\"not implemented yet\"); }", 1);
    try one_rule.expectFindings(check, "pub fn f() void { @panic(\"index out of range\"); }", 0);
    // Literals joined by `++` are the one message the compiler makes of them.
    try one_rule.expectFindings(check, "pub fn f() void { @panic(\"TO\" ++ \"DO: decode\"); }", 1);
    // A `const` written as such a message, through the consts that alias it, is the message.
    try one_rule.expectFindings(check, "const message = \"todo: the rest\"; pub fn f() void { @panic(message); }", 1);
    try one_rule.expectFindings(check, "const first = \"FIX\" ++ \"ME\"; const message = first; pub fn f() void { @panic(message); }", 1);
    try one_rule.expectFindings(check, "pub fn f() void { const message = \"unimplemented\"; @panic(message); }", 1);
    // A parameter, a `var` and a call's result are no message the source writes: silent.
    try one_rule.expectFindings(check, "pub fn f(message: []const u8) void { @panic(message); }", 0);
    try one_rule.expectFindings(check, "var message: []const u8 = \"todo\"; pub fn f() void { @panic(message); }", 0);
    try one_rule.expectFindings(check, "fn text() []const u8 { return \"todo\"; } pub fn f() void { @panic(text()); }", 0);
    try one_rule.expectFindings(check, "const message = \"index out of range\"; pub fn f() void { @panic(message); }", 0);
    try one_rule.expectFindings(check, "pub fn f() void { @panic((\"not \" ++ \"implemented\")); }", 1);
    try one_rule.expectFindings(check, "const m = \"x\"; pub fn f() void { @panic(\"index \" ++ m); }", 0);
    // std's formatted panic, its message the format: as written and through an alias.
    try one_rule.expectFindings(check, "const std = @import(\"std\"); const panic = std.debug.panic; pub fn f(n: u8) void { std.debug.panic(\"TODO: {d}\", .{n}); panic(\"fixme\", .{}); }", 2);
    try one_rule.expectFindings(check, "const std = @import(\"std\"); pub fn f(n: u8) void { std.debug.panic(\"index {d} out of range\", .{n}); }", 0);
}

test "leftover debugging: a const that holds a member of a value is no message; one glint cannot read is asked for only where the call may be a panic" {
    const holder = "const S = struct { a: u32, text: []const u8 }; fn g(a: u32, b: u32) void { _ = a; _ = b; } ";
    try one_rule.expectUnknowns(check, holder ++ "pub fn f(s: *S) void { const a = s.a; g(a, 1); }", 0, 0, 0);
    try one_rule.expectUnknowns(check, holder ++ "pub fn f(s: *S) void { const a = s.a; const b = (a); g(b, 1); }", 0, 0, 0);
    try one_rule.expectUnknowns(check, holder ++ "pub fn f(s: *S) void { const text = s.text; @panic(text); }", 0, 0, 0);
    try one_rule.expectUnknowns(check, holder ++ "pub fn f(s: *S, cb: *const fn ([]const u8, u32) void) void { const text = s.text; cb(text, 1); }", 0, 0, 0);
    // A name whose module no mapping gives: no message of a call that is no panic, and a site
    // the run cannot read of one that is.
    const unmapped = "const gone = @import(\"gone\").text; fn g(a: []const u8, b: u32) void { _ = a; _ = b; } ";
    try one_rule.expectUnknowns(check, unmapped ++ "pub fn f() void { g(gone, 1); }", 0, 0, 0);
    const imported = "const std = @import(\"std\"); " ++ unmapped;
    try one_rule.expectUnknowns(check, imported ++ "pub fn f() void { std.debug.panic(gone, .{}); }", 0, 1, 0);
    // A callee a parameter holds may be the panic: outside the ban, as with a message that reads.
    const held = "pub fn f(cb: *const fn ([]const u8, u32) void) void ";
    try one_rule.expectUnknowns(check, imported ++ held ++ "{ cb(gone, 1); }", 0, 0, 1);
    try one_rule.expectUnknowns(check, imported ++ held ++ "{ cb(\"todo\", 1); }", 0, 0, 1);
}
