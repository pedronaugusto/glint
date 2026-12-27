//! What glint says of its rules without checking a file: every rule a run has with its level
//! (`list`, the command line's `--rules`), and one rule whole (`explain`, `--explain`). What a rule
//! of glint's own claims is its row of docs/design.md's table, which build.zig hands the library
//! (`release.rules`): the document is the one text of it.
const std = @import("std");
const release = @import("release");
const rules = @import("Rule.zig");
const Policy = @import("Policy.zig");
const Rule = rules.Rule;
const Definition = rules.Definition;

/// A row of the table: the rule's kind, with whether it is off by default, and its claim, where
/// `<br>` starts a paragraph and `\|` is a `|`.
const Row = struct { kind: []const u8, claim: []const u8 };

/// The row of `rule`; null where the table has none, as for a rule that is not glint's own.
fn rowOf(rule: Rule) ?Row {
    var rows: Rows = .{ .lines = std.mem.splitScalar(u8, release.rules, '\n') };
    while (rows.next()) |row| if (Rule.parse(row[0]) == rule) return .{ .kind = row[1], .claim = row[2] };
    return null;
}

/// The table's rows in order, each an id, a kind and a claim.
const Rows = struct {
    lines: std.mem.SplitIterator(u8, .scalar),

    fn next(self: *Rows) ?[3][]const u8 {
        const line = std.mem.cutSuffix(u8, std.mem.cutPrefix(u8, self.lines.next() orelse return null, "| ") orelse return null, " |") orelse return null;
        const id, const rest = std.mem.cut(u8, line, " | ") orelse return null;
        const kind, const claim = std.mem.cut(u8, rest, " | ") orelse return null;
        return .{ id, kind, claim };
    }
};

/// A rule's kind as the list names it: `ban`, `hygiene`, or `project` for one compiled into the
/// linter, which says none.
fn kindOf(definition: Definition) []const u8 {
    if (definition.declared) |declared| return @tagName(declared.kind);
    const row = rowOf(definition.id) orelse return "project";
    return if (std.mem.cut(u8, row.kind, ",")) |parts| parts[0] else row.kind;
}

/// How many rules a list has at each level.
pub const Counts = std.enums.EnumArray(rules.Config.Level, usize);

/// Writes a line for each rule of the run: its id, its level under `config`, its kind, what it finds,
/// and the package that declares it. glint's own first, then `others`: those the packages declare and
/// those compiled into the linter.
pub fn list(writer: *std.Io.Writer, config: rules.Config, others: []const Definition) std.Io.Writer.Error!Counts {
    var counts: Counts = .initFill(0);
    var width: usize = 0;
    for (std.meta.tags(Rule)) |rule| width = @max(width, @tagName(rule).len);
    for (others) |other| width = @max(width, other.name.len);
    for (std.meta.tags(Rule)) |rule| try writeLine(writer, config, rules.definition(rule, &.{}).?, width, &counts); // unreachable: a named rule is glint's own
    for (others) |other| try writeLine(writer, config, other, width, &counts);
    return counts;
}

fn writeLine(writer: *std.Io.Writer, config: rules.Config, definition: Definition, width: usize, counts: *Counts) std.Io.Writer.Error!void {
    const level = config.level(definition.id);
    counts.getPtr(level).* += 1;
    try writer.writeAll(definition.name);
    try writer.splatByteAll(' ', width - definition.name.len);
    try writer.print("  {t: <6}  {s: <7}  {s}", .{ level, kindOf(definition), definition.purpose });
    if (definition.declared) |declared| try writer.print(" ({s})", .{declared.package});
    try writer.writeByte('\n');
}

/// Writes one rule whole: what it finds, its kind, its level under `config` and under each profile,
/// and what it claims, in lines of at most `width` columns.
pub fn explain(writer: *std.Io.Writer, config: rules.Config, definition: Definition, width: usize) std.Io.Writer.Error!void {
    try writer.print("{s}: {s}\n\n", .{ definition.name, definition.purpose });
    const kind = kindOf(definition);
    try writer.print("Kind      {s}{s}\n", .{ kind, if (std.mem.eql(u8, kind, "ban"))
        ": every site is a finding, outside a seam and without a written reason"
    else if (std.mem.eql(u8, kind, "hygiene"))
        ": a finding only where glint is certain, and nothing said where it is not"
    else
        ": a rule compiled into this linter" });
    if (definition.declared) |declared| try writer.print("Package   {s}, whose lint_rules declare it\n", .{declared.package});
    try writer.print("Level     {s}\n", .{switch (config.level(definition.id)) {
        .off => "off: not checked",
        .report => "report: a finding is printed and fails nothing",
        .gate => "gate: a finding fails the run",
    }});
    if (definition.declared != null or rowOf(definition.id) != null) {
        try writer.writeAll("Profiles  ");
        for ([_]Policy.Profile{ .core, .standard, .strict, .reviewed }, 0..) |profile, i| try writer.print("{s}{t} {t}", .{ if (i == 0) "" else ", ", profile, profile.level(definition) });
        try writer.writeByte('\n');
    }
    const row = rowOf(definition.id) orelse return;
    var paragraphs = std.mem.splitSequence(u8, row.claim, "<br>");
    while (paragraphs.next()) |paragraph| {
        try writer.writeByte('\n');
        try wrapped(writer, paragraph, width);
    }
}

/// `text`'s words in lines of at most `width` columns, a longer word on a line of its own.
fn wrapped(writer: *std.Io.Writer, text: []const u8, width: usize) std.Io.Writer.Error!void {
    var words = std.mem.tokenizeScalar(u8, text, ' ');
    var column: usize = 0;
    while (words.next()) |word| {
        // The table writes a `|` in a cell as `\|`.
        const columns = word.len - std.mem.count(u8, word, "\\|");
        if (column != 0) {
            const breaks = column + 1 + columns > width;
            try writer.writeByte(if (breaks) '\n' else ' ');
            column = if (breaks) 0 else column + 1;
        }
        var parts = std.mem.splitSequence(u8, word, "\\|");
        try writer.writeAll(parts.first());
        while (parts.next()) |part| try writer.print("|{s}", .{part});
        column += columns;
    }
    try writer.writeByte('\n');
}

// The rule set is what docs/design.md's table lists: every row's id is a rule glint has, but a row
// marked "not built", whose id it has not; every rule glint has is in one row; and a row says "off by
// default" of the rules no profile turns on, and of no other.
test "glint's rules: the design table's are the rule set, each off by default where it says so" {
    var listed: rules.Set = .empty;
    var rows: Rows = .{ .lines = std.mem.splitScalar(u8, release.rules, '\n') };
    while (rows.next()) |row| {
        const id, const kind, _ = row;
        errdefer std.debug.print("design.md's rule table: {s}\n", .{id});
        if (std.mem.eql(u8, kind, "not built")) {
            try std.testing.expectEqual(null, Rule.parse(id));
            continue;
        }
        const rule = Rule.parse(id) orelse return error.TestUnexpectedResult;
        try std.testing.expect(!listed.isSet(@backingInt(rule)));
        listed.set(@backingInt(rule));
        try std.testing.expectEqualStrings(if (rule.optIn()) ", off by default" else "", kind[kindOf(rules.definition(rule, &.{}).?).len..]); // unreachable: a named rule is glint's own
        try std.testing.expect(std.meta.stringToEnum(rules.Kind, kindOf(rules.definition(rule, &.{}).?)) != null); // unreachable: as above
    }
    // Every line of the table was read as a row.
    try std.testing.expectEqual(null, rows.lines.next());
    for (std.meta.tags(Rule)) |rule| {
        errdefer std.debug.print("not in design.md's rule table: {t}\n", .{rule});
        try std.testing.expect(listed.isSet(@backingInt(rule)));
    }
}

test "glint's rules: a claim is written in lines no wider than asked, its paragraphs apart and its bars plain" {
    const a = std.testing.allocator;
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    for (std.meta.tags(Rule)) |rule| {
        output.clearRetainingCapacity();
        try explain(&output.writer, .none(), rules.definition(rule, &.{}).?, 100); // unreachable: a named rule is glint's own
        errdefer std.debug.print("{s}\n", .{output.written()});
        try std.testing.expect(std.mem.find(u8, output.written(), "<br>") == null and std.mem.find(u8, output.written(), "\\|") == null);
        var lines = std.mem.splitScalar(u8, output.written(), '\n');
        while (lines.next()) |written| try std.testing.expect(written.len <= 100 or std.mem.findScalar(u8, written, ' ') == null);
    }
    output.clearRetainingCapacity();
    try wrapped(&output.writer, "one two\\|three four", 9);
    try std.testing.expectEqualStrings("one\ntwo|three\nfour\n", output.written());
}
