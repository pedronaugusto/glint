//! The line of source a finding is at, with its place marked under it, as Zig's own errors show one:
//!
//!     cache.store(key, value) catch {};
//!                             ^~~~~
//!
//! The line's indentation is left out, a tab is one space, and a long line is cut around the place.
//! What a terminal would obey or not show (a control character, a mark that turns the direction of
//! text, bytes that are no UTF-8) is a `?`: the source is the checked repository's.
const std = @import("std");
const Writer = std.Io.Writer;

/// The most bytes of a line that are shown, and how many of them stand before the place where the
/// line is cut there.
const shown_bytes = 160;
const before_bytes = 60;

/// Writes `line` and the marks of its bytes from `at` to `end`, each line after four spaces; at least
/// one mark, and none past the line's end. Nothing for a line with nothing on it.
pub fn write(writer: *Writer, line: []const u8, at: usize, end: usize, colour: bool) Writer.Error!void {
    const place = @min(at, line.len);
    const text = std.mem.findNone(u8, line, " \t") orelse return;
    var from = @min(text, place);
    if (place - from > before_bytes and line.len - from > shown_bytes) from = boundary(line, place - before_bytes);
    const to = if (line.len - from > shown_bytes) boundary(line, from + shown_bytes) else line.len;
    const cut_before = from > text;
    try writer.writeAll(if (cut_before) "    ..." else "    ");
    const before = try plain(writer, line[from..@max(place, from)]);
    const marked = try plain(writer, line[place..std.math.clamp(end, place, to)]);
    _ = try plain(writer, line[std.math.clamp(end, place, to)..to]);
    try writer.writeAll(if (to < line.len) "...\n" else "\n");
    try writer.splatByteAll(' ', 4 + before + @as(usize, if (cut_before) 3 else 0));
    if (colour) try writer.writeAll(Colour.mark);
    try writer.writeByte('^');
    try writer.splatByteAll('~', marked -| 1);
    if (colour) try writer.writeAll(Colour.none);
    try writer.writeByte('\n');
}

/// What a terminal is told, where a caller asks for colour.
pub const Colour = struct {
    pub const none = "\x1b[0m";
    pub const place = "\x1b[1m";
    pub const fails = "\x1b[1;31m";
    pub const reports = "\x1b[1;33m";
    const mark = "\x1b[32m";
};

/// The first place from `at` on where a character of `line` starts, or its end.
fn boundary(line: []const u8, at: usize) usize {
    var i = at;
    while (i < line.len and line[i] & 0xC0 == 0x80) i += 1;
    return i;
}

/// Writes `text` as a terminal shows it, each character one column, and answers how many.
fn plain(writer: *Writer, text: []const u8) Writer.Error!usize {
    var columns: usize = 0;
    var i: usize = 0;
    while (i < text.len) : (columns += 1) {
        const character = characterAt(text[i..]) orelse {
            try writer.writeByte('?');
            i += 1;
            continue;
        };
        const bytes = text[i..][0 .. std.unicode.utf8CodepointSequenceLength(character) catch 1];
        try writer.writeAll(if (character == '\t') " " else if (hidden(character)) "?" else bytes);
        i += bytes.len;
    }
    return columns;
}

/// The character `text` starts with; null where its first bytes are none.
fn characterAt(text: []const u8) ?u21 {
    const length = std.unicode.utf8ByteSequenceLength(text[0]) catch return null;
    if (length > text.len) return null;
    return switch (length) {
        1 => text[0],
        2 => std.unicode.utf8Decode2(text[0..2].*) catch null,
        3 => std.unicode.utf8Decode3(text[0..3].*) catch null,
        4 => std.unicode.utf8Decode4(text[0..4].*) catch null,
        else => unreachable, // unreachable: a sequence has 1 to 4 bytes
    };
}

/// Whether a terminal obeys `character` or shows other text than the source has.
fn hidden(character: u21) bool {
    return switch (character) {
        0...0x1F, 0x7F...0x9F, 0x200B...0x200F, 0x2028...0x202E, 0x2060...0x2069, 0xFEFF => true,
        else => false,
    };
}

fn many(comptime byte: u8, comptime n: usize) *const [n]u8 {
    return &@as([n]u8, @splat(byte));
}

fn expectShown(expected: []const u8, line: []const u8, at: usize, end: usize) !void {
    var buffer: [1024]u8 = undefined;
    var writer: Writer = .fixed(&buffer);
    try write(&writer, line, at, end, false);
    try std.testing.expectEqualStrings(expected, writer.buffered());
}

test "source line: the place is marked under the line, its indentation left out" {
    try expectShown("    store(k) catch {};\n             ^~~~~\n", "    store(k) catch {};", 13, 18);
    try expectShown("    a b\n      ^\n", "\t\ta b", 4, 4);
    // Past the line's end: a finding of several lines, and one after its last byte.
    try expectShown("    fn f() void {\n    ^~~~~~~~~~~~~\n", "fn f() void {", 0, 400);
    try expectShown("    ab\n      ^\n", "ab", 2, 2);
    try expectShown("", "   \t", 1, 2);
    // A place in the indentation keeps it.
    try expectShown("      a\n    ^\n", "  a", 0, 0);
}

test "source line: a character is one column, and what a terminal would obey is not sent to it" {
    try expectShown("    \"é\" + x\n          ^\n", "\"é\" + x", 7, 8);
    try expectShown("    a? b\n       ^\n", "a\x1b b", 3, 4);
    try expectShown("    a? b\n       ^\n", "a\u{202E} b", 5, 6);
    try expectShown("    a?? b\n        ^\n", "a\xff\xc3 b", 4, 5);
}

test "source line: a long line is cut around its place, at a whole character" {
    const line = many('x', 99) ++ "é" ++ many('y', 300);
    try expectShown("    ..." ++ many('y', 60) ++ "z" ++ many('y', 99) ++ "...\n" ++ many(' ', 67) ++ "^\n", many('x', 100) ++ many('y', 60) ++ "z" ++ many('y', 300), 160, 161);
    // The cut falls inside `é`: it starts after it.
    try expectShown("    ..." ++ many('y', 59) ++ "y" ++ many('y', 100) ++ "...\n" ++ many(' ', 66) ++ "^\n", line, 160, 161);
    // A mark goes no further than what is shown.
    try expectShown("    " ++ many('x', 160) ++ "...\n    ^" ++ many('~', 159) ++ "\n", many('x', 200), 0, 200);
}

test "source line: any bytes at any place are shown in two lines, with no control character" {
    var random: std.Random.DefaultPrng = .init(17);
    for (0..2000) |_| {
        var bytes: [300]u8 = undefined;
        const line = bytes[0..random.random().uintLessThan(usize, bytes.len)];
        for (line) |*byte| byte.* = while (true) {
            const one = random.random().int(u8);
            if (one != '\n') break one;
        } else unreachable; // unreachable: the loop ends only in its break
        const at = random.random().uintAtMost(usize, line.len);
        var buffer: [4096]u8 = undefined;
        var writer: Writer = .fixed(&buffer);
        try write(&writer, line, at, at + random.random().uintLessThan(usize, 400), false);
        for (writer.buffered()) |byte| try std.testing.expect(byte == '\n' or (byte >= ' ' and byte != 0x7F));
        try std.testing.expect(std.unicode.utf8ValidateSlice(writer.buffered()));
        try std.testing.expectEqual(@as(usize, if (writer.buffered().len == 0) 0 else 2), std.mem.countScalar(u8, writer.buffered(), '\n'));
    }
}
