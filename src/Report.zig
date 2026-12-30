//! Owned findings, reports and run errors. Rendering cannot alter model results.
const std = @import("std");
const release = @import("release");
const Project = @import("Project.zig");
const rules = @import("Rule.zig");
const Excerpt = @import("Excerpt.zig");
const Colour = Excerpt.Colour;
const Report = @This();

arena: std.heap.ArenaAllocator,
snapshot: u64,
diagnostics: []const Diagnostic,
/// What stops the run: a file glint cannot parse, an import no mapping names, a file whose
/// analysis ran out of its fact budget, a configuration that names nothing. Any makes the run
/// incomplete; there is no other kind of output beside the findings.
errors: []const RunError = &.{},
suppressed: usize,
/// How many suppressions matched no finding.
stale_suppressions: usize,
/// Each suppression that matched no finding, at its comment.
stale: []const Stale = &.{},
/// Each comment that reads as a suppression and is not one; any makes the run
/// incomplete.
malformed: []const Malformed = &.{},
complete: bool,
/// Assertion metrics, when the configuration asks for them (`Config.metrics`).
metrics: ?Metrics = null,
/// Each seam the configuration declares (`Config.seams`), with its sites per rule.
seams: []const SeamCount = &.{},
/// Each test input entry (`Config.test_inputs`), with how many files it holds.
test_inputs: []const TestInputCount = &.{},
/// Per ban, the sites outside its language: what it reads there only an instantiation, the
/// build or the compilation decides (a generic position, a type the compilation gives no site,
/// `binding.Unknown.meaning`). Never a finding and never a
/// pass: the scope its table row states, counted.
outside: []const RuleSites = &.{},
/// Per rule, the sites in code no compiled root holds (`binding.Unknown.not_reached`): a function
/// no root's build reaches, so the compiler established nothing there. Never a finding and never
/// a pass, counted apart from `outside`.
not_reached: []const RuleSites = &.{},
/// Per ban a package declares that only reports, the sites glint does not resolve. Never a finding and
/// never a pass: at gate each is one of `errors`.
unread: []const RuleSites = &.{},
/// What the package's whole lint reads and this run was not given.
not_seen: NotSeen = .{},
/// What the package's known findings came to (`Runner.Options.known`).
known: Known = .{},

/// The findings a package's file of them holds, which are none of `diagnostics` and fail nothing, and the
/// entries that hold no longer.
pub const Known = struct {
    /// The sites held, by rule.
    held: []const RuleSites = &.{},
    /// Their findings.
    findings: []const Diagnostic = &.{},
    /// Each entry of which the file has more than it counts. Which is the new one cannot be told, so it
    /// holds none of them, and all are in `diagnostics`.
    over: []const Over = &.{},
    /// Each of which it certainly has fewer: the run is incomplete until it leaves the file.
    gone: []const Gone = &.{},
    /// The entries, by index, whose file is no input of the run: `Known.settle` judges them.
    unread: []const usize = &.{},

    pub const Over = struct { rule: []const u8, file: []const u8, code: []const u8, count: u32, lines: []const u32 };
    pub const Gone = struct { rule: []const u8, file: []const u8, code: []const u8, count: u32, there: u32 };
};

/// What a run that maps no build leaves out: each module the files import that only the build maps
/// (`Project.Input.unseen`), by the name they import it as, and each rule named in a suppression or the
/// configuration that nothing in the run declares, as one of those modules may.
pub const NotSeen = struct { modules: []const []const u8 = &.{}, rules: []const []const u8 = &.{} };

/// A seam, where it is and why, the sites it held per rule, and whether it is stale: its rules
/// all ran and it held none.
pub const SeamCount = struct { where: []const u8, reason: []const u8, rules: []const RuleSites, stale: bool };
pub const RuleSites = struct { name: []const u8, sites: usize };
/// A test input entry and the files it holds; one holding none is stale.
pub const TestInputCount = struct { pattern: []const u8, files: usize };

/// Per selected file, the functions it declares and the assertion calls in them, each counted
/// by the declaration its callee resolves to. A report, never a proof or a gate.
pub const Metrics = struct {
    files: []const File,
    total: Counts,

    pub const File = struct { file: Project.FileId, counts: Counts };
    /// An assertion call by the declaration it resolves to.
    pub const Kind = enum {
        /// `std.debug.assert`, checked in Debug and ReleaseSafe only.
        std_assert,
        /// A declaration a package names in its place: a `.with` of a `lint_rules` entry that
        /// replaces `std.debug.assert`.
        replacement,

        /// What the count is of, as a report names it.
        pub fn label(self: Kind) []const u8 {
            return switch (self) {
                .std_assert => "std.debug.assert",
                .replacement => "its replacements",
            };
        }
    };
    /// One file's counts, or a sum of them.
    pub const Counts = struct {
        /// Functions with a body; test blocks are not functions.
        functions: u32 = 0,
        /// Functions whose own body makes at least one assertion call.
        asserted: u32 = 0,
        assertions: [std.meta.tags(Kind).len]u32 = @splat(0),

        pub fn add(self: *Counts, other: Counts) void {
            self.functions += other.functions;
            self.asserted += other.asserted;
            for (&self.assertions, other.assertions) |*sum, n| sum.* += n;
        }
        pub fn total(self: Counts) u32 {
            var sum: u32 = 0;
            for (self.assertions) |n| sum += n;
            return sum;
        }
    };
};

pub const Span = struct { file: Project.FileId, start: u32, end: u32, line: u32, column: u32 };
pub const Diagnostic = struct {
    rule: rules.Rule,
    name: []const u8 = "",
    rule_version: u32 = 1,
    class: enum { correctness, zig_style, family_policy },
    level: rules.Config.Level = .report,
    severity: enum { @"error", warning, note },
    span: Span,
    message: []const u8,
    bug_class: []const u8,
    related: []const Span = &.{},
    /// The finding's deterministic fix, when it has one: edits of its file's bytes.
    fix: []const Edit = &.{},
    /// The systems the finding holds on, where the run judged others too and it does not hold on
    /// them (`Runner.Options.compiled`): each by the types its own compiled roots give. Empty for a
    /// finding that holds on every system judged.
    systems: []const std.Target.Os.Tag = &.{},
};
/// One replacement of a file's bytes from `start` to `end` with `text`.
pub const Edit = struct {
    start: u32,
    end: u32,
    text: []const u8,
    /// A bracket one finding opens or closes around its own operand: two findings' brackets
    /// at one offset nest (`((a - b) >> 31) ^ 1`), so each is made, where an edit findings
    /// share otherwise is made once.
    nests: bool = false,
};
/// A run error, and the file it is of where it is one file's.
pub const RunError = struct { file: ?Project.FileId = null, why: []const u8 };
/// A suppression that suppressed nothing: a rule it names that ran, and its comment's site.
pub const Stale = struct { name: []const u8, span: Span };
/// A comment or declaration glint cannot read: a suppression, or a part of a package's
/// `lint_rules`, each told apart in the report.
pub const Malformed = struct { why: []const u8, span: Span, of: enum { suppression, lint_rules } = .suppression };
/// `text` shows each finding's line of source under it, for a reader; `line` is one line a finding, for
/// an editor, a log or a program that reads lines.
pub const Format = enum { text, line, json, sarif };
pub const WriteError = std.Io.Writer.Error || error{InvalidProject};

pub fn deinit(self: *Report) void {
    self.arena.deinit();
    self.* = undefined;
}

pub fn write(self: *const Report, writer: *std.Io.Writer, project: *const Project, format: Format) WriteError!void {
    if (self.snapshot != project.identity) return error.InvalidProject;
    switch (format) {
        .text => try self.writeText(writer, project, .{}),
        .line => try self.writeText(writer, project, .{ .source_lines = false }),
        .json => {
            try writer.print("{{\"version\":1,\"analysis_complete\":{s},\"suppressed\":{d},\"stale_suppressions\":{d},\"stale\":[", .{ if (self.complete) "true" else "false", self.suppressed, self.stale.len });
            for (self.stale, 0..) |stale, i| {
                if (i != 0) try writer.writeByte(',');
                try std.json.Stringify.value(.{ .source = project.at(stale.span.file).input.name, .rule = stale.name, .line = stale.span.line, .column = stale.span.column }, .{}, writer);
            }
            try writer.writeAll("],\"malformed\":");
            try self.jsonMalformed(writer, project);
            try writer.writeAll(",\"diagnostics\":[");
            for (self.diagnostics, 0..) |d, i| {
                if (i != 0) try writer.writeByte(',');
                try jsonDiagnostic(writer, project, d); // safe: enum identities index their owning frozen tables without narrowing.
            }
            try writer.writeAll("],\"errors\":");
            try self.jsonErrors(writer, project);
            try writer.writeAll(",\"seams\":");
            try std.json.Stringify.value(self.seams, .{}, writer);
            try writer.writeAll(",\"test_inputs\":");
            try std.json.Stringify.value(self.test_inputs, .{}, writer);
            try writer.writeAll(",\"outside\":");
            try std.json.Stringify.value(self.outside, .{}, writer);
            try writer.writeAll(",\"not_reached\":");
            try std.json.Stringify.value(self.not_reached, .{}, writer);
            try writer.writeAll(",\"unread\":");
            try std.json.Stringify.value(self.unread, .{}, writer);
            try writer.writeAll(",\"not_seen\":");
            try std.json.Stringify.value(self.not_seen, .{}, writer);
            try self.jsonKnown(writer);
            if (self.metrics) |metrics| {
                try writer.writeAll(",\"metrics\":");
                try jsonMetrics(writer, project, metrics);
            }
            try writer.writeAll("}\n");
        },
        .sarif => {
            try writer.writeAll("{\"version\":\"2.1.0\",\"$schema\":\"https://json.schemastore.org/sarif-2.1.0.json\",\"runs\":[{\"tool\":{\"driver\":{\"name\":\"glint\",\"version\":\"" ++ release.version ++ "\"}},\"results\":[");
            for (self.diagnostics, 0..) |d, i| {
                if (i != 0) try writer.writeByte(',');
                try sarifDiagnostic(writer, project, d);
            }
            try writer.print("],\"properties\":{{\"analysisComplete\":{s},\"suppressed\":{d},\"staleSuppressions\":{d},\"stale\":[", .{ if (self.complete) "true" else "false", self.suppressed, self.stale.len });
            for (self.stale, 0..) |stale, i| {
                if (i != 0) try writer.writeByte(',');
                try std.json.Stringify.value(.{ .source = project.at(stale.span.file).input.name, .rule = stale.name, .start = stale.span.start, .line = stale.span.line, .column = stale.span.column }, .{}, writer);
            }
            try writer.writeAll("],\"malformed\":");
            try self.jsonMalformed(writer, project);
            try writer.writeAll(",\"errors\":");
            try self.jsonErrors(writer, project);
            try writer.writeAll(",\"seams\":");
            try std.json.Stringify.value(self.seams, .{}, writer);
            try writer.writeAll(",\"testInputs\":");
            try std.json.Stringify.value(self.test_inputs, .{}, writer);
            try writer.writeAll(",\"outside\":");
            try std.json.Stringify.value(self.outside, .{}, writer);
            try writer.writeAll(",\"notReached\":");
            try std.json.Stringify.value(self.not_reached, .{}, writer);
            try writer.writeAll(",\"unread\":");
            try std.json.Stringify.value(self.unread, .{}, writer);
            try writer.writeAll(",\"notSeen\":");
            try std.json.Stringify.value(self.not_seen, .{}, writer);
            try self.jsonKnown(writer);
            if (self.metrics) |metrics| {
                try writer.writeAll(",\"metrics\":");
                try jsonMetrics(writer, project, metrics);
            }
            try writer.writeAll("}}]}\n");
        },
    }
}

/// How the text report is written.
pub const Style = struct {
    /// Each finding's line of source under it, its place marked (`Format.text`); without, a finding is
    /// one line (`Format.line`).
    source_lines: bool = true,
    /// Whether a terminal's colours are written: only a caller that writes to one asks for them.
    colour: bool = false,
    /// The rules whose findings that only report are one line together, the number of sites and how to
    /// see them (`Policy.summed`), which every other format gives one by one.
    summed: []const rules.Rule = &.{},
};

/// The report in text, as `style` says.
pub fn writeText(self: *const Report, writer: *std.Io.Writer, project: *const Project, style: Style) WriteError!void {
    if (self.snapshot != project.identity) return error.InvalidProject;
    // A finding at gate fails the run; one that only reports says so.
    for (self.diagnostics) |diagnostic| {
        if (diagnostic.level == .report and std.mem.findScalar(rules.Rule, style.summed, diagnostic.rule) != null) continue;
        const input = project.at(diagnostic.span.file).input.name;
        if (style.colour) try writer.writeAll(if (diagnostic.level == .gate) Colour.fails else Colour.reports);
        try writer.print("{s}{s}: {s}{s}:{d}:{d}:{s} {s}", .{ diagnostic.name, if (style.colour) Colour.none else "", if (style.colour) Colour.place else "", input, diagnostic.span.line, diagnostic.span.column, if (style.colour) Colour.none else "", diagnostic.message });
        for (diagnostic.systems, 0..) |system, i| try writer.print("{s}{t}", .{ if (i == 0) " (on " else ", ", system });
        if (diagnostic.systems.len != 0) try writer.writeByte(')');
        try writer.writeAll(if (diagnostic.level == .gate) "\n" else " (report)\n");
        try excerpt(writer, project, diagnostic.span, style);
    }
    for (style.summed) |rule| try self.inOneLine(writer, rule, style);
    for (self.errors) |run_error| if (run_error.file) |file| {
        try writer.print("error: {s}: {s}\n", .{ project.at(file).input.name, run_error.why });
    } else try writer.print("error: {s}\n", .{run_error.why});
    for (self.stale) |stale| {
        try writer.print("suppression: {s}:{d}:{d}: {s} suppresses nothing\n", .{ project.at(stale.span.file).input.name, stale.span.line, stale.span.column, stale.name });
        try excerpt(writer, project, stale.span, style);
    }
    for (self.malformed) |entry| {
        try writer.print("{t}: {s}:{d}:{d}: malformed: {s}\n", .{ entry.of, project.at(entry.span.file).input.name, entry.span.line, entry.span.column, entry.why });
        try excerpt(writer, project, entry.span, style);
    }
    for (self.seams) |seam| {
        try writer.print("seam: {s}: {s}: ", .{ seam.where, seam.reason });
        for (seam.rules, 0..) |rule, i| try writer.print("{s}{s} {d}", .{ if (i == 0) "" else ", ", rule.name, rule.sites });
        try writer.writeAll(if (seam.stale) " (stale: it holds no site)\n" else "\n");
    }
    for (self.test_inputs) |entry| try writer.print("test inputs: {s}: {d} files{s}\n", .{ entry.pattern, entry.files, if (entry.files == 0) " (stale)" else "" });
    if (self.outside.len != 0) {
        try writer.writeAll("outside: sites only an instantiation, the build or the compilation decides: ");
        for (self.outside, 0..) |rule, i| try writer.print("{s}{s} {d}", .{ if (i == 0) "" else ", ", rule.name, rule.sites });
        try writer.writeByte('\n');
    }
    if (self.not_reached.len != 0) {
        try writer.writeAll("not reached: sites in code no compiled root holds: ");
        for (self.not_reached, 0..) |rule, i| try writer.print("{s}{s} {d}", .{ if (i == 0) "" else ", ", rule.name, rule.sites });
        try writer.writeByte('\n');
    }
    if (self.unread.len != 0) {
        try writer.writeAll("not read: sites of bans only reported that glint does not resolve: ");
        for (self.unread, 0..) |rule, i| try writer.print("{s}{s} {d}", .{ if (i == 0) "" else ", ", rule.name, rule.sites });
        try writer.writeByte('\n');
    }
    if (self.metrics) |metrics| try textMetrics(writer, metrics);
    try self.textKnown(writer);
}

/// The one line of `rule`, whose findings only report; nothing where it has none.
fn inOneLine(self: *const Report, writer: *std.Io.Writer, rule: rules.Rule, style: Style) std.Io.Writer.Error!void {
    var sites: usize = 0;
    var first: ?Diagnostic = null;
    for (self.diagnostics) |diagnostic| if (diagnostic.rule == rule and diagnostic.level == .report) {
        sites += 1;
        if (first == null) first = diagnostic;
    };
    const one = first orelse return;
    try writer.print("{s}{s}{s}: {d} site{s}, only reported: {s} (`--only {s}` shows each)\n", .{ if (style.colour) Colour.reports else "", one.name, if (style.colour) Colour.none else "", sites, if (sites == 1) "" else "s", one.bug_class, one.name });
}

/// The known findings: the entries that hold no longer, then how many each rule has, the report's last line.
fn textKnown(self: *const Report, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    for (self.known.over) |entry| {
        try writer.print("known: {s}: {s}: {d} known of `{s}`, and {d} are here, at lines ", .{ entry.file, entry.rule, entry.count, entry.code, entry.lines.len });
        for (entry.lines, 0..) |line, i| try writer.print("{s}{d}", .{ if (i == 0) "" else ", ", line });
        try writer.writeAll(": which is new cannot be told, so none is held\n");
    }
    for (self.known.gone) |entry| try writer.print("known: {s}: {s}: {d} known of `{s}`, and {d} are here: take the rest out of the known findings (`--fix` does)\n", .{ entry.file, entry.rule, entry.count, entry.code, entry.there });
    if (self.known.held.len == 0) return;
    try writer.writeAll("known: findings held, which fail nothing: ");
    for (self.known.held, 0..) |rule, i| try writer.print("{s}{s} {d}", .{ if (i == 0) "" else ", ", rule.name, rule.sites });
    try writer.writeByte('\n');
}

fn jsonKnown(self: *const Report, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.writeAll(",\"known\":");
    try std.json.Stringify.value(.{ .held = self.known.held, .over = self.known.over, .gone = self.known.gone }, .{}, writer);
}

/// The line of source `span` is on, its place marked, where `style` shows one. A span of no byte at a
/// file's start is the file itself, which no line shows.
fn excerpt(writer: *std.Io.Writer, project: *const Project, span: Span, style: Style) std.Io.Writer.Error!void {
    if (!style.source_lines or span.end == 0 or span.line == 0) return;
    const at = span.column -| 1;
    try Excerpt.write(writer, project.at(span.file).file.lineBytes(span.line - 1).text, at, @as(usize, at) + (span.end -| span.start), style.colour);
}

/// Each malformed comment or declaration, by its source's name and place.
fn jsonMalformed(self: *const Report, writer: *std.Io.Writer, project: *const Project) std.Io.Writer.Error!void {
    try writer.writeByte('[');
    for (self.malformed, 0..) |entry, i| {
        if (i != 0) try writer.writeByte(',');
        try std.json.Stringify.value(.{ .source = project.at(entry.span.file).input.name, .line = entry.span.line, .column = entry.span.column, .why = entry.why }, .{}, writer);
    }
    try writer.writeByte(']');
}

/// Each run error, by the name of the source it is of, null where it is no one file's.
fn jsonErrors(self: *const Report, writer: *std.Io.Writer, project: *const Project) std.Io.Writer.Error!void {
    try writer.writeByte('[');
    for (self.errors, 0..) |e, i| {
        if (i != 0) try writer.writeByte(',');
        try std.json.Stringify.value(.{ .source = if (e.file) |file| project.at(file).input.name else null, .why = e.why }, .{}, writer);
    }
    try writer.writeByte(']');
}

fn textMetrics(writer: *std.Io.Writer, metrics: Metrics) std.Io.Writer.Error!void {
    const t = metrics.total;
    try writer.print("metrics: {d} files, {d} functions, {d} with an assertion, {d} assertions", .{ metrics.files.len, t.functions, t.asserted, t.total() });
    var first = true;
    for (std.meta.tags(Metrics.Kind), t.assertions) |kind, n| if (n != 0) {
        try writer.print("{s}{s} {d}", .{ if (first) " (" else ", ", kind.label(), n });
        first = false;
    };
    if (!first) try writer.writeByte(')');
    try writer.writeByte('\n');
}

fn jsonMetrics(writer: *std.Io.Writer, project: *const Project, metrics: Metrics) std.Io.Writer.Error!void {
    try writer.writeByte('{');
    try jsonCounts(writer, metrics.total);
    try writer.writeAll(",\"files\":[");
    for (metrics.files, 0..) |entry, i| {
        if (i != 0) try writer.writeByte(',');
        try writer.writeAll("{\"source\":");
        try std.json.Stringify.value(project.at(entry.file).input.name, .{}, writer);
        try writer.writeByte(',');
        try jsonCounts(writer, entry.counts);
        try writer.writeByte('}');
    }
    try writer.writeAll("]}");
}

fn jsonCounts(writer: *std.Io.Writer, counts: Metrics.Counts) std.Io.Writer.Error!void {
    try writer.print("\"functions\":{d},\"asserted\":{d},\"assertions\":{{", .{ counts.functions, counts.asserted });
    for (std.meta.tags(Metrics.Kind), counts.assertions, 0..) |kind, n, i| try writer.print("{s}\"{s}\":{d}", .{ if (i == 0) "" else ",", kind.label(), n });
    try writer.writeByte('}');
}

fn jsonDiagnostic(writer: *std.Io.Writer, project: *const Project, d: Diagnostic) std.Io.Writer.Error!void {
    var stream: std.json.Stringify = .{ .writer = writer, .options = .{} };
    const record = .{ .rule = d.name, .rule_version = d.rule_version, .class = d.class, .severity = d.severity, .source = project.at(d.span.file).input.name, .span = wireSpan(d.span), .level = d.level, .message = d.message, .bug_class = d.bug_class };
    try stream.beginObject();
    inline for (@typeInfo(@TypeOf(record)).@"struct".field_names) |name| {
        try stream.objectField(name);
        try stream.write(@field(record, name));
    }
    try stream.objectField("related");
    try relatedLocations(&stream, project, d.related, false);
    try stream.objectField("systems");
    try stream.write(d.systems);
    try stream.endObject();
}

/// `label`, a file's name on a system whose paths have `separator` between their parts, as a URI: `/`
/// between them, and a path from a drive (`D:\a.zig`) a `file:` one, as `D:` would be read as its scheme.
fn writeUri(stream: *std.json.Stringify, label: []const u8, separator: u8) std.Io.Writer.Error!void {
    try stream.beginWriteRaw();
    try stream.writer.writeByte('"');
    if (separator == '\\') {
        if (std.Io.Dir.path.isAbsoluteWindows(label) and label.len > 1 and label[1] == ':') try stream.writer.writeAll("file:///");
        var parts = std.mem.splitScalar(u8, label, '\\');
        while (parts.next()) |part| {
            try (std.Uri.Component{ .raw = part }).formatPath(stream.writer);
            if (parts.peek() != null) try stream.writer.writeByte('/');
        }
    } else try (std.Uri.Component{ .raw = label }).formatPath(stream.writer);
    try stream.writer.writeByte('"');
    stream.endWriteRaw();
}

test "a file's name is a URI with / between its parts, whatever its system has there" {
    for ([_]struct { u8, []const u8, []const u8 }{
        .{ '/', "src/a b.zig", "\"src/a%20b.zig\"" },
        .{ '/', "src/a\\b.zig", "\"src/a%5Cb.zig\"" },
        .{ '\\', "src\\part\\b.zig", "\"src/part/b.zig\"" },
        .{ '\\', "src/part\\b.zig", "\"src/part/b.zig\"" },
        .{ '\\', "D:\\pkg\\a.zig", "\"file:///D:/pkg/a.zig\"" },
        .{ '\\', "D:/pkg/a.zig", "\"file:///D:/pkg/a.zig\"" },
    }) |case| {
        var buffer: [64]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        var stream: std.json.Stringify = .{ .writer = &writer, .options = .{} };
        try writeUri(&stream, case[1], case[0]);
        try std.testing.expectEqualStrings(case[2], writer.buffered());
    }
}

fn physicalLocation(stream: *std.json.Stringify, project: *const Project, span: Span) std.Io.Writer.Error!void {
    try stream.beginObject();
    try stream.objectField("artifactLocation");
    try stream.beginObject();
    try stream.objectField("uri");
    try writeUri(stream, project.at(span.file).input.name, std.Io.Dir.path.sep);
    try stream.endObject();
    try stream.objectField("region");
    // Byte offsets stay precise for non-ASCII and invalid UTF-8 source. A byte
    // column is not mislabeled as SARIF's default UTF-16 column.
    const length = if (span.end > span.start) span.end - span.start else 0;
    try stream.write(.{ .startLine = span.line, .byteOffset = span.start, .byteLength = length });
    try stream.endObject();
}

fn relatedLocations(stream: *std.json.Stringify, project: *const Project, spans: []const Span, sarif: bool) std.Io.Writer.Error!void {
    try stream.beginArray();
    for (spans, 0..) |span, index| {
        if (sarif) {
            try stream.beginObject();
            try stream.objectField("id");
            try stream.write(index + 1);
            try stream.objectField("physicalLocation");
            try physicalLocation(stream, project, span);
            try stream.endObject();
        } else try stream.write(.{ .source = project.at(span.file).input.name, .span = wireSpan(span) });
    }
    try stream.endArray();
}

fn sarifDiagnostic(writer: *std.Io.Writer, project: *const Project, d: Diagnostic) std.Io.Writer.Error!void {
    var stream: std.json.Stringify = .{ .writer = writer, .options = .{} };
    try stream.beginObject();
    try stream.objectField("ruleId");
    try stream.write(d.name);
    try stream.objectField("level");
    try stream.write(@tagName(d.severity));
    try stream.objectField("message");
    try stream.write(.{ .text = d.message });
    try stream.objectField("locations");
    try stream.beginArray();
    try stream.beginObject();
    try stream.objectField("physicalLocation");
    try physicalLocation(&stream, project, d.span);
    try stream.endObject();
    try stream.endArray();
    try stream.objectField("relatedLocations");
    try relatedLocations(&stream, project, d.related, true);
    try stream.objectField("properties");
    try stream.write(.{ .ruleVersion = d.rule_version, .class = d.class, .policyLevel = d.level, .bugClass = d.bug_class, .systems = d.systems });
    try stream.endObject();
}

fn wireSpan(span: Span) struct { file: u32, start: u32, end: u32, line: u32, column: u32 } {
    return .{ .file = @backingInt(span.file), .start = span.start, .end = span.end, .line = span.line, .column = span.column };
}
