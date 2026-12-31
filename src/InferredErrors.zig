//! Hygiene, a style a project may choose (libraries): a public function whose error set is inferred
//! (`!T`). Its errors are whatever its body meets, so its signature names none and a change to the
//! body may add one to every caller's `switch`. Read: each `pub fn` on the run's public surface
//! (DocComment.zig) whose return type is written `!T`. Not reported: `main`, whose errors go to
//! std's start and no caller, and a function that takes an `anytype`, whose errors may be the
//! argument's own, which no signature can name before it.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const DocComment = @import("DocComment.zig");

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    if (!try DocComment.onSurface(c, c.file)) return;
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    for (model.declarations) |decl| {
        if (!decl.public or decl.kind != .function or c.inTest(decl.token)) continue;
        if (decl.scope == model.root() and std.mem.eql(u8, decl.name, "main")) continue;
        if (!DocComment.publicPath(tree, model, DocComment.declarationNode(tree, model, decl))) continue;
        var buffer: [1]Ast.Node.Index = undefined;
        const proto = tree.fullFnProto(&buffer, decl.node) orelse continue;
        const returned = proto.ast.return_type.unwrap() orelse continue;
        const mark = tree.firstToken(returned) - 1; // safe: a return type stands after its parameters' `)`
        if (tree.tokenTag(mark) != .bang) continue;
        if (takesAnything(tree, proto)) continue;
        try c.at(rule, mark, try c.allocator.print("public '{s}' returns an error set its body decides: write the set", .{decl.name}));
    }
}

fn takesAnything(tree: *const Ast, proto: Ast.full.FnProto) bool {
    var it = proto.iterate(tree);
    while (it.next()) |param| {
        const token = param.anytype_ellipsis3 orelse continue;
        if (tree.tokenTag(token) == .keyword_anytype) return true;
    }
    return false;
}

const one_rule = @import("one_rule_test.zig");

test "inferred errors: a public function written `!T` is reported; one with its set, a private one, main and one of anytype not" {
    try one_rule.expectFindings(check, "pub fn f() !void {}", 1);
    try one_rule.expectFindings(check, "pub const S = struct { pub fn f() !u8 { return 1; } };", 1);
    try one_rule.expectFindings(check, "pub fn f() error{Late}!void {}", 0);
    try one_rule.expectFindings(check, "pub const E = error{Late}; pub fn f() E!void {}", 0);
    try one_rule.expectFindings(check, "pub fn f() anyerror!void {}", 0);
    try one_rule.expectFindings(check, "fn f() !void {}", 0);
    try one_rule.expectFindings(check, "const S = struct { pub fn f() !void {} };", 0);
    try one_rule.expectFindings(check, "pub fn main() !void {}", 0);
    try one_rule.expectFindings(check, "pub fn f(w: anytype) !void { try w.end(); }", 0);
}
