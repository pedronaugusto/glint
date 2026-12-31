//! Hygiene, a style a project may choose: a task left in a comment with nowhere it is tracked. A
//! comment, a doc comment too, whose line begins with `TODO`, `FIXME`, `XXX` or `HACK` as a word in
//! capitals. One that names an issue on its line (`TODO(#12)`, a URL) is tracked and is not
//! reported, nor is the word anywhere else in a line, which is prose about one.
const std = @import("std");
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;

const marks = [_][]const u8{ "TODO", "FIXME", "XXX", "HACK" };

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const file = c.project.at(c.file).file;
    for (file.comments) |comment| try line(c, rule, comment.start, file.source[comment.start..comment.end]);
}

fn line(c: *Context, rule: Rule, start: u32, text: []const u8) Context.Error!void {
    const at = std.mem.findNone(u8, text, "/! \t-*") orelse return;
    const mark = marked(text[at..]) orelse return;
    if (tracked(text)) return;
    const from: u32 = start + @as(u32, @intCast(at)); // safe: a place in the file, which u32 holds
    const length: u32 = @intCast(mark.len); // safe: a mark's
    try c.emit(rule, from, from + length, try c.allocator.print("{s} with nowhere it is tracked: do it, or name its issue on this line", .{mark}));
}

/// The mark `text` begins with, as a word.
fn marked(text: []const u8) ?[]const u8 {
    for (marks) |mark| {
        const rest = std.mem.cutPrefix(u8, text, mark) orelse continue;
        if (rest.len == 0 or !(std.ascii.isAlphanumeric(rest[0]) or rest[0] == '_')) return mark;
    }
    return null;
}

/// Whether `text` names an issue: `#` and a number, or a URL.
fn tracked(text: []const u8) bool {
    if (std.mem.find(u8, text, "://") != null) return true;
    for (text, 0..) |byte, i| if (byte == '#' and i + 1 < text.len and std.ascii.isDigit(text[i + 1])) return true;
    return false;
}

const one_rule = @import("one_rule_test.zig");

test "open task: a mark that begins a comment is reported; one with its issue, in prose or in a string not" {
    try one_rule.expectFindings(check, "// TODO: read the rest\npub const z = 2;", 1);
    try one_rule.expectFindings(check, "pub const z = 2; // FIXME", 1);
    try one_rule.expectFindings(check, "//! XXX what is this\n/// HACK around it\npub const z = 2;", 2);
    try one_rule.expectFindings(check, "// - TODO(ana) read the rest\npub const z = 2;", 1);
    for ([_][]const u8{
        "// TODO(#12): read the rest\npub const z = 2;",
        "// TODO https://example.org/issues/12\npub const z = 2;",
        "// What a TODO says is not read.\npub const z = 2;",
        "// TODOS are listed\npub const z = 2;",
        "// todo lists are read\npub const z = 2;",
        "pub const z = \"// TODO\";",
    }) |source| try one_rule.expectFindings(check, source, 0);
}
