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
    var out = try rewritten(a, source, .{ .start = 0, .end = source.len }, found.edits);
    return .{ .text = try out.toOwnedSliceSentinel(a, 0), .rewritten = found.edits.len, .left = found.left };
}

/// Offsets of a source's bytes, from `start` to `end`.
const Range = struct { start: usize, end: usize };

/// The bytes of `source` in `range` after `edits`, which fall in it in source order, none
/// overlapping.
fn rewritten(a: std.mem.Allocator, source: []const u8, range: Range, edits: []const Report.Edit) error{OutOfMemory}!std.ArrayList(u8) {
    var out: std.ArrayList(u8) = .empty;
    var cursor = range.start;
    for (edits) |edit| {
        try out.appendSlice(a, source[cursor..edit.start]);
        try out.appendSlice(a, edit.text);
        cursor = edit.end;
    }
    try out.appendSlice(a, source[cursor..range.end]);
    return out;
}

/// Every binary `**`: two asterisks with nothing between them after a token that ends an
/// operand, which a pointer to a pointer (`**T`) never follows. The edits are in source order and
/// none overlaps another: a repetition in another's element is rewritten as part of it.
fn arrayRepeats(a: std.mem.Allocator, source: []const u8, tokens: []const Token, edits: *std.ArrayList(Report.Edit), left: *std.ArrayList(Left)) error{OutOfMemory}!void {
    var i: usize = 1;
    while (i + 2 < tokens.len) : (i += 1) {
        if (tokens[i].tag != .asterisk or tokens[i + 1].tag != .asterisk or tokens[i].loc.end != tokens[i + 1].loc.start) continue;
        if (!endsOperand(tokens, i - 1)) continue;
        const site = oneElement(source, tokens, i) orelse {
            try left.append(a, .{ .offset = @intCast(tokens[i].loc.start), .form = .array_repeat });
            continue;
        };
        var outside = edits.items.len;
        while (outside > 0 and edits.items[outside - 1].start >= site.start) outside -= 1;
        const element = try rewritten(a, source, site.element, edits.items[outside..]);
        edits.shrinkRetainingCapacity(outside);
        try edits.append(a, .{ .start = @intCast(site.start), .end = @intCast(site.end), .text = try a.print("@as([{s}]{s}, @splat({s}{s}))", .{ site.count, site.child, element.items, site.close }) });
        i = site.after;
    }
}

/// Whether the token at `last` ends an operand, and does not stand before a type: a `)` that closes
/// a prototype's parameters, a pointer's or a function's `align`, `callconv` and their kin, or a
/// condition, and the `]` of an array's or a pointer's type, end none.
fn endsOperand(tokens: []const Token, last: usize) bool {
    var at = last;
    while (true) switch (tokens[at].tag) {
        .identifier, .number_literal, .string_literal, .char_literal, .r_brace, .period_asterisk => return true,
        .question_mark => return at > 0 and tokens[at - 1].tag == .period,
        .r_paren => {
            const open = matchBack(tokens, at, .l_paren, .r_paren) orelse return true;
            if (open == 0) return true;
            return switch (tokens[open - 1].tag) {
                .keyword_fn, .keyword_align, .keyword_addrspace, .keyword_linksection, .keyword_callconv, .keyword_if, .keyword_while, .keyword_for => false,
                // A function's name, not a call's.
                .identifier => open < 2 or tokens[open - 2].tag != .keyword_fn,
                else => true,
            };
        },
        // An index follows the operand it reads, and is never empty.
        .r_bracket => {
            const open = matchBack(tokens, at, .l_bracket, .r_bracket) orelse return true;
            if (open == 0 or open + 1 == at) return false;
            at = open - 1;
        },
        else => return false,
    };
}

const Site = struct { start: usize, end: usize, count: []const u8, child: []const u8, element: Range, close: []const u8, after: usize };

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
        .element = .{ .start = tokens[open + 1].loc.start, .end = tokens[element_end - 1].loc.end },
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
        .{ "const d = [_][2]u8{[_]u8{0} ** 2} ** 3;\n", "const d = @as([3][2]u8, @splat(@as([2]u8, @splat(0))));\n" },
        .{ "fn f(p: **u8) void { _ = p; }\n", "fn f(p: **u8) void { _ = p; }\n" },
    };
    for (cases) |case| try std.testing.expectEqualStrings(case[1], (try repair(a, case[0])).text);
    const pattern = try repair(a, "const c = [_]u8{ 1, 2 } ** 3;\n");
    try std.testing.expectEqual(0, pattern.rewritten);
    try std.testing.expectEqual(1, pattern.left.len);
    try std.testing.expectEqual(24, pattern.left[0].offset);
}

test "array repetition: a pointer to a pointer after a type's bracket, a prototype's parenthesis or a condition's is no site; an index, a call and a group before the operator are operands" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][:0]const u8{
        "fn f(list: []**u8) **u8 { return list[0]; }\n",
        "const F = *const fn (a: [3]**u8, b: [*:0]**u8) callconv(.c) **u8;\n",
        "extern fn g(p: *align(4) **u8) [2][n]**u8;\n",
        "fn h(comptime b: bool) if (b) **u8 else *u8 {}\n",
    }) |source| {
        const found = try repair(a, source);
        try std.testing.expectEqual(0, found.rewritten);
        try std.testing.expectEqual(0, found.left.len);
    }
    for ([_][:0]const u8{
        "const b = a[0] ** 2;\n",
        "const b = f(a) ** 2;\n",
        "const b = (a) ** 2;\n",
        "const b = a.*[0][1..] ** 2;\n",
        "const b = @as([1]u8, a) ** 2;\n",
    }) |source| try std.testing.expectEqual(1, (try repair(a, source)).left.len);
}
