//! Hygiene, opt-in (libraries): a parameter declared `anytype` in a public function's signature.
//! Its type is whatever each caller passes, so the signature promises nothing a caller can check
//! and any change to the body may break one. Read: each `pub fn` whose every enclosing container
//! is itself a `pub` declaration (or the file), in a file on the run's public surface (DocComment.zig),
//! and each of its parameters written `anytype`.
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
        if (!DocComment.publicPath(tree, model, DocComment.declarationNode(tree, model, decl))) continue;
        var buffer: [1]Ast.Node.Index = undefined;
        const proto = tree.fullFnProto(&buffer, decl.node) orelse continue;
        var it = proto.iterate(tree);
        while (it.next()) |param| {
            const token = param.anytype_ellipsis3 orelse continue;
            if (tree.tokenTag(token) != .keyword_anytype) continue;
            try c.at(rule, token, try c.allocator.print("public '{s}' takes `anytype`: its signature states no type a caller can check", .{decl.name}));
        }
    }
}

const breadth = @import("breadth_test.zig");
const Project = @import("Project.zig");

test "breadth: public anytype: a public function's anytype parameter reported; a private one's, a typed one not" {
    try breadth.expectFindings(check, "pub fn f(a: anytype, b: u8) void { _ = a; _ = b; }", 1);
    try breadth.expectFindings(check, "fn f(a: anytype) void { _ = a; }", 0);
    try breadth.expectFindings(check, "pub fn f(a: u8) void { _ = a; }", 0);
    try breadth.expectFindings(check, "const S = struct { pub fn f(a: anytype) void { _ = a; } };", 0);
}

test "breadth: public anytype: a file only another file imports is on the surface only through a pub import" {
    const gpa = std.testing.allocator;
    for ([_]struct { []const u8, usize }{
        .{ "pub const util = @import(\"util.zig\");", 1 },
        .{ "const util = @import(\"util.zig\"); pub fn f() void { util.each(1); }", 0 },
    }) |case| {
        var project = try Project.init(gpa, &.{
            .{ .name = "root.zig", .bytes = case[0] },
            .{ .name = "util.zig", .bytes = "pub fn each(x: anytype) void { _ = x; }" },
        }, &.{.{ .from = 0, .target = 1, .spelling = "util.zig" }}, .{});
        defer project.deinit();
        var found = try breadth.run(gpa, &project, project.sources[1].id, check);
        defer found.deinit(gpa);
        try std.testing.expectEqual(case[1], found.messages.items.len);
    }
}
