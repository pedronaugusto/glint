//! What the rules of order read: whether two tokens follow one another line on line, and which of
//! two names comes first.
const std = @import("std");
const Ast = std.zig.Ast;

/// Whether only the end of one line stands between the token `before` and the token `after`: no
/// blank line and no comment, and nothing where they share a line.
pub fn adjacent(tree: *const Ast, before: Ast.TokenIndex, after: Ast.TokenIndex) bool {
    const between = tree.source[tree.tokenToSpan(before).end..tree.tokenStart(after)];
    return std.mem.count(u8, between, "\n") <= 1 and std.mem.find(u8, between, "//") == null;
}

/// Whether `a` comes before `b` in the order a reader looks a name up in: by letter whatever its
/// case, and by byte where that is the same.
pub fn sorted(a: []const u8, b: []const u8) bool {
    return switch (std.ascii.orderIgnoreCase(a, b)) {
        .lt => true,
        .gt => false,
        .eq => std.mem.lessThan(u8, a, b),
    };
}
