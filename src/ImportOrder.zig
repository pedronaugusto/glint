//! Hygiene, a style a project may choose: a file's imports in order. Imports on lines that follow
//! one another are a group, and in each the packages (`@import("std")`) stand before the files
//! (`@import("list.zig")`), each by the alphabet whatever its case. A blank line, a comment or
//! another declaration ends a group, and `pub` ones are a group apart from the rest, so a project
//! that keeps std first writes it so. An import with a doc comment, or with a comment beside it, is
//! in none, as the comment is its own. Read: the file's own declarations of the form
//! `const x = @import("...");`, with a member of the import (`@import("x.zig").X`) or without.
//! The fix writes the group in its order. Where a comment stands straight above the group none is
//! given: it may be a heading, or the first import's own reason, and a fix would part the two.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const Report = @import("Report.zig");
const syntax = @import("syntax.zig");
const order = @import("order.zig");

const Import = struct {
    path: []const u8,
    first: Ast.TokenIndex,
    /// The declaration's semicolon.
    last: Ast.TokenIndex,
    public: bool,

    fn file(import: Import) bool {
        return std.mem.findScalar(u8, import.path, '/') != null or std.mem.endsWith(u8, import.path, ".zig") or std.mem.endsWith(u8, import.path, ".zon");
    }

    fn before(_: void, a: Import, b: Import) bool {
        if (a.file() != b.file()) return b.file();
        return order.sorted(a.path, b.path);
    }
};

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    if (tree.mode != .zig) return;
    var group: std.ArrayList(Import) = .empty;
    for (tree.rootDecls()) |node| {
        const import = try importOf(c, tree, node) orelse {
            try ordered(c, rule, tree, group.items);
            group.clearRetainingCapacity();
            continue;
        };
        if (group.items.len != 0) {
            const last = group.items[group.items.len - 1];
            if (last.public != import.public or !order.adjacent(tree, last.last, import.first) or import.first != last.last + 1) {
                try ordered(c, rule, tree, group.items);
                group.clearRetainingCapacity();
            }
        }
        try group.append(c.allocator, import);
    }
    try ordered(c, rule, tree, group.items);
}

/// The import `node` declares, where that is all it does.
fn importOf(c: *Context, tree: *const Ast, node: Ast.Node.Index) Context.Error!?Import {
    const decl = tree.fullVarDecl(node) orelse return null;
    var value = decl.ast.init_node.unwrap() orelse return null;
    while (tree.nodeTag(value) == .field_access) value = tree.nodeData(value).node_and_token[0];
    if (!syntax.isBuiltin(tree, value, "@import")) return null;
    var buffer: [2]Ast.Node.Index = undefined;
    const args = syntax.builtinArgs(tree, value, &buffer);
    if (args.len != 1) return null;
    const path = try syntax.stringText(c.allocator, tree, args[0]) orelse return null;
    const last = tree.lastToken(node) + 1;
    if (last >= tree.tokens.len or tree.tokenTag(last) != .semicolon) return null;
    if (commented(tree, tree.firstToken(node), last)) return null;
    return .{ .path = path, .first = tree.firstToken(node), .last = last, .public = decl.visib_token != null };
}

/// Whether the declaration has a comment that would not go with it: its doc comment, or one on its
/// last line.
fn commented(tree: *const Ast, first: Ast.TokenIndex, last: Ast.TokenIndex) bool {
    if (first != 0 and tree.tokenTag(first - 1) == .doc_comment) return true;
    const after = tree.source[tree.tokenToSpan(last).end..tree.tokenStart(last + 1)]; // safe: a file's last token is its end, no semicolon
    const line = after[0 .. std.mem.findScalar(u8, after, '\n') orelse after.len];
    return std.mem.find(u8, line, "//") != null;
}

/// Whether a `//` comment stands on the line above `first`.
fn headed(tree: *const Ast, first: Ast.TokenIndex) bool {
    const before = tree.source[0..tree.tokenStart(first)];
    const line = std.mem.findScalarLast(u8, before, '\n') orelse return false;
    const above = if (std.mem.findScalarLast(u8, before[0..line], '\n')) |end| end + 1 else 0;
    const text = std.mem.trimStart(u8, before[above..line], " \t");
    return std.mem.startsWith(u8, text, "//") and !std.mem.startsWith(u8, text, "//!");
}

/// Reports the first import of `group` that belongs before the one above it.
fn ordered(c: *Context, rule: Rule, tree: *const Ast, group: []const Import) Context.Error!void {
    const at = for (1..@max(group.len, 1)) |i| {
        if (Import.before({}, group[i], group[i - 1])) break i;
    } else return;
    // Where the import belongs: before the first of the group that comes after it.
    const next = for (group[0..at]) |each| {
        if (Import.before({}, group[at], each)) break each;
    } else group[at - 1];
    const message = try c.allocator.print("the import of \"{s}\" belongs before that of \"{s}\": packages first, then files, each by the alphabet", .{ group[at].path, next.path });
    if (headed(tree, group[0].first)) return c.at(rule, group[at].first, message);
    const right = try c.allocator.dupe(Import, group);
    std.mem.sort(Import, right, {}, Import.before);
    var text: std.ArrayList(u8) = .empty;
    for (right, 0..) |import, i| {
        if (i != 0) try text.append(c.allocator, '\n');
        try text.appendSlice(c.allocator, tree.source[tree.tokenStart(import.first)..tree.tokenToSpan(import.last).end]);
    }
    const whole: Report.Edit = .{
        .start = tree.tokenStart(group[0].first),
        .end = tree.tokenToSpan(group[group.len - 1].last).end,
        .text = text.items,
    };
    try c.fixedAt(rule, group[at].first, message, try c.allocator.dupe(Report.Edit, &.{whole}));
}

const one_rule = @import("one_rule_test.zig");

test "import order: a group out of order is reported once with its order as the fix; one in order, or parted by a line, not" {
    try one_rule.expectFixes(check,
        \\const std = @import("std");
        \\const b = @import("b.zig");
        \\const aegis = @import("aegis");
        \\const a = @import("a.zig").A;
    , 1, &.{
        \\const aegis = @import("aegis");
        \\const std = @import("std");
        \\const a = @import("a.zig").A;
        \\const b = @import("b.zig");
    });
    try one_rule.expectFindings(check, "const aegis = @import(\"aegis\");\nconst std = @import(\"std\");\nconst a = @import(\"a.zig\");\nconst B = @import(\"B.zig\");\n", 0);
    try one_rule.expectFindings(check, "const std = @import(\"std\");\n\nconst aegis = @import(\"aegis\");\n", 0);
    try one_rule.expectFindings(check, "const std = @import(\"std\"); // first\nconst aegis = @import(\"aegis\");\n", 0);
    try one_rule.expectFindings(check, "const std = @import(\"std\");\n/// The package's.\nconst aegis = @import(\"aegis\");\n", 0);
    try one_rule.expectFindings(check, "/// The package's.\nconst std = @import(\"std\");\nconst aegis = @import(\"aegis\");\n", 0);
    try one_rule.expectFindings(check, "const std = @import(\"std\");\nconst aegis = @import(\"aegis\"); // for its locks\n", 0);
    try one_rule.expectFindings(check, "const std = @import(\"std\");\nconst n = 1;\nconst aegis = @import(\"aegis\");\n", 0);
    try one_rule.expectFindings(check, "pub const std = @import(\"std\");\nconst aegis = @import(\"aegis\");\n", 0);
    try one_rule.expectFindings(check, "const b = @import(\"b.zig\");\nconst a = @import(\"a.zig\");\n\nconst d = @import(\"d.zig\");\nconst c = @import(\"c.zig\");\n", 2);
}

test "import order: a group with a comment straight above it is reported and not fixed" {
    const group = "const b = @import(\"b.zig\");\nconst a = @import(\"a.zig\");\n";
    try one_rule.expectFixes(check, "// for its locks\n" ++ group, 1, &.{});
    try one_rule.expectFixes(check, "const n = 1;\n\n  // The parts.\n" ++ group, 1, &.{});
    // A blank line, the file's own doc comment or a comment beside what is above parts nothing.
    const right = "const a = @import(\"a.zig\");\nconst b = @import(\"b.zig\");";
    try one_rule.expectFixes(check, "// A file.\n\n" ++ group, 1, &.{right});
    try one_rule.expectFixes(check, "//! A file.\n" ++ group, 1, &.{right});
    try one_rule.expectFixes(check, "const n = 1; // one\n" ++ group, 1, &.{right});
}
