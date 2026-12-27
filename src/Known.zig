//! Known findings: a package that takes glint up with findings in it lists them in a file
//! (`known` in glint.json), and they fail nothing. The list only shrinks: an entry whose finding is gone
//! fails the run until it leaves the file, and nothing adds one but a person. An entry is matched by its
//! rule, its file and the line of code, so it holds where the lines above it move.
const std = @import("std");
const Report = @import("Report.zig");
const Project = @import("Project.zig");
const Places = @import("Places.zig");
const packagePath = @import("Rule.zig").packagePath;
const Allocator = std.mem.Allocator;

/// The findings of one rule on one line of code of a file, however often the file has that line.
pub const Entry = struct {
    rule: []const u8,
    /// From the package's directory, `/` between its parts.
    file: []const u8,
    /// The line the finding is on, without its indentation (`codeOf`).
    code: []const u8,
    count: u32 = 1,

    /// What an entry is found by, on `a`: no part holds a line's end.
    pub fn key(entry: Entry, a: Allocator) error{OutOfMemory}![]const u8 {
        return std.mem.join(a, "\n", &.{ entry.rule, entry.file, entry.code });
    }
};

const Document = struct { findings: []const Entry };

/// What is wrong with a file of known findings.
pub const Problem = struct { line: u64 = 0, column: u64 = 0, why: []const u8 = "" };

/// The entries `bytes` holds, on `a`, each file by the one name it has in the package, however a person
/// wrote it (`./src/a.zig`, `src\a.zig`). `problem` says why there are none.
pub fn parse(a: Allocator, bytes: []const u8, problem: *Problem) error{ OutOfMemory, InvalidKnown }![]const Entry {
    var scanner: std.json.Scanner = .initCompleteInput(a, bytes);
    var at: std.json.Diagnostics = .{};
    scanner.enableDiagnostics(&at);
    const document = std.json.parseFromTokenSourceLeaky(Document, a, &scanner, .{ .allocate = .alloc_always }) catch |err| {
        problem.* = .{ .line = at.getLine(), .column = at.getColumn(), .why = switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.UnknownField => "a key an entry does not have: it has `rule`, `file`, `code` and `count`",
            error.DuplicateField => "a key given twice",
            error.MissingField => "an entry needs its `rule`, its `file` and its line of `code`",
            else => "not the JSON glint reads",
        } };
        return error.InvalidKnown;
    };
    const entries = try a.dupe(Entry, document.findings);
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    for (entries) |*entry| {
        entry.file = try packagePath(a, entry.file);
        if (entry.rule.len == 0 or entry.file.len == 0 or entry.count == 0) problem.why = try a.print("the entry of `{s}` in `{s}` needs a rule, a file and a count over 0", .{ entry.rule, entry.file });
        if ((try seen.getOrPut(a, try entry.key(a))).found_existing) problem.why = try a.print("`{s}` in `{s}` has two entries of one line: give one, with their count", .{ entry.rule, entry.file });
        if (problem.why.len != 0) return error.InvalidKnown;
    }
    return entries;
}

/// The file `parse` reads: an entry a line, in order, so that a change to it reads as one.
pub fn write(writer: *std.Io.Writer, entries: []const Entry) std.Io.Writer.Error!void {
    try writer.writeAll("{\n  \"findings\": [");
    for (entries, 0..) |entry, i| {
        try writer.writeAll(if (i == 0) "\n    {" else ",\n    {");
        inline for (.{ "rule", "file", "code" }, .{ "", ", ", ", " }) |name, before| {
            try writer.writeAll(before ++ "\"" ++ name ++ "\": ");
            try std.json.Stringify.value(@field(entry, name), .{}, writer);
        }
        if (entry.count != 1) try writer.print(", \"count\": {d}", .{entry.count});
        try writer.writeByte('}');
    }
    try writer.writeAll(if (entries.len == 0) "]\n}\n" else "\n  ]\n}\n");
}

/// The line of code at `start` of `file`, without its indentation; a byte that is no text is U+FFFD.
pub fn codeOf(a: Allocator, project: *const Project, file: Project.FileId, start: u32) error{OutOfMemory}![]const u8 {
    const source = project.at(file).file;
    const text = std.mem.trim(u8, source.lineBytes(source.line(start)).text, " \t");
    return if (std.unicode.utf8ValidateSlice(text)) text else a.print("{f}", .{std.unicode.fmtUtf8(text)});
}

/// The entries that hold `findings`, in order, on `a`: each site once, whatever words each system gives
/// it. A finding outside the directory `places` are from has none.
pub fn of(a: Allocator, project: *const Project, places: *const Places, findings: []const Report.Diagnostic) error{OutOfMemory}![]const Entry {
    var entries: std.array_hash_map.String(Entry) = .empty;
    var sites: std.StringHashMapUnmanaged(void) = .empty;
    for (findings) |found| {
        const path = try places.pathOf(a, project.at(found.span.file).input.place()) orelse continue;
        if ((try sites.getOrPut(a, try a.print("{s}\n{s}\n{d}", .{ found.name, path, found.span.start }))).found_existing) continue;
        const entry: Entry = .{ .rule = found.name, .file = path, .code = try codeOf(a, project, found.span.file, found.span.start) };
        const slot = try entries.getOrPutValue(a, try entry.key(a), entry);
        if (slot.found_existing) slot.value_ptr.count += 1;
    }
    std.mem.sort(Entry, entries.values(), {}, struct {
        fn less(_: void, x: Entry, y: Entry) bool {
            for ([_][2][]const u8{ .{ x.file, y.file }, .{ x.rule, y.rule }, .{ x.code, y.code } }) |pair| switch (std.mem.order(u8, pair[0], pair[1])) {
                .lt => return true,
                .gt => return false,
                .eq => {},
            };
            return false;
        }
    }.less);
    return entries.values();
}

/// `entries` without what `gone` says is not there, on `a`.
pub fn without(a: Allocator, entries: []const Entry, gone: []const Report.Known.Gone) error{OutOfMemory}![]const Entry {
    var left: std.StringHashMapUnmanaged(u32) = .empty;
    for (gone) |entry| try left.put(a, try (Entry{ .rule = entry.rule, .file = entry.file, .code = entry.code }).key(a), entry.there);
    var kept: std.ArrayList(Entry) = .empty;
    for (entries) |entry| {
        const count = left.get(try entry.key(a)) orelse entry.count;
        if (count != 0) try kept.append(a, .{ .rule = entry.rule, .file = entry.file, .code = entry.code, .count = count });
    }
    return kept.items;
}

/// Judges the entries of files the run did not read (`Report.Known.unread`, into `entries`): gone where
/// the file is not under `directory` any more, or where the run was of every file the lint checks
/// (`whole`). Any that is makes the run incomplete, as one the run judged does.
pub fn settle(report: *Report, io: std.Io, directory: std.Io.Dir, entries: []const Entry, whole: bool) (std.Io.Dir.AccessError || error{OutOfMemory})!void {
    const a = report.arena.allocator();
    var gone: std.ArrayList(Report.Known.Gone) = .empty;
    try gone.appendSlice(a, report.known.gone);
    for (report.known.unread) |index| {
        const entry = entries[index];
        const there = !whole and if (directory.access(io, entry.file, .{})) |_| true else |err| switch (err) {
            error.FileNotFound => false,
            else => return err,
        };
        if (there) continue;
        try gone.append(a, .{ .rule = try a.dupe(u8, entry.rule), .file = try a.dupe(u8, entry.file), .code = try a.dupe(u8, entry.code), .count = entry.count, .there = 0 });
        report.complete = false;
    }
    report.known.gone = gone.items;
}

test "known findings: the file is read back as it was written, and what it cannot hold is refused with its place" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const entries = [_]Entry{ .{ .rule = "Z026", .file = "src/a.zig", .code = "f() catch {}; // \"why\"", .count = 2 }, .{ .rule = "P007", .file = "src/b.zig", .code = "asm volatile (\"nop\");" } };
    var out: std.Io.Writer.Allocating = .init(a);
    try write(&out.writer, &entries);
    try std.testing.expectEqualStrings(
        \\{
        \\  "findings": [
        \\    {"rule": "Z026", "file": "src/a.zig", "code": "f() catch {}; // \"why\"", "count": 2},
        \\    {"rule": "P007", "file": "src/b.zig", "code": "asm volatile (\"nop\");"}
        \\  ]
        \\}
        \\
    , out.written());
    var problem: Problem = .{};
    const back = try parse(a, out.written(), &problem);
    try std.testing.expectEqual(2, back.len);
    for (entries, back) |entry, read| try std.testing.expectEqualDeep(entry, read);
    // One that is gone leaves it, and one of which fewer are there keeps the others.
    const less = try without(a, back, &.{.{ .rule = "Z026", .file = "src/a.zig", .code = entries[0].code, .count = 2, .there = 1 }});
    try std.testing.expectEqual(2, less.len);
    try std.testing.expectEqual(1, less[0].count);
    const none = try without(a, less, &.{ .{ .rule = "Z026", .file = "src/a.zig", .code = entries[0].code, .count = 1, .there = 0 }, .{ .rule = "P007", .file = "src/b.zig", .code = entries[1].code, .count = 1, .there = 0 } });
    try std.testing.expectEqual(0, none.len);
    // One name for a file, however its entry was written: two of one line are then two of one entry.
    const spelled = try parse(a, "{\"findings\": [{\"rule\": \"Z026\", \"file\": \"./src/part/../a.zig\", \"code\": \"x\"}, {\"rule\": \"Z026\", \"file\": \"src\\\\b.zig\", \"code\": \"x\"}]}", &problem);
    for ([_][]const u8{ "src/a.zig", "src/b.zig" }, spelled) |name, entry| try std.testing.expectEqualStrings(name, entry.file);
    for ([_][]const u8{
        "[]",
        "{\"findings\": [{\"rule\": \"Z026\", \"file\": \"src/a.zig\", \"code\": \"x\"}, {\"rule\": \"Z026\", \"file\": \"./src/a.zig\", \"code\": \"x\"}]}",
        "{\"findings\": [{\"rule\": \"Z026\", \"file\": \"./\", \"code\": \"x\"}]}",
        "{\"findings\": [{\"rule\": \"Z026\", \"file\": \"a.zig\"}]}",
        "{\"findings\": [{\"rule\": \"Z026\", \"file\": \"a.zig\", \"code\": \"x\", \"line\": 3}]}",
        "{\"findings\": [{\"rule\": \"Z026\", \"file\": \"a.zig\", \"code\": \"x\", \"count\": 0}]}",
        "{\"findings\": [{\"rule\": \"Z026\", \"file\": \"a.zig\", \"code\": \"x\"}, {\"rule\": \"Z026\", \"file\": \"a.zig\", \"code\": \"x\"}]}",
    }) |bytes| {
        problem = .{};
        try std.testing.expectError(error.InvalidKnown, parse(a, bytes, &problem));
        try std.testing.expect(problem.why.len != 0);
    }
}
