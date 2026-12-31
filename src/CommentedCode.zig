//! Hygiene, a style a project may choose: code left in a comment. The history holds what was there,
//! and nothing compiles what stands here. Read: `//` lines alone on their lines that follow one
//! another; those that parse as Zig, whole statements or declarations and nothing but, are code.
//! A line that merely could be (a word, `return;`) is not.
//! Not reported, as it is there to be read: code after a line that ends in a colon, code indented
//! under the words before it, code whose words go on below it, and what stands between lines of
//! three backticks. A comment beside code and a doc comment are not read.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const File = @import("File.zig");

/// The most lines read as one piece of code.
const longest = 200;

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const file = c.project.at(c.file).file;
    if (file.tree.mode != .zig) return;
    var lines: std.ArrayList(File.Comment) = .empty;
    for (file.comments) |comment| {
        if (documents(file, comment)) continue;
        const stands = alone(file, comment);
        if (lines.items.len != 0 and (!stands or comment.line != lines.items[lines.items.len - 1].line + 1)) {
            try run(c, rule, file, lines.items);
            lines.clearRetainingCapacity();
        }
        if (stands) try lines.append(c.allocator, comment);
    }
    try run(c, rule, file, lines.items);
}

/// Whether `comment` is a doc comment, `///` or `//!`; with a fourth slash it is a plain one.
fn documents(file: *const File, comment: File.Comment) bool {
    const text = file.source[comment.start..comment.end];
    return std.mem.startsWith(u8, text, "//!") or (std.mem.startsWith(u8, text, "///") and !std.mem.startsWith(u8, text, "////"));
}

/// Whether nothing but space stands before `comment` on its line.
fn alone(file: *const File, comment: File.Comment) bool {
    return blank(file.source[file.lines[comment.line]..comment.start]);
}

/// Reports each piece of code among `lines`, comments that follow one another.
fn run(c: *Context, rule: Rule, file: *const File, lines: []const File.Comment) Context.Error!void {
    var fenced = false;
    var at: usize = 0;
    while (at < lines.len) {
        const line = said(file, lines[at]);
        if (std.mem.startsWith(u8, std.mem.trim(u8, line, " \t"), "```")) fenced = !fenced;
        const end = if (fenced or !mayOpen(line)) null else try codeFrom(c, file, lines, at);
        const close = end orelse {
            at += 1;
            continue;
        };
        if (!quoted(file, lines, at, close)) try c.emit(rule, lines[at].start, lines[close - 1].end, "code left in a comment: the history holds it; write what it is for, or remove it");
        at = close;
    }
}

/// A comment's text after its slashes.
fn said(file: *const File, comment: File.Comment) []const u8 {
    return std.mem.trimEnd(u8, std.mem.trimStart(u8, file.source[comment.start..comment.end], "/"), " \t\r");
}

fn blank(line: []const u8) bool {
    return std.mem.trim(u8, line, " \t").len == 0;
}

fn indent(line: []const u8) usize {
    return std.mem.findNone(u8, line, " \t") orelse 0;
}

/// Whether code may begin with `line`: its last byte is one a line of code that goes on, or that
/// ends a statement, ends in.
fn mayOpen(line: []const u8) bool {
    if (blank(line)) return false;
    return std.mem.findScalar(u8, ";{}(,=|)", line[line.len - 1]) != null;
}

/// Where the longest code that begins at line `at` ends; null where none does. Parsed is only what
/// closes every bracket it opens, as nothing else is code.
fn codeFrom(c: *Context, file: *const File, lines: []const File.Comment, at: usize) Context.Error!?usize {
    const End = struct { line: usize, bytes: usize };
    var ends: std.ArrayList(End) = .empty;
    defer ends.deinit(c.backing);
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(c.backing);
    var open: usize = 0;
    for (lines[at..@min(lines.len, at + longest)], at + 1..) |comment, line| {
        const words = said(file, comment);
        const from = text.items.len;
        try text.appendSlice(c.backing, words);
        try text.append(c.backing, 0);
        open = openAfter(text.items[from .. from + words.len :0], open) orelse break;
        text.items[from + words.len] = '\n';
        if (open != 0 or blank(words) or std.mem.findScalar(u8, ";}", words[words.len - 1]) == null) continue;
        try ends.append(c.backing, .{ .line = line, .bytes = text.items.len });
    }
    while (ends.pop()) |end| if (try isCode(c.backing, text.items[0..end.bytes])) return end.line;
    return null;
}

/// How many brackets are open after `line`, `before` being open at its start; null where it closes
/// one that is not, or holds what is no token, and nothing that holds the line parses.
fn openAfter(line: [:0]const u8, before: usize) ?usize {
    var tokens: std.zig.Tokenizer = .init(line);
    var open = before;
    while (true) switch (tokens.next().tag) {
        .eof => return open,
        .invalid => return null,
        .l_paren, .l_bracket, .l_brace => open += 1,
        .r_paren, .r_bracket, .r_brace => open = std.math.sub(usize, open, 1) catch return null,
        else => {},
    };
}

/// Whether `text` parses as statements or as declarations, and one of them does something. What is
/// past the budget of a file is no code.
fn isCode(gpa: std.mem.Allocator, text: []const u8) error{OutOfMemory}!bool {
    const body = try std.mem.concatWithSentinel(gpa, u8, &.{ "fn _f() void {\n", text, "}\n" }, 0);
    defer gpa.free(body);
    var statements = try File.parse(gpa, body, .zig) orelse return false;
    defer statements.deinit(gpa);
    if (statements.errors.len == 0) {
        const decls = statements.rootDecls();
        // A stray brace closes the function: the rest would be declarations.
        if (decls.len != 1 or statements.nodeTag(decls[0]) != .fn_decl) return false;
        var buffer: [2]Ast.Node.Index = undefined;
        const block = statements.nodeData(decls[0]).node_and_node[1];
        for (statements.blockStatements(&buffer, block) orelse return false) |statement| if (acts(&statements, statement)) return true;
        return false;
    }
    const whole = try gpa.dupeSentinel(u8, text, 0);
    defer gpa.free(whole);
    var file = try File.parse(gpa, whole, .zig) orelse return false;
    defer file.deinit(gpa);
    if (file.errors.len != 0) return false;
    for (file.rootDecls()) |decl| if (file.fullContainerField(decl) == null) return true;
    return false;
}

/// Whether a statement is more than a word prose may hold.
fn acts(tree: *const Ast, statement: Ast.Node.Index) bool {
    return tree.lastToken(statement) > tree.firstToken(statement) + 1 and switch (tree.nodeTag(statement)) {
        .identifier, .number_literal, .string_literal, .field_access, .grouped_expression => false,
        else => true,
    };
}

/// Whether the code at `at` up to `end` is there to be read: words introduce it, or go on after it.
fn quoted(file: *const File, lines: []const File.Comment, at: usize, end: usize) bool {
    if (end < lines.len and !blank(said(file, lines[end])) and !mayOpen(said(file, lines[end]))) return true;
    var above = at;
    while (above > 0) {
        above -= 1;
        const line = said(file, lines[above]);
        if (blank(line)) continue;
        return line[line.len - 1] == ':' or indent(said(file, lines[at])) > indent(line) + 1;
    }
    return false;
}

const one_rule = @import("one_rule_test.zig");

test "commented code: statements and declarations left in comments are reported, once a piece" {
    try one_rule.expectFindings(check, "pub fn f() void {\n    // g();\n}\nfn g() void {}", 1);
    try one_rule.expectFindings(check, "// const x = 1;\n// const y = x + 1;\npub const z = 2;", 1);
    try one_rule.expectFindings(check, "// pub fn old(a: u8) u8 {\n//     return a;\n// }\npub const z = 2;", 1);
    try one_rule.expectFindings(check, "pub fn f(a: u8) void {\n    _ = a;\n    // if (a == 1) {\n    //     g(a);\n    // }\n}\nfn g(_: u8) void {}", 1);
    try one_rule.expectFindings(check, "pub const z = 2;\n//// g();", 1);
    try one_rule.expectFindings(check, "  // g(\"(\", '{'); // one (\r\n\t// h();\r\npub const z = 2;", 1);
    // A line that says why does not make it less code.
    try one_rule.expectFindings(check, "// Off until the next release.\n// const x = make(1);\npub const z = 2;", 1);
}

test "commented code: words, examples and what words are written around are not reported" {
    for ([_][]const u8{
        "// Reads the list; the rest is the caller's.\npub const z = 2;",
        "// nothing;\npub const z = 2;",
        "// return;\npub const z = 2;",
        "// {}\npub const z = 2;",
        "// zig fmt: off\npub const z = 2;",
        "// The form is:\n// const x = make(1);\npub const z = 2;",
        "// The form is\n//     const x = make(1);\npub const z = 2;",
        "// The old form,\n// const x = make(1);\n// failed on Windows.\npub const z = 2;",
        "// ```\n// const x = make(1);\n// ```\npub const z = 2;",
        "pub const z = 4 >> 1; // z = 4 / 2;",
        "/// const x = make(1);\npub const z = 2;",
        "pub const z = \"// g();\";",
        "// a: u8,\npub const z = 2;",
        "// } g(); {\npub const z = 2;",
    }) |source| try one_rule.expectFindings(check, source, 0);
}

test "commented code: brackets without end in a comment are no code" {
    const deep: [100_000]u8 = @splat('(');
    const closed: [100_000]u8 = @splat(')');
    try one_rule.expectFindings(check, "// _ = " ++ deep ++ ";\npub const z = 2;", 0);
    try one_rule.expectFindings(check, "// _ = " ++ deep ++ "1" ++ closed ++ ";\npub const z = 2;", 0);
}
