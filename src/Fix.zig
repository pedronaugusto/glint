//! The fixes a run's findings carry, applied: each a set of edits of one file's bytes where the
//! answer follows from the site alone. A suppression a rule that ran met no site under loses that
//! rule, and goes where it names none left. No fix writes a suppression a site did not already
//! have: a reason is the author's to state.
const std = @import("std");
const aegis = @import("aegis");
const airlock = @import("airlock");
const Project = @import("Project.zig");
const File = @import("File.zig");
const Report = @import("Report.zig");
const Suppression = @import("Suppression.zig");
const syntax = @import("syntax.zig");

/// A file's bytes after its fixes, how many edits made them, and how many sites they fix (a
/// fix may be several edits: Z034's two parentheses).
pub const Changed = struct { file: Project.FileId, bytes: []const u8, edits: usize, sites: usize = 0 };

/// A rule's fix, copied into the report's storage.
pub fn copy(a: std.mem.Allocator, fix: []const Report.Edit) std.mem.Allocator.Error![]const Report.Edit {
    const out = try a.alloc(Report.Edit, fix.len);
    for (fix, out) |e, *o| o.* = .{ .start = e.start, .end = e.end, .text = try a.dupe(u8, e.text), .nests = e.nests };
    return out;
}

/// Each file a run's fixes change, with its bytes after them: every finding's fix, and each rule
/// dropped from a suppression it met no site under (the suppression gone where none is left). A fix
/// is made whole or not at all: of two that overlap the first in the file is made, and the other
/// is the next run's. An edit two findings share is made once. A private import whose last use
/// they rewrite goes with them. An edit outside its file's bytes is no edit glint makes: `InvalidEdit`.
pub fn apply(a: std.mem.Allocator, project: *const Project, report: *const Report) error{ OutOfMemory, InvalidEdit }![]const Changed {
    var by_file: std.array_hash_map.Auto(Project.FileId, std.ArrayList([]const Report.Edit)) = .empty;
    for ([_][]const Report.Diagnostic{ report.diagnostics, report.known.findings }) |findings| for (findings) |d| {
        if (d.fix.len == 0) continue;
        const entry = try by_file.getOrPut(a, d.span.file);
        if (!entry.found_existing) entry.value_ptr.* = .empty;
        try entry.value_ptr.append(a, d.fix);
    };
    // A suppression a rule that ran met no site under (`Report.stale`): that rule dropped from
    // it, its reason kept, and the comment gone where it names no rule left.
    var stale: std.array_hash_map.Auto(struct { Project.FileId, u32, u32 }, std.ArrayList([]const u8)) = .empty;
    for (report.stale) |entry| {
        const slot = try stale.getOrPut(a, .{ entry.span.file, entry.span.start, entry.span.end });
        if (!slot.found_existing) slot.value_ptr.* = .empty;
        try slot.value_ptr.append(a, entry.name);
    }
    for (stale.keys(), stale.values()) |at, names| {
        const kept = (try staleSuppression(a, project.at(at[0]).file, at[1], at[2], names.items)) orelse continue;
        const slot = try by_file.getOrPut(a, at[0]);
        if (!slot.found_existing) slot.value_ptr.* = .empty;
        try slot.value_ptr.append(a, try a.dupe(Report.Edit, &.{kept}));
    }
    var out: std.ArrayList(Changed) = .empty;
    for (by_file.keys(), by_file.values()) |file, *fixes| {
        const source = project.at(file).file.source;
        const made = try together(a, source.len, fixes.items);
        const result = try edit(a, source, made.edits);
        const unused = try importsLeftUnused(a, source, result.bytes);
        const left = try edit(a, result.bytes, unused);
        try out.append(a, .{ .file = file, .bytes = left.bytes, .edits = result.made + left.made, .sites = made.fixes });
    }
    return out.items;
}

/// The edits of a file's `fixes` that are made together, in order, and how many fixes they are:
/// each fix, by where its first edit starts, whose every edit overlaps none taken before it. Half
/// a fix (a call renamed, its arguments as they were) is not what its finding answers. An edit
/// already taken is shared, and overlaps nothing.
fn together(a: std.mem.Allocator, length: usize, fixes: [][]const Report.Edit) error{ OutOfMemory, InvalidEdit }!struct { edits: []Report.Edit, fixes: usize } {
    std.mem.sort([]const Report.Edit, fixes, {}, opensEarlier);
    var edits: std.ArrayList(Report.Edit) = .empty;
    var whole: usize = 0;
    for (fixes) |fix| {
        for (fix) |e| if (e.start > e.end or e.end > length) return error.InvalidEdit;
        const fits = for (fix) |e| {
            if (overlaps(edits.items, e)) break false;
        } else true;
        if (!fits) continue;
        for (fix) |e| {
            // After those that start and end where it does: insertions at one offset keep their order.
            const at = std.sort.partitionPoint(Report.Edit, edits.items, e, notAfter);
            if (!e.nests and taken(edits.items[0..at], e)) continue;
            try edits.insert(a, at, e);
        }
        whole += 1;
    }
    return .{ .edits = edits.items, .fixes = whole };
}

/// Whether `e` is among `edits`, whose last are those that start and end where it does.
fn taken(edits: []const Report.Edit, e: Report.Edit) bool {
    var at = edits.len;
    while (at > 0) {
        at -= 1;
        if (edits[at].start != e.start or edits[at].end != e.end) return false;
        if (std.mem.eql(u8, edits[at].text, e.text)) return true;
    }
    return false;
}

/// Whether `e` overlaps one of `made`, which are in order and overlap none of each other, and is
/// not that edit itself. An insertion overlaps only what it falls strictly inside.
fn overlaps(made: []const Report.Edit, e: Report.Edit) bool {
    const next = std.sort.partitionPoint(Report.Edit, made, e.start, endsBy);
    if (next == made.len) return false;
    const met = made[next];
    return met.start < e.end and !(met.start == e.start and met.end == e.end and std.mem.eql(u8, met.text, e.text));
}

fn endsBy(offset: u32, e: Report.Edit) bool {
    return e.end <= offset;
}

fn notAfter(e: Report.Edit, other: Report.Edit) bool {
    return !earlier({}, e, other);
}

fn opensEarlier(_: void, x: []const Report.Edit, y: []const Report.Edit) bool {
    return earlier({}, opening(x), opening(y));
}

/// The edit of a fix that comes first in its file.
fn opening(fix: []const Report.Edit) Report.Edit {
    var first = fix[0];
    for (fix[1..]) |e| if (earlier({}, e, first)) {
        first = e;
    };
    return first;
}

/// What `write` fails with; the file is then as it was.
pub const WriteError = std.Io.Dir.RealPathFileAllocError || std.Io.File.OpenError || aegis.own.ReadOpenedError || airlock.WriteFileError;

/// Puts `fixed` in place of the file at `name`, from the working directory, whole: it is written
/// beside it, synced and renamed over it with the file's permissions, so a write that fails or a
/// machine that stops leaves one of the two. False, and the file left, where it holds other bytes
/// than `source`, which the fix was made from.
pub fn write(a: std.mem.Allocator, io: std.Io, name: []const u8, source: []const u8, fixed: []const u8) WriteError!bool {
    const cwd = std.Io.Dir.cwd();
    // The file a link leads to is replaced, never the link.
    const path = try cwd.realPathFileAlloc(io, name, a);
    defer a.free(path);
    {
        // Opened to be written: a file this process may not write is not replaced either.
        const file = try cwd.openFile(io, path, .{ .mode = .read_write });
        defer file.close(io);
        const bytes = aegis.own.readOpened(io, file, a, .fromRaw(source.len)) catch |err| switch (err) {
            error.StreamTooLong => return false,
            else => |e| return e,
        };
        defer a.free(bytes);
        if (!std.mem.eql(u8, bytes, source)) return false;
    }
    var pending = try airlock.create(io, cwd, path, .{});
    defer pending.discard(io);
    try pending.file().writePositionalAll(io, fixed, 0);
    if (pending.commit(io, .{})) |_| {} else |err| switch (err) {
        // The file holds the fix; its name's sync failed, or a cancel came then, which is the
        // caller's to meet at its next wait.
        error.PublishedNotDurable => if (pending.cause()) |behind| {
            if (behind == error.Canceled) io.recancel();
        },
        else => |e| return e,
    }
    return true;
}

/// A file's bytes after `edits`, and how many of them were made.
pub const Edited = struct { bytes: []const u8, made: usize };

/// `source` after `edits`, the one way glint edits a file's bytes: a finding's fix (`apply`), or
/// any host's edits made through glint (preflight's coverage instrumentation). The edits are
/// sorted in place by where they start, then end, keeping their order where both are the same:
/// insertions at one offset are made in the order given. Overlapping edits keep the first; an
/// edit the one before repeats is made once, unless it `nests`. An edit outside `source` is
/// none: `InvalidEdit`.
pub fn edit(a: std.mem.Allocator, source: []const u8, edits: []Report.Edit) error{ OutOfMemory, InvalidEdit }!Edited {
    std.mem.sort(Report.Edit, edits, {}, earlier);
    var bytes: std.ArrayList(u8) = .empty;
    var at: u32 = 0;
    var made: usize = 0;
    var last: ?Report.Edit = null;
    for (edits) |e| {
        if (last) |l| if (!e.nests and l.start == e.start and l.end == e.end and std.mem.eql(u8, l.text, e.text)) continue;
        if (e.start < at) continue;
        if (e.start > e.end or e.start > source.len or e.end > source.len) return error.InvalidEdit;
        try bytes.appendSlice(a, source[at..e.start]);
        try bytes.appendSlice(a, e.text);
        at = e.end;
        last = e;
        made += 1;
    }
    if (at > source.len) return error.InvalidEdit;
    try bytes.appendSlice(a, source[at..]);
    return .{ .bytes = bytes.items, .made = made };
}

/// The removal, from `fixed`, of each private file-level `const x = @import(...)` whose last use the
/// edits that made it of `source` rewrote: Zig refuses an unused one, and no finding's own fix can
/// tell, as another's may hold the last use. A use is the name spelled anywhere but the declaration,
/// as an identifier or a whole string (`@field`), so one kept is allowed and one lost is not; an
/// import `source` did not use is another rule's finding. None where `fixed` does not parse
/// or is past a file's budget.
fn importsLeftUnused(a: std.mem.Allocator, source: [:0]const u8, fixed: []const u8) error{OutOfMemory}![]Report.Edit {
    var out: std.ArrayList(Report.Edit) = .empty;
    const tree = try File.parse(a, try a.dupeSentinel(u8, fixed, 0), .zig) orelse return out.items;
    if (tree.errors.len != 0) return out.items;
    for (tree.rootDecls()) |node| {
        const variable = tree.fullVarDecl(node) orelse continue;
        if (variable.visib_token != null or variable.extern_export_token != null) continue;
        const init = variable.ast.init_node.unwrap() orelse continue;
        if (!syntax.isBuiltin(&tree, init, "@import")) continue;
        const name = tree.tokenSlice(variable.ast.mut_token + 1);
        // The declaration spells its name once, and once more where the module is named the same.
        const own: usize = if (std.mem.eql(u8, unquoted(name), importName(&tree, init))) 2 else 1;
        if (spellings(tree.source, name) != own or spellings(source, name) <= own) continue;
        try out.append(a, wholeLine(&tree, node));
    }
    return out.items;
}

/// What `init`, an `@import(...)`, names between its quotes.
fn importName(tree: *const std.zig.Ast, init: std.zig.Ast.Node.Index) []const u8 {
    return unquoted(tree.tokenSlice(tree.nodeMainToken(init) + 2));
}

/// How many tokens of `source` spell `name`: an identifier, quoted or not, or a whole string
/// (`@field(@This(), "name")`). A comment's words are none.
fn spellings(source: [:0]const u8, name: []const u8) usize {
    const bare = unquoted(name);
    var lexer: std.zig.Tokenizer = .init(source);
    var count: usize = 0;
    while (true) {
        const token = lexer.next();
        switch (token.tag) {
            .eof => return count,
            .identifier, .string_literal => if (std.mem.eql(u8, unquoted(source[token.loc.start..token.loc.end]), bare)) {
                count += 1;
            },
            else => {},
        }
    }
}

/// What a name or a string's quotes hold: `@"x"` and `"x"` as `x`; a bare name as it is.
fn unquoted(text: []const u8) []const u8 {
    const opened = std.mem.cutPrefix(u8, std.mem.cutPrefix(u8, text, "@") orelse text, "\"") orelse return text;
    return std.mem.cutSuffix(u8, opened, "\"") orelse text;
}

/// The edit removing a file-level declaration and its doc comment, which would document what
/// follows: their lines, newline included, where these hold nothing else; else their own tokens.
fn wholeLine(tree: *const std.zig.Ast, node: std.zig.Ast.Node.Index) Report.Edit {
    const bytes = tree.source;
    var first = tree.firstToken(node);
    while (first > 0 and tree.tokenTag(first - 1) == .doc_comment) first -= 1;
    var start = tree.tokenToSpan(first).start;
    // The `;` after a variable declaration is its last token's next.
    var end = tree.tokenToSpan(tree.lastToken(node) + 1).end;
    var line_start = start;
    while (line_start > 0 and (bytes[line_start - 1] == ' ' or bytes[line_start - 1] == '\t')) line_start -= 1;
    var line_end = end;
    while (line_end < bytes.len and (bytes[line_end] == ' ' or bytes[line_end] == '\t')) line_end += 1;
    if ((line_start == 0 or bytes[line_start - 1] == '\n') and (line_end == bytes.len or bytes[line_end] == '\n')) {
        start = line_start;
        end = if (line_end < bytes.len) line_end + 1 else line_end;
    }
    return .{ .start = start, .end = end, .text = "" };
}

/// A suppression without the rules `stale` names, which suppress nothing under it: the rest with
/// its reason, or its removal where none is left.
fn staleSuppression(a: std.mem.Allocator, file: *const File, start: u32, end: u32, stale: []const []const u8) std.mem.Allocator.Error!?Report.Edit {
    const text = spanned(file, start, end) orelse return null;
    const after = std.mem.cutPrefix(u8, text, Suppression.opening) orelse return null;
    const listed, const why = std.mem.cut(u8, after, " -- ") orelse return null;
    var kept: std.ArrayList(u8) = .empty;
    var each = std.mem.tokenizeAny(u8, listed, ", \t");
    while (each.next()) |name| {
        const gone = for (stale) |one| {
            if (std.mem.eql(u8, one, name)) break true;
        } else false;
        if (gone) continue;
        if (kept.items.len != 0) try kept.appendSlice(a, ", ");
        try kept.appendSlice(a, name);
    }
    if (kept.items.len == 0) return removal(file, start, end);
    return .{ .start = start, .end = end, .text = try a.print(Suppression.opening ++ "{s} -- {s}", .{ kept.items, why }) };
}

/// A span's bytes of `file`; null for a span outside them.
fn spanned(file: *const File, start: u32, end: u32) ?[]const u8 {
    if (start > end or end > file.source.len) return null;
    return file.source[start..end];
}

fn earlier(_: void, x: Report.Edit, y: Report.Edit) bool {
    return if (x.start != y.start) x.start < y.start else x.end < y.end;
}

/// The edit that removes a comment: its whole line when it stands alone, else the comment and
/// the spaces before it.
fn removal(file: *const File, start: u32, end: u32) ?Report.Edit {
    const source = file.source;
    if (start > end or start > source.len or end > source.len) return null;
    const line = file.line(start);
    const line_start = file.lines[line];
    const whole = aegis.int.cast(u32, source.len) catch return null;
    const line_end = if (line + 1 < file.lines.len) file.lines[line + 1] else whole;
    if (line_start > start or line_end < end or line_end > source.len) return null;
    if (std.mem.trim(u8, source[line_start..start], " \t").len == 0 and std.mem.trim(u8, source[end..line_end], " \t\r\n").len == 0) {
        return .{ .start = line_start, .end = line_end, .text = "" };
    }
    var from = start;
    while (from > line_start and from <= source.len and (source[from - 1] == ' ' or source[from - 1] == '\t')) from -= 1;
    return .{ .start = from, .end = end, .text = "" };
}

test "edits are made in order of where they start and end, insertions at one offset as given, the first of two that overlap" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Two insertions at 2 stay in the order given; the replacement of 4..5 comes after the
    // insertion at 4; 4..6 overlaps it and is dropped; a repeat of an edit is made once, but a
    // nesting one each time.
    var edits = [_]Report.Edit{
        .{ .start = 4, .end = 5, .text = "E" },
        .{ .start = 2, .end = 2, .text = "<" },
        .{ .start = 2, .end = 2, .text = "{" },
        .{ .start = 4, .end = 4, .text = "^" },
        .{ .start = 4, .end = 6, .text = "X" },
        .{ .start = 0, .end = 0, .text = "(" },
        .{ .start = 0, .end = 0, .text = "(" },
        .{ .start = 6, .end = 6, .text = ")", .nests = true },
        .{ .start = 6, .end = 6, .text = ")", .nests = true },
    };
    const result = try edit(a, "abcdef", &edits);
    try std.testing.expectEqualStrings("(ab<{cd^Ef))", result.bytes);
    try std.testing.expectEqual(@as(usize, 7), result.made);
    var outside = [_]Report.Edit{.{ .start = 3, .end = 9, .text = "" }};
    try std.testing.expectError(error.InvalidEdit, edit(a, "abcdef", &outside));
    var backwards = [_]Report.Edit{.{ .start = 3, .end = 2, .text = "" }};
    try std.testing.expectError(error.InvalidEdit, edit(a, "abcdef", &backwards));
}

test "a fix is made whole or not at all: the first in the file of two that overlap, one that only touches it, and an edit two share" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Brackets around 4..6, which the replacement of 4..9 holds; the rename the replacement comes
    // with starts first. The insertion at 9 touches it, and the last fix shares its rename.
    var fixes = [_][]const Report.Edit{
        &.{ .{ .start = 4, .end = 4, .text = "(", .nests = true }, .{ .start = 6, .end = 6, .text = ")", .nests = true } },
        &.{ .{ .start = 0, .end = 3, .text = "ABC" }, .{ .start = 4, .end = 9, .text = "X" } },
        &.{.{ .start = 9, .end = 9, .text = "!" }},
        &.{ .{ .start = 0, .end = 3, .text = "ABC" }, .{ .start = 10, .end = 11, .text = "K" } },
    };
    const made = try together(a, 11, &fixes);
    try std.testing.expectEqual(3, made.fixes);
    try std.testing.expectEqualStrings("ABCdX!jK", (try edit(a, "abcdefghijk", made.edits)).bytes);
    // Three fixes that each begin with an insertion at one place, two of them the same one with
    // another's between: each is made once.
    var imports = [_][]const Report.Edit{
        &.{ .{ .start = 0, .end = 0, .text = "A" }, .{ .start = 2, .end = 3, .text = "x" } },
        &.{ .{ .start = 0, .end = 0, .text = "B" }, .{ .start = 4, .end = 5, .text = "y" } },
        &.{ .{ .start = 0, .end = 0, .text = "A" }, .{ .start = 6, .end = 7, .text = "z" } },
    };
    const shared = try together(a, 8, &imports);
    try std.testing.expectEqual(3, shared.fixes);
    try std.testing.expectEqualStrings("ABabxdyfzh", (try edit(a, "abcdefgh", shared.edits)).bytes);
    var outside = [_][]const Report.Edit{&.{.{ .start = 3, .end = 12, .text = "" }}};
    try std.testing.expectError(error.InvalidEdit, together(a, 11, &outside));
}
