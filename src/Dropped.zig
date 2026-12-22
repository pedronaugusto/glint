//! The forms Zig 0.17, the release glint is built with, took out of the language, rewritten over
//! the tokens: a file in a dropped form does not parse, so no rule reaches it on the syntax tree.
//! Z003's finding on such a file carries the rewrite as its fix, and a caller that must compile
//! the file before glint reads it (preflight's `fix`, which builds the compiled roots first)
//! repairs it with `repair` before that. Only a site of a form named here is touched.
const std = @import("std");
const Token = std.zig.Token;
const Report = @import("Report.zig");
const syntax = @import("syntax.zig");

/// A form the release dropped.
pub const Form = enum {
    /// `a ** n`, array repetition. A one-element array literal becomes `@as([n]T, @splat(e))`;
    /// any other operand is rewritten by hand.
    array_repeat,

    /// The form, and its rewrite, as source: this release's parser refuses the first and takes
    /// the second (the test below).
    pub fn sample(form: Form) struct { old: [:0]const u8, new: [:0]const u8 } {
        return switch (form) {
            .array_repeat => .{ .old = "const a = [_]u8{0} ** 4;\n", .new = "const a = @as([4]u8, @splat(0));\n" },
        };
    }

    /// What a site the rewrite cannot make asks of a person.
    pub fn byHand(form: Form) []const u8 {
        return switch (form) {
            .array_repeat => "array repetition (`a ** n`) is gone: `@splat` repeats one element, a longer pattern is written out",
        };
    }
};

/// A site of a dropped form the rewrite cannot make, by its byte offset.
pub const Left = struct { offset: u32, form: Form };

/// What a file's dropped forms come to: the edits that rewrite them, and the sites left.
pub const Sites = struct { edits: []const Report.Edit, left: []const Left };

/// Every site of a dropped form in `source`, rewritten where the rewrite keeps its meaning.
pub fn sites(a: std.mem.Allocator, source: [:0]const u8) error{OutOfMemory}!Sites {
    var tokens: std.ArrayList(Token) = .empty;
    var tokenizer: std.zig.Tokenizer = .init(source);
    while (true) {
        const token = tokenizer.next();
        try tokens.append(a, token);
        if (token.tag == .eof) break;
    }
    var edits: std.ArrayList(Report.Edit) = .empty;
    var left: std.ArrayList(Left) = .empty;
    try arrayRepeats(a, source, tokens.items, &edits, &left);
    return .{ .edits = edits.items, .left = left.items };
}

/// `source` with every dropped form it can rewrite rewritten, and the sites left.
pub const Repaired = struct { text: [:0]const u8, rewritten: usize, left: []const Left };

pub fn repair(a: std.mem.Allocator, source: [:0]const u8) error{OutOfMemory}!Repaired {
    const found = try sites(a, source);
    var out: std.ArrayList(u8) = .empty;
    var cursor: usize = 0;
    // `sites` gives the edits in source order, none overlapping.
    for (found.edits) |edit| {
        try out.appendSlice(a, source[cursor..edit.start]);
        try out.appendSlice(a, edit.text);
        cursor = edit.end;
    }
    try out.appendSlice(a, source[cursor..]);
    return .{ .text = try out.toOwnedSliceSentinel(a, 0), .rewritten = found.edits.len, .left = found.left };
}

/// Every binary `**`: two asterisks with nothing between them after a token that ends an
/// operand, which a pointer to a pointer (`**T`) never follows.
fn arrayRepeats(a: std.mem.Allocator, source: []const u8, tokens: []const Token, edits: *std.ArrayList(Report.Edit), left: *std.ArrayList(Left)) error{OutOfMemory}!void {
    var i: usize = 1;
    while (i + 2 < tokens.len) : (i += 1) {
        if (tokens[i].tag != .asterisk or tokens[i + 1].tag != .asterisk or tokens[i].loc.end != tokens[i + 1].loc.start) continue;
        if (!endsOperand(tokens[i - 1].tag)) continue;
        const site = oneElement(source, tokens, i) orelse {
            try left.append(a, .{ .offset = @intCast(tokens[i].loc.start), .form = .array_repeat });
            continue;
        };
        try edits.append(a, .{ .start = @intCast(site.start), .end = @intCast(site.end), .text = try a.print("@as([{s}]{s}, @splat({s}{s}))", .{ site.count, site.child, site.element, site.close }) });
        i = site.after;
    }
}

fn endsOperand(tag: Token.Tag) bool {
    return switch (tag) {
        .identifier, .number_literal, .string_literal, .char_literal, .r_paren, .r_bracket, .r_brace => true,
        else => false,
    };
}

const Site = struct { start: usize, end: usize, count: []const u8, child: []const u8, element: []const u8, close: []const u8, after: usize };

/// `[_]T{ e } ** n` or `[1]T{ e } ** n`, with `n` a name, a number, a field of a name or a
/// parenthesized expression; null for anything else.
fn oneElement(source: []const u8, tokens: []const Token, star: usize) ?Site {
    // The literal: `{ e }` before the operator.
    if (tokens[star - 1].tag != .r_brace) return null;
    const open = matchBack(tokens, star - 1, .l_brace, .r_brace) orelse return null;
    if (open == 0) return null;
    // Its type, back to the `[` that opens it.
    var start = open;
    var depth: usize = 0;
    while (start > 0) {
        switch (tokens[start - 1].tag) {
            .r_bracket => depth += 1,
            .l_bracket => {
                if (depth == 0) return null;
                depth -= 1;
            },
            .identifier, .period, .asterisk, .question_mark, .keyword_const, .keyword_volatile, .number_literal, .colon => {},
            else => break,
        }
        start -= 1;
        if (depth == 0 and tokens[start].tag == .l_bracket) {
            const before = if (start == 0) Token.Tag.eof else tokens[start - 1].tag;
            if (!typeContinues(before)) break;
        }
    }
    if (tokens[start].tag != .l_bracket) return null;
    const close = matchForward(tokens, start, .l_bracket, .r_bracket) orelse return null;
    if (close != start + 2) return null;
    const length = source[tokens[start + 1].loc.start..tokens[start + 1].loc.end];
    if (!std.mem.eql(u8, length, "_") and !std.mem.eql(u8, length, "1")) return null;
    if (close + 1 >= open) return null;
    const child = source[tokens[close + 1].loc.start..tokens[open - 1].loc.end];
    // One element, a trailing comma allowed.
    var element_end = star - 1;
    if (tokens[element_end - 1].tag == .comma) element_end -= 1;
    if (element_end == open + 1) return null;
    var nest: usize = 0;
    for (tokens[open + 1 .. element_end]) |token| switch (token.tag) {
        .l_paren, .l_bracket, .l_brace => nest += 1,
        .r_paren, .r_bracket, .r_brace => nest -|= 1,
        .comma => if (nest == 0) return null,
        else => {},
    };
    const element = source[tokens[open + 1].loc.start..tokens[element_end - 1].loc.end];
    // The count after the operator.
    var last = star + 2;
    switch (tokens[last].tag) {
        .number_literal, .identifier => while (last + 2 < tokens.len and tokens[last + 1].tag == .period and tokens[last + 2].tag == .identifier) {
            last += 2;
        },
        .l_paren => last = matchForward(tokens, last, .l_paren, .r_paren) orelse return null,
        else => return null,
    }
    switch (tokens[last + 1].tag) {
        .l_paren, .l_bracket, .period => return null,
        else => {},
    }
    return .{
        .start = tokens[start].loc.start,
        .end = tokens[last].loc.end,
        .count = source[tokens[star + 2].loc.start..tokens[last].loc.end],
        .child = child,
        .element = element,
        .close = syntax.lineClose(tokens[element_end - 1].tag),
        .after = last,
    };
}

/// Whether a type goes on before `[` at this token: `[_][4]u8` is one type read from its last
/// `[`, `= [_]u8` starts at it.
fn typeContinues(tag: Token.Tag) bool {
    return switch (tag) {
        .r_bracket, .asterisk, .question_mark => true,
        else => false,
    };
}

fn matchBack(tokens: []const Token, at: usize, open: Token.Tag, close: Token.Tag) ?usize {
    var depth: usize = 0;
    var i = at + 1;
    while (i > 0) {
        i -= 1;
        if (tokens[i].tag == close) depth += 1;
        if (tokens[i].tag == open) {
            depth -= 1;
            if (depth == 0) return i;
        }
    }
    return null;
}

fn matchForward(tokens: []const Token, at: usize, open: Token.Tag, close: Token.Tag) ?usize {
    var depth: usize = 0;
    for (tokens[at..], at..) |token, i| {
        if (token.tag == open) depth += 1;
        if (token.tag == close) {
            depth -= 1;
            if (depth == 0) return i;
        }
        if (token.tag == .eof) return null;
    }
    return null;
}

test "each dropped form is one this release's parser refuses, and its rewrite one it takes" {
    for (std.enums.values(Form)) |form| {
        const sample = form.sample();
        var old = try std.zig.Ast.parse(std.testing.allocator, sample.old, .{ .mode = .zig });
        defer old.deinit(std.testing.allocator);
        try std.testing.expect(old.errors.len != 0);
        var new = try std.zig.Ast.parse(std.testing.allocator, sample.new, .{ .mode = .zig });
        defer new.deinit(std.testing.allocator);
        try std.testing.expectEqual(0, new.errors.len);
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        try std.testing.expectEqualStrings(sample.new, (try repair(arena.allocator(), sample.old)).text);
    }
}

test "array repetition: a one-element literal becomes @splat at its length, through nested types and a field count; any other operand is left by hand, and a pointer to a pointer is no site" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_][2][:0]const u8{
        .{ "const a = [_][4]u8{.{ 1, 2, 3, 4 }} ** n.len;\n", "const a = @as([n.len][4]u8, @splat(.{ 1, 2, 3, 4 }));\n" },
        .{ "var b = [1]?*const u8{null,} ** (2 * k);\n", "var b = @as([(2 * k)]?*const u8, @splat(null));\n" },
        .{ "const c = [_][]const u8{\n    \\\\x\n} ** 3;\n", "const c = @as([3][]const u8, @splat(\\\\x\n));\n" },
        .{ "fn f(p: **u8) void { _ = p; }\n", "fn f(p: **u8) void { _ = p; }\n" },
    };
    for (cases) |case| try std.testing.expectEqualStrings(case[1], (try repair(a, case[0])).text);
    const pattern = try repair(a, "const c = [_]u8{ 1, 2 } ** 3;\n");
    try std.testing.expectEqual(0, pattern.rewritten);
    try std.testing.expectEqual(1, pattern.left.len);
    try std.testing.expectEqual(24, pattern.left[0].offset);
}
