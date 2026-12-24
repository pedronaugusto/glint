//! Selected rules share one frozen project and one fact resolver.
const std = @import("std");
const sweep = @import("sweep");
const binding = @import("binding.zig");
const Compiled = @import("Compiled.zig");
const Project = @import("Project.zig");
const Typed = @import("Typed.zig");
const rules = @import("Rule.zig");
const Report = @import("Report.zig");
const Suppression = @import("Suppression.zig");
const Runner = @This();
const File = @import("File.zig");
const Context = @import("RuleContext.zig");
const Fix = @import("Fix.zig");
const Builtins = @import("Builtins.zig");
const Metrics = @import("Metrics.zig");
const PackageRules = @import("PackageRules.zig");
const Places = @import("Places.zig");
const RuleReach = @import("RuleReach.zig");
const Replaced = @import("Replaced.zig");
const Layouts = @import("Layouts.zig");
const GovernedState = @import("GovernedState.zig");

a: std.mem.Allocator,
project: *const Project,
config: rules.Config,
/// The configuration given for every file no `files` entry names.
base: rules.Config = .{},
typed: Typed,
diagnostics: std.ArrayList(Report.Diagnostic) = .empty,
/// Each finding made, by its rule, span and message: the index of its diagnostic, or null where
/// a suppression took it. A finding is one however many times its rule reaches it (a generic's
/// instances, paths to one site); the related spans of each time are its.
emitted: std.StringHashMapUnmanaged(?usize) = .empty,
errors: std.ArrayList(Report.RunError) = .empty,
suppressions: []Suppression = &.{},
suppressed: usize = 0,
/// The finding each of the current file's suppressions hid of each rule, by its index: put back
/// where the suppression meets a second site of that rule on its line, which leaves it hiding
/// neither.
hidden: std.AutoHashMapUnmanaged(struct { usize, rules.Rule }, Report.Diagnostic) = .empty,
stale: std.ArrayList(Report.Stale) = .empty,
/// Where the rules' findings come in; each callback gets the runner back from it.
sink: Context.Sink = .{ .diagnostic = sinkDiagnostic, .refuse = sinkRefuse, .config = sinkConfig, .suppresses = sinkSuppresses, .outside = sinkOutside, .not_reached = sinkNotReached, .undecided = sinkUndecided },
malformed: std.ArrayList(Report.Malformed) = .empty,
complete: bool = true,
definitions: []const rules.Definition = &.{},
files: []const FileConfig = &.{},
/// The file whose rules run; set before each file's run, and read only during it.
file: Project.FileId = undefined,
/// What the seams and test inputs of `config` name; set with it before each file's run.
places: *const Places = undefined,
/// The sites each seam held, by seam (its index in the base configuration) and rule.
seam_sites: std.AutoHashMapUnmanaged(struct { usize, rules.Rule }, usize) = .empty,
/// Each site a rule found outside its language (`Context.unknownAt`), once, and how many each
/// rule found.
outside: Sites = .{},
/// Each site a rule read in code no compiled root holds (`binding.Unknown.not_reached`), once, and
/// how many each rule found.
not_reached: Sites = .{},

/// Sites of rules, each counted once (`count`), and how many each rule has.
const Sites = struct {
    seen: std.AutoHashMapUnmanaged(struct { Project.FileId, rules.Rule, u32 }, void) = .empty,
    counts: std.array_hash_map.Auto(rules.Rule, usize) = .empty,

    fn count(sites: *Sites, a: std.mem.Allocator, file: Project.FileId, rule: rules.Rule, start: u32) error{OutOfMemory}!void {
        if ((try sites.seen.getOrPut(a, .{ file, rule, start })).found_existing) return;
        const counted = try sites.counts.getOrPut(a, rule);
        if (!counted.found_existing) counted.value_ptr.* = 0;
        counted.value_ptr.* += 1;
    }
};

/// `InvalidPattern` and `PatternTooLong`: a seam's or a test input's pattern is none sweep reads.
pub const RunError = Suppression.ParseError || Context.Error || std.Io.Cancelable || sweep.CompileError;
pub const Options = struct {
    /// The rules and levels of every file `files` gives no setting of its own.
    config: rules.Config = .{},
    project_rules: []const Context.Rule = &.{},
    files: []const FileConfig = &.{},
    /// The caller's `Io`, asked for a cancel before each file's rules run:
    /// a canceled run is `Canceled`. Null: none is asked, and a canceller
    /// waits for the whole project.
    io: ?std.Io = null,
    /// What the program's compiled roots established (`Typed.compiled`); none: no type is the
    /// compiler's, and a site that needs one is not reached.
    compiled: []const *const Compiled = &.{},
};
pub const FileConfig = struct { file: Project.FileId, config: rules.Config };

/// Runs the checks `options` selects over one frozen project: its rules and levels, the compiled
/// project rules, per-file settings and the caller's `Io` to ask for a cancel.
pub fn run(gpa: std.mem.Allocator, project: *const Project, options: Options) RunError!Report {
    const config = options.config;
    try config.validate();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    for (options.files, 0..) |setting, i| {
        // An id of another project.
        if (@backingInt(setting.file) >= project.count()) return error.InvalidHandle;
        for (options.files[0..i]) |earlier| if (setting.file == earlier.file) return error.InvalidSelection;
    }
    var runner: Runner = .{ .a = a, .project = project, .config = config, .base = config, .files = options.files, .typed = .{ .project = project, .gpa = a, .compiled = options.compiled } };
    defer runner.typed.deinit();
    // The patterns of the base configuration, and of each file's setting that names others.
    var made: std.ArrayList(*Places) = .empty;
    defer for (made.items) |places| places.deinit(gpa);
    const base_places = try placesOf(a, gpa, &made, config);
    runner.places = base_places;
    // The caller's rules, then those the project's packages declare (`PackageRules.table`).
    const declared = try declaredRules(&runner.typed);
    const definitions = try a.alloc(rules.Definition, options.project_rules.len + declared.len);
    for (options.project_rules, 0..) |rule, i| definitions[i] = rule.definition;
    @memcpy(definitions[options.project_rules.len..], declared);
    // The report outlives the caller's rule table and the project's sources it names.
    for (definitions) |*definition| {
        definition.name = try a.dupe(u8, definition.name);
        definition.purpose = try a.dupe(u8, definition.purpose);
        if (definition.declared) |*declared_by| declared_by.package = try a.dupe(u8, declared_by.package);
    }
    try validateRules(config, definitions);
    runner.definitions = definitions;
    const known = definitions;
    var metrics: std.ArrayList(Report.Metrics.File) = .empty;
    var total: Report.Metrics.Counts = .{};
    // A rule's own memory for one file (`Context.allocator`), given back when the rule is done
    // with the file: what a rule keeps past that is on the run's arena, a `Typed.memo` and what
    // it holds on `Typed.gpa`, a finding copied by the sink. Its pages are unmapped when it is
    // reset, so what a rule kept by mistake faults where it is read again, not reads memory
    // given to another.
    var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch.deinit();
    var reach: RuleReach = .init(gpa, project);
    defer reach.deinit();
    for (project.sources) |*source| {
        // A ZON file is data, not code: no rule runs on it and it raises no run error;
        // what it holds is read through the value an import of it resolves to.
        if (!source.input.selected or source.input.kind == .zon) continue;
        if (options.io) |io| try io.checkCancel();
        runner.file = source.id;
        runner.config = try withDefaults(a, config, definitions);
        for (options.files) |setting| if (setting.file == runner.file) {
            runner.config = try withDefaults(a, setting.config, definitions);
        };
        try runner.config.validate();
        try validateRules(runner.config, definitions);
        runner.places = try placesOf(a, gpa, &made, runner.config);
        const file = source.file;
        var malformed: std.ArrayList(Suppression.Malformed) = .empty;
        runner.suppressions = try Suppression.parseConfigured(a, file, known, &malformed);
        runner.hidden.clearRetainingCapacity();
        for (malformed.items) |entry| {
            runner.complete = false;
            const start = entry.comment.start;
            try runner.malformed.append(a, .{ .why = entry.why, .span = .{ .file = runner.file, .start = start, .end = entry.comment.end, .line = entry.comment.line + 1, .column = file.column(start) } });
        }
        if (file.status == .parsed) try runner.declarationProblems(file);
        switch (file.status) {
            .parsed => {},
            // The compiler would refuse it too: the bans read none of it.
            .invalid_syntax => try runner.runError(try parseError(a, file)),
            .invalid_lowering => try runner.runError("Zig's AstGen rejects it, so no rule read it: `zig ast-check` names the error"),
            .budget_exhausted => try runner.runError("its front-end work ran out of budget, so no rule read it"),
        }
        if (file.status == .parsed and source.model.lowered_coverage == .budget_exhausted) try runner.runError("its lowering ran out of budget, so no rule read all of it");
        if (file.status == .parsed and file.zir == null) try runner.runError("its semantic lowering was not asked for, so the rules that read it did not run");
        var context: Context = .{ .allocator = scratch.allocator(), .backing = gpa, .project = project, .file = runner.file, .config = runner.config, .test_input = runner.places.testInput(source.input.place()) != null, .held = Context.hold(&runner.typed), .definitions = definitions, .sink = &runner.sink, .compiled = options.project_rules };
        try Builtins.check(&context);
        if (config.metrics) {
            const counts = try Metrics.count(&context);
            total.add(counts);
            try metrics.append(a, .{ .file = runner.file, .counts = counts });
        }
        _ = scratch.reset(.free_all);
        // The rules packages declare, each run by the engine of what it reads.
        if (file.status == .parsed) for (definitions) |definition| {
            const declared_by = definition.declared orelse continue;
            if (!runner.config.has(definition.id)) continue;
            // A package's rules bind the files whose module graph has the package, each revision
            // of it read as that revision declares the rule.
            for (std.meta.tags(rules.Reads)) |reads| {
                const here = (try reach.within(scratch.allocator(), runner.file, definition, declared_by, reads)) orelse continue;
                switch (reads) {
                    .replaces => try Replaced.check(&context, here),
                    .governed => try GovernedState.check(&context, here),
                    .exits => try GovernedState.exits(&context, here),
                    .layouts => try Layouts.check(&context, here),
                }
                _ = scratch.reset(.free_all);
            }
        };
        if (file.status == .parsed) for (options.project_rules) |rule| {
            if (!runner.config.has(rule.definition.id)) continue;
            try rule.check(&context);
            _ = scratch.reset(.free_all);
        };
        if (file.status != .parsed) runner.complete = false;
        if (wasRead(source)) try runner.judgeSuppressions(file, known);
    }
    if (config.strict_suppressions and runner.stale.items.len != 0) runner.complete = false;
    std.mem.sort(Report.Diagnostic, runner.diagnostics.items, project, diagnosticLess);
    // Everything the report holds is made before the arena is handed to it: what is allocated
    // after the copy would be lost with the arena's earlier state.
    const seams = try runner.seamCounts(try withDefaults(a, config, definitions), base_places);
    const test_inputs = try testInputCounts(a, project, config, base_places);
    const outside = try runner.byName(&runner.outside);
    const not_reached = try runner.byName(&runner.not_reached);
    return .{ .arena = arena, .snapshot = project.identity, .diagnostics = runner.diagnostics.items, .errors = runner.errors.items, .suppressed = runner.suppressed, .stale_suppressions = runner.stale.items.len, .stale = runner.stale.items, .malformed = runner.malformed.items, .complete = runner.complete, .metrics = if (config.metrics) .{ .files = metrics.items, .total = total } else null, .seams = seams, .test_inputs = test_inputs, .outside = outside, .not_reached = not_reached };
}

/// The places `config` names, made once for every file whose setting shares them.
fn placesOf(a: std.mem.Allocator, gpa: std.mem.Allocator, made: *std.ArrayList(*Places), config: rules.Config) sweep.CompileError!*const Places {
    for (made.items) |places| if (places.of(config)) return places;
    const places = try a.create(Places);
    places.* = try .init(gpa, config, null);
    errdefer places.deinit(gpa);
    try made.append(a, places);
    return places;
}

/// Whether the rules read all of `source`: where they did not, a site none of them met may still
/// be there.
fn wasRead(source: *const Project.Source) bool {
    return source.file.status == .parsed and source.file.zir != null and source.model.lowered_coverage != .budget_exhausted;
}

/// Each seam of `config` with the sites it held per rule; stale where every rule it names ran
/// over all of its files and it held none. The report outlives the configuration, so what it
/// says of one is its own copy.
fn seamCounts(runner: *const Runner, config: rules.Config, places: *const Places) error{OutOfMemory}![]const Report.SeamCount {
    const counts = try runner.a.alloc(Report.SeamCount, config.seams.len);
    for (config.seams, counts, 0..) |seam, *count, i| {
        const per_rule = try runner.a.alloc(Report.RuleSites, seam.rules.len);
        var total: usize = 0;
        var all_ran = true;
        for (seam.rules, per_rule) |name, *sites| {
            const id = rules.parseConfigured(name, runner.definitions);
            const held = if (id) |rule| runner.seam_sites.get(.{ i, rule }) orelse 0 else 0;
            sites.* = .{ .name = try runner.a.dupe(u8, name), .sites = held };
            total += held;
            all_ran = all_ran and id != null and config.has(id.?);
            for (runner.project.sources) |*source| {
                if (!source.input.selected or source.input.kind == .zon or wasRead(source)) continue;
                if (places.seamOf(source.input.place(), name) == i) all_ran = false;
            }
        }
        count.* = .{ .where = try runner.a.dupe(u8, seam.file orelse seam.module.?), .reason = try runner.a.dupe(u8, seam.reason), .rules = per_rule, .stale = all_ran and total == 0 };
    }
    return counts;
}

/// Each test input entry of `config` with the project's inputs it holds (the first entry that
/// holds an input counts it).
fn testInputCounts(a: std.mem.Allocator, project: *const Project, config: rules.Config, places: *const Places) error{OutOfMemory}![]const Report.TestInputCount {
    const counts = try a.alloc(Report.TestInputCount, config.test_inputs.len);
    for (config.test_inputs, counts) |entry, *count| count.* = .{ .pattern = try a.dupe(u8, entry.path orelse entry.module.?), .files = 0 };
    for (project.sources) |*source| if (places.testInput(source.input.place())) |i| {
        counts[i].files += 1;
    };
    return counts;
}

/// `config` with each package rule that is on by default selected at report level, where the
/// configuration takes package defaults (`Config.package_defaults`) and sets nothing for it.
fn withDefaults(a: std.mem.Allocator, config: rules.Config, definitions: []const rules.Definition) error{OutOfMemory}!rules.Config {
    if (!config.package_defaults) return config;
    var selections: std.ArrayList(rules.Config.Selection) = .empty;
    try selections.appendSlice(a, config.selections);
    for (definitions) |definition| {
        const declared_by = definition.declared orelse continue;
        if (!declared_by.default or config.enabled.isSet(@backingInt(definition.id))) continue;
        const named = for (config.selections) |selection| {
            if (selection.rule == definition.id) break true;
        } else false;
        if (!named) try selections.append(a, .{ .rule = definition.id, .level = .report });
    }
    var effective = config;
    effective.selections = selections.items;
    return effective;
}

/// The rules the project's packages declare (`PackageRules.table`), with the ids the run gives
/// them, for a caller that resolves rule names before the run (glint's command line).
pub fn packageRules(a: std.mem.Allocator, project: *const Project) RunError![]const rules.Definition {
    var typed: Typed = .{ .project = project, .gpa = a };
    defer typed.deinit();
    return declaredRules(&typed);
}

/// The rule id two of the project's packages declare (`PackageRules.clash`), for a caller to name
/// where `packageRules` or a run refuses the project; null where no two do.
pub fn packageClash(a: std.mem.Allocator, project: *const Project) RunError!?PackageRules.Clash {
    var typed: Typed = .{ .project = project, .gpa = a };
    defer typed.deinit();
    return PackageRules.clash(typed.gpa, project, try typed.memo(PackageRules.Memo));
}

/// Each part of a `lint_rules` this file declares that glint cannot read (PackageRules.Problem: a
/// reference that does not resolve, a rule no entry may name, ...), where it is written: the
/// declaring package's own run is incomplete, so its lint catches what would leave its rules
/// unread in the programs that import it.
fn declarationProblems(runner: *Runner, file: *const File) RunError!void {
    if (binding.member(runner.project, binding.rootOf(runner.project, runner.file), "lint_rules") == null) return;
    const declared = try PackageRules.of(runner.typed.gpa, runner.project, try runner.typed.memo(PackageRules.Memo), runner.file);
    const tree = &file.tree;
    for (declared.problems) |problem| if (problem.file == runner.file) {
        const start = tree.tokenStart(tree.firstToken(problem.node));
        runner.complete = false;
        try runner.malformed.append(runner.a, .{
            .why = try runner.a.print("{t}: glint does not read this part, so the programs that import this package do not know what it declares", .{problem.why}),
            .span = .{ .file = runner.file, .start = start, .end = start, .line = file.line(start) + 1, .column = file.column(start) },
            .of = .lint_rules,
        });
    };
}

/// One rule id two packages declare (`packageClash`), or more rules than ids, is no selection a run can
/// make.
fn declaredRules(typed: *Typed) RunError![]const rules.Definition {
    return PackageRules.table(typed.gpa, typed.project, try typed.memo(PackageRules.Memo)) catch |err| switch (err) {
        error.DuplicateRule, error.TooManyRules => error.InvalidSelection,
        else => |other| other,
    };
}

/// Only a rule that ran shows that a suppression of it suppresses nothing: each rule it names that
/// ran and met no site of its on the line, reported or counted, is stale. One for a rule this run does not enable is not
/// judged, and is counted as such; nor is one in a file the rules did not read (`wasRead`).
fn judgeSuppressions(runner: *Runner, file: *const File, known: []const rules.Definition) RunError!void {
    for (runner.suppressions) |suppression| {
        const start = suppression.comment.start;
        const span: Report.Span = .{ .file = runner.file, .start = start, .end = suppression.comment.end, .line = suppression.comment.line + 1, .column = file.column(start) };
        for (suppression.names(), suppression.matched[0..suppression.named_len], suppression.counted[0..suppression.named_len]) |rule, matched, counted| {
            if (matched != null or counted) continue;
            if (!runner.config.has(rule)) continue;
            if (runner.config.strict_suppressions) runner.complete = false;
            try runner.stale.append(runner.a, .{ .name = (rules.definition(rule, known) orelse return error.InvalidSelection).name, .span = span });
        }
    }
}

fn diagnosticLess(project: *const Project, lhs: Report.Diagnostic, rhs: Report.Diagnostic) bool {
    const order = std.mem.order(u8, project.at(lhs.span.file).input.name, project.at(rhs.span.file).input.name);
    if (order != .eq) return order == .lt;
    if (lhs.span.start != rhs.span.start) return lhs.span.start < rhs.span.start;
    return @backingInt(lhs.rule) < @backingInt(rhs.rule); // safe: enum identities index their owning frozen tables without narrowing.
}

fn emitRelated(self: *Runner, rule: rules.Rule, start: u32, end: u32, message: []const u8, related: []const Report.Span, fix: []const Report.Edit) Context.Error!void {
    if (!self.config.has(rule)) return;
    const file = self.project.at(self.file).file;
    const line = file.line(start);
    const metadata = rules.definition(rule, self.definitions) orelse return error.InvalidSelection;
    // A site in a seam the project declares for this rule is the seam's, counted, not reported.
    if (self.places.seamOf(self.project.at(self.file).input.place(), metadata.name)) |seam| {
        const held = try self.seam_sites.getOrPut(self.a, .{ seam, rule });
        held.value_ptr.* = if (held.found_existing) held.value_ptr.* + 1 else 1;
        return;
    }
    const span: Report.Span = .{ .file = self.file, .start = start, .end = end, .line = line + 1, .column = file.column(start) };
    const key = try self.a.print("{d} {d} {d} {d} {s}", .{ @backingInt(rule), @backingInt(self.file), start, end, message });
    const seen = try self.emitted.getOrPut(self.a, key);
    if (seen.found_existing) {
        const index = seen.value_ptr.* orelse return;
        const diagnostic = &self.diagnostics.items[index];
        var merged: std.ArrayList(Report.Span) = .empty;
        try merged.appendSlice(self.a, diagnostic.related);
        for (related) |each| {
            for (merged.items) |known| {
                if (std.meta.eql(known, each)) break;
            } else try merged.append(self.a, each);
        }
        diagnostic.related = merged.items;
        return;
    }
    seen.value_ptr.* = null;
    const diagnostic: Report.Diagnostic = .{ .rule = rule, .name = metadata.name, .rule_version = metadata.version, .class = switch (metadata.group) {
        .correctness => .correctness,
        .zig_style => .zig_style,
        .family_policy => .family_policy,
    }, .level = self.config.level(rule), .severity = if (rule == .Z003) .@"error" else .warning, .span = span, .message = try self.a.dupe(u8, message), .related = try self.a.dupe(Report.Span, related), .bug_class = metadata.purpose, .fix = if (fix.len != 0) try Fix.copy(self.a, fix) else &.{} };
    for (self.suppressions, 0..) |*suppression, index| {
        const matched = suppression.matches(rule, line, start) catch {
            // A second site of a rule the suppression names, on its line: it hides neither, so
            // both findings stand, and the suppression is malformed where it is written, once.
            if (!suppression.ambiguous) {
                suppression.ambiguous = true;
                self.complete = false;
                const comment = suppression.comment;
                try self.malformed.append(self.a, .{ .why = try self.a.print("names {s} for one site, and its line holds another: give each site its own line", .{metadata.name}), .span = .{ .file = self.file, .start = comment.start, .end = comment.end, .line = comment.line + 1, .column = file.column(comment.start) } });
            }
            // Each rule it names has its own first site.
            if (self.hidden.fetchRemove(.{ index, rule })) |first| {
                self.suppressed -= 1;
                try self.diagnostics.append(self.a, first.value);
            }
            break;
        };
        if (!matched) continue;
        self.suppressed += 1;
        try self.hidden.put(self.a, .{ index, rule }, diagnostic);
        return;
    }
    seen.value_ptr.* = self.diagnostics.items.len;
    try self.diagnostics.append(self.a, diagnostic);
}

fn sinkDiagnostic(sink: *Context.Sink, rule: rules.Rule, start: u32, end: u32, message: []const u8, related: []const Report.Span, fix: []const Report.Edit) Context.Error!void {
    const runner: *Runner = @fieldParentPtr("sink", sink);
    try runner.emitRelated(rule, start, end, message, related, fix);
}
fn sinkConfig(sink: *Context.Sink, file: Project.FileId) rules.Config {
    const runner: *Runner = @fieldParentPtr("sink", sink);
    for (runner.files) |setting| if (setting.file == file) return setting.config;
    return runner.base;
}
/// Whether a finding of `rule` at `start` of the current file would be suppressed: a
/// suppression naming it on its line.
fn sinkSuppresses(sink: *Context.Sink, rule: rules.Rule, start: u32) bool {
    const runner: *Runner = @fieldParentPtr("sink", sink);
    if (!runner.config.has(rule)) return false;
    const line = runner.project.at(runner.file).file.line(start);
    for (runner.suppressions) |suppression| if (suppression.applies(rule, line)) return true;
    return false;
}
/// A site of `rule` at `start` of the current file outside its language: counted once.
fn sinkOutside(sink: *Context.Sink, rule: rules.Rule, start: u32) Context.Error!void {
    const runner: *Runner = @fieldParentPtr("sink", sink);
    try runner.outside.count(runner.a, runner.file, rule, start);
    runner.countSuppressed(rule, start);
}
/// A site of `rule` at `start` of the current file in code no compiled root holds: counted once.
fn sinkNotReached(sink: *Context.Sink, rule: rules.Rule, start: u32) Context.Error!void {
    const runner: *Runner = @fieldParentPtr("sink", sink);
    try runner.not_reached.count(runner.a, runner.file, rule, start);
    runner.countSuppressed(rule, start);
}
/// A site of a hygiene rule at `start` of the current file that the rule cannot decide: neither
/// a finding nor counted, but a suppression covering it met a site of its rule.
fn sinkUndecided(sink: *Context.Sink, rule: rules.Rule, start: u32) Context.Error!void {
    const runner: *Runner = @fieldParentPtr("sink", sink);
    runner.countSuppressed(rule, start);
}
/// A site the run does not decide (counted, or a hygiene site left silent) that a suppression
/// covers: the suppression met a site of its rule, and is not stale.
fn countSuppressed(runner: *Runner, rule: rules.Rule, start: u32) void {
    if (!runner.config.has(rule)) return;
    const line = runner.project.at(runner.file).file.line(start);
    for (runner.suppressions) |*suppression| suppression.count(rule, line);
}
/// How many of `sites` each rule has, by the rule's name.
fn byName(runner: *const Runner, sites: *const Sites) error{OutOfMemory}![]const Report.RuleSites {
    const counts = try runner.a.alloc(Report.RuleSites, sites.counts.count());
    for (sites.counts.keys(), sites.counts.values(), counts) |rule, held, *count| {
        const named = rules.definition(rule, runner.definitions) orelse unreachable; // safe: a rule that ran is defined.
        count.* = .{ .name = named.name, .sites = held };
    }
    std.mem.sort(Report.RuleSites, counts, {}, struct {
        fn less(_: void, a: Report.RuleSites, b: Report.RuleSites) bool {
            return std.mem.lessThan(u8, a.name, b.name);
        }
    }.less);
    return counts;
}
fn sinkRefuse(sink: *Context.Sink, why: []const u8) Context.Error!void {
    const runner: *Runner = @fieldParentPtr("sink", sink);
    try runner.runError(why);
}
/// A run error of the current file, once for its words: the run is incomplete.
fn runError(runner: *Runner, why: []const u8) error{OutOfMemory}!void {
    runner.complete = false;
    for (runner.errors.items) |known| if (known.file != null and known.file.? == runner.file and std.mem.eql(u8, known.why, why)) return;
    try runner.errors.append(runner.a, .{ .file = runner.file, .why = try runner.a.dupe(u8, why) });
}
/// The parser's first error, in its words, at its line and column.
fn parseError(a: std.mem.Allocator, file: *const File) error{OutOfMemory}![]const u8 {
    const tree = &file.tree;
    if (tree.errors.len == 0) return "Zig's parser rejects it, so no rule read it";
    const first = tree.errors[0];
    const at = tree.tokenLocation(0, first.token);
    var out: std.Io.Writer.Allocating = .init(a);
    out.writer.print("{d}:{d}: ", .{ at.line + 1, at.column + 1 }) catch return error.OutOfMemory;
    tree.renderError(first, &out.writer) catch return error.OutOfMemory;
    out.writer.writeAll(": Zig's parser rejects it, so no rule read it") catch return error.OutOfMemory;
    return out.written();
}
fn validateRules(config: rules.Config, definitions: []const rules.Definition) error{InvalidSelection}!void {
    for (definitions, 0..) |definition, i| {
        if (@backingInt(definition.id) < 1000 or definition.name.len == 0 or definition.name.len > 64 or definition.purpose.len == 0 or definition.version == 0) return error.InvalidSelection; // safe: IDs below 1000 are reserved for built-ins.
        if (rules.Rule.parse(definition.name) != null or std.mem.startsWith(u8, definition.name, "Z") or std.mem.startsWith(u8, definition.name, "P") or std.mem.startsWith(u8, definition.name, "D")) return error.InvalidSelection;
        for (definition.name) |byte| if (!std.ascii.isAlphanumeric(byte) and byte != '_') return error.InvalidSelection;
        for (definitions[0..i]) |earlier| if (earlier.id == definition.id or std.mem.eql(u8, earlier.name, definition.name)) return error.InvalidSelection;
    }
    for (config.selections) |selection| {
        const metadata = rules.definition(selection.rule, definitions) orelse return error.InvalidSelection;
        if (metadata.report_only and selection.level == .gate) return error.InvalidSelection;
    }
    // A rule turned on by id from 1000 is one the caller compiled in or a package declares.
    var on = config.enabled.iterator(.{});
    while (on.next()) |index| {
        if (index < 1000) continue;
        if (rules.definition(@fromBackingInt(@as(u16, @intCast(index))), definitions) == null) return error.InvalidSelection;
    }
}

test "core diagnostics distinguish invalid parsing and unused imports" {
    var project = try Project.init(std.testing.allocator, &.{
        .{ .name = "syntax", .bytes = "const x = ;" },
        .{ .name = "bindings", .bytes = "const dep = @import(\"dep\"); const used = @import(\"used\"); pub fn f() void { _ = used; }" },
    }, &.{}, .{});
    defer project.deinit();
    var report = try run(std.testing.allocator, &project, .{});
    defer report.deinit();
    try std.testing.expectEqual(@as(usize, 2), report.diagnostics.len); // safe: explicit compile-time type selection; the value is representable in that type.
    try std.testing.expectEqual(rules.Rule.Z013, report.diagnostics[0].rule);
    try std.testing.expectEqual(rules.Rule.Z003, report.diagnostics[1].rule);
}

test "core diagnostics suppression cannot hide incomplete lowering" {
    var project = try Project.init(std.testing.allocator, &.{.{ .name = "root", .bytes = "fn f(x: u8) void {}" }}, &.{}, .{});
    defer project.deinit();
    var report = try run(std.testing.allocator, &project, .{});
    defer report.deinit();
    try std.testing.expect(!report.complete);
    try std.testing.expectEqual(@as(usize, 1), report.errors.len);
}

test "a ZON file is data: no rule runs on it and it stops no run" {
    var project = try Project.init(std.testing.allocator, &.{.{ .name = "k.zon", .bytes = ".{ .bytes = .{ 1, 2 } }", .kind = .zon }}, &.{}, .{});
    defer project.deinit();
    var report = try run(std.testing.allocator, &project, .{});
    defer report.deinit();
    try std.testing.expect(report.complete);
    try std.testing.expectEqual(0, report.errors.len);
    try std.testing.expectEqual(0, report.diagnostics.len);
}

test "the rules a package declares join the run's rules: selectable by id, and an id no rule has is refused" {
    var project = try Project.init(std.testing.allocator, &.{
        .{ .name = "root", .bytes = "pub fn f() void {}\n" },
        .{ .name = "pkg/root.zig", .package = "pkg", .fingerprint = 7, .selected = false, .bytes = "pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .X001, .name = \"raw\", .kind = .ban, .reads = .replaces, .default = true, .purpose = \"std's raw form\" }} };\n" },
    }, &.{}, .{});
    defer project.deinit();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const declared = try packageRules(arena.allocator(), &project);
    try std.testing.expectEqual(@as(usize, 1), declared.len);
    try std.testing.expectEqualStrings("X001", declared[0].name);
    try std.testing.expect(rules.parseConfigured("X001", declared).? == declared[0].id);
    var report = try run(std.testing.allocator, &project, .{ .config = .{ .enabled = .empty, .selections = &.{.{ .rule = declared[0].id, .level = .report }} } });
    defer report.deinit();
    try std.testing.expect(report.complete);
    var config: rules.Config = .{ .enabled = .empty };
    config.set(@fromBackingInt(2005), true);
    try std.testing.expectError(error.InvalidSelection, run(std.testing.allocator, &project, .{ .config = config }));
}

const reach_tests = struct {
    const syntactic: rules.Rule = @fromBackingInt(1000); // safe: a test's own extension identity.
    const typed: rules.Rule = @fromBackingInt(1001); // safe: a test's own extension identity.
    /// Each `marker` written: a ban that reads the syntax alone.
    fn written(c: *Context) Context.Error!void {
        const tree = &c.project.at(c.file).file.tree;
        for (0..tree.nodes.len) |i| {
            const node: std.zig.Ast.Node.Index = @fromBackingInt(@intCast(i)); // safe: a test's few nodes
            if (tree.nodeTag(node) != .identifier or !std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(node)), "marker")) continue;
            try c.at(syntactic, tree.nodeMainToken(node), "marker written");
        }
    }
    /// Each `marker` by what it resolves to: a ban that needs the site's declaration.
    fn resolved(c: *Context) Context.Error!void {
        const tree = &c.project.at(c.file).file.tree;
        for (0..tree.nodes.len) |i| {
            const node: std.zig.Ast.Node.Index = @fromBackingInt(@intCast(i)); // safe: a test's few nodes
            if (tree.nodeTag(node) != .identifier or !std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(node)), "marker")) continue;
            switch (try c.resolveIn(c.file, node)) {
                .unknown => |why| try c.unknownAt(typed, tree.nodeMainToken(node), why),
                else => try c.at(typed, tree.nodeMainToken(node), "marker resolved"),
            }
        }
    }
};
const counted_tests = struct {
    const id: rules.Rule = @fromBackingInt(1002); // safe: a test's own extension identity.
    /// Each `n` read: a finding unless the compilation types it a number; counted where its type is unknown.
    fn check(c: *Context) Context.Error!void {
        const tree = &c.project.at(c.file).file.tree;
        for (0..tree.nodes.len) |i| {
            const node: std.zig.Ast.Node.Index = @fromBackingInt(@intCast(i)); // safe: a test's few nodes
            if (tree.nodeTag(node) != .identifier or !std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(node)), "n")) continue;
            switch (try c.resolveIn(c.file, node)) {
                .unknown => |why| try c.unknownAt(id, tree.nodeMainToken(node), why),
                .primitive => {},
                else => try c.at(id, tree.nodeMainToken(node), "n is no number"),
            }
        }
    }
};
test "a suppression over a site its ban counts is met; where the compiled run decides the site clean, it is stale" {
    const gpa = std.testing.allocator;
    const bytes = try Compiled.Dwarf.sampleForTests(gpa);
    defer gpa.free(bytes);
    var compiled = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
    defer compiled.deinit();
    // The sample's lines: `first`, at 5, is held, its `n` a `usize`.
    const text = "// s\nconst other = @import(\"o.zig\");\npub const List = struct {\n    len: usize,\n    pub fn first(n: usize) usize { return n + marker; } // " ++ Suppression.keyword ++ ": NUMBER -- a count\n    pub fn second() usize { return marker; }\n};\nconst marker: usize = 1;\n";
    var project = try Project.init(gpa, &.{ .{ .name = "src/s.zig", .bytes = text }, .{ .name = "src/o.zig", .bytes = "// o\n" } }, &.{.{ .from = 0, .target = 1, .spelling = "o.zig" }}, .{});
    defer project.deinit();
    const project_rules = [_]Context.Rule{.{ .definition = .{ .id = counted_tests.id, .name = "NUMBER", .group = .family_policy, .purpose = "a ban that needs the site's type", .version = 1 }, .check = counted_tests.check }};
    const config: rules.Config = .{ .enabled = .empty, .selections = &.{.{ .rule = counted_tests.id, .level = .gate }}, .strict_suppressions = true };
    // Without roots the site is counted: the suppression met a site of its rule, and stands.
    var plain = try run(gpa, &project, .{ .config = config, .project_rules = &project_rules });
    defer plain.deinit();
    try std.testing.expect(plain.complete);
    try std.testing.expectEqual(@as(usize, 0), plain.stale_suppressions);
    try std.testing.expectEqual(@as(usize, 0), plain.diagnostics.len);
    try std.testing.expectEqual(@as(usize, 1), plain.not_reached.len);
    // The compiled run decides it: a number, clean, and the suppression suppresses nothing.
    var decided = try run(gpa, &project, .{ .config = config, .project_rules = &project_rules, .compiled = &.{&compiled} });
    defer decided.deinit();
    try std.testing.expectEqual(@as(usize, 0), decided.diagnostics.len);
    try std.testing.expectEqual(@as(usize, 0), decided.not_reached.len);
    try std.testing.expectEqual(@as(usize, 1), decided.stale_suppressions);
    try std.testing.expect(!decided.complete);
}
const undecided_tests = struct {
    const id: rules.Rule = @fromBackingInt(1003); // safe: a test's own extension identity.
    /// Each `n` read, as hygiene: a finding where the compilation types it no number, and a site
    /// it cannot decide where its type is unknown.
    fn check(c: *Context) Context.Error!void {
        const tree = &c.project.at(c.file).file.tree;
        for (0..tree.nodes.len) |i| {
            const node: std.zig.Ast.Node.Index = @fromBackingInt(@intCast(i)); // safe: a test's few nodes
            if (tree.nodeTag(node) != .identifier or !std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(node)), "n")) continue;
            switch (try c.resolveIn(c.file, node)) {
                .unknown => |why| try c.undecidedAt(id, tree.nodeMainToken(node), why),
                .primitive => {},
                else => try c.at(id, tree.nodeMainToken(node), "n is no number"),
            }
        }
    }
};
test "a suppression over a site its hygiene rule cannot decide is met, with no finding and the site counted not reached; where the compiled run decides the site clean, it is stale" {
    const gpa = std.testing.allocator;
    const bytes = try Compiled.Dwarf.sampleForTests(gpa);
    defer gpa.free(bytes);
    var compiled = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
    defer compiled.deinit();
    // The sample's lines: `first`, at 5, is held, its `n` a `usize`.
    const text = "// s\nconst other = @import(\"o.zig\");\npub const List = struct {\n    len: usize,\n    pub fn first(n: usize) usize { return n + marker; } // " ++ Suppression.keyword ++ ": WIDTH -- a count\n    pub fn second() usize { return marker; }\n};\nconst marker: usize = 1;\n";
    var project = try Project.init(gpa, &.{ .{ .name = "src/s.zig", .bytes = text }, .{ .name = "src/o.zig", .bytes = "// o\n" } }, &.{.{ .from = 0, .target = 1, .spelling = "o.zig" }}, .{});
    defer project.deinit();
    const project_rules = [_]Context.Rule{.{ .definition = .{ .id = undecided_tests.id, .name = "WIDTH", .group = .zig_style, .purpose = "hygiene that needs the site's type", .version = 1 }, .check = undecided_tests.check }};
    const config: rules.Config = .{ .enabled = .empty, .selections = &.{.{ .rule = undecided_tests.id, .level = .gate }}, .strict_suppressions = true };
    // Without roots the rule cannot decide the site: no finding, counted not reached, and the
    // suppression met a site of its rule, and stands.
    var plain = try run(gpa, &project, .{ .config = config, .project_rules = &project_rules });
    defer plain.deinit();
    try std.testing.expect(plain.complete);
    try std.testing.expectEqual(@as(usize, 0), plain.stale_suppressions);
    try std.testing.expectEqual(@as(usize, 0), plain.diagnostics.len);
    try std.testing.expectEqual(@as(usize, 1), plain.not_reached.len);
    try std.testing.expectEqual(@as(usize, 0), plain.outside.len);
    // The compiled run decides it: a number, clean, and the suppression suppresses nothing.
    var decided = try run(gpa, &project, .{ .config = config, .project_rules = &project_rules, .compiled = &.{&compiled} });
    defer decided.deinit();
    try std.testing.expectEqual(@as(usize, 0), decided.diagnostics.len);
    try std.testing.expectEqual(@as(usize, 1), decided.stale_suppressions);
    try std.testing.expect(!decided.complete);
}
test "with compiled roots, a syntactic ban reports in unreached code and a ban that needs a type counts its sites: not reached, or untyped where the compilation gives none" {
    const gpa = std.testing.allocator;
    const bytes = try Compiled.Dwarf.sampleForTests(gpa);
    defer gpa.free(bytes);
    var compiled = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
    defer compiled.deinit();
    // Lines as the sample compiles them: `first`, at 5, is held; `second`, at 6, is not. The
    // file-scope import no root holds (comptime-only) still names its mapped file: no run error.
    const text =
        \\// s
        \\const other = @import("o.zig");
        \\pub const List = struct {
        \\    len: usize,
        \\    pub fn first(n: usize) usize { return n + marker; }
        \\    pub fn second() usize { return marker; }
        \\};
        \\const marker: usize = 1;
        \\
    ;
    var project = try Project.init(gpa, &.{ .{ .name = "src/s.zig", .bytes = text }, .{ .name = "src/o.zig", .bytes = "// o\n" } }, &.{.{ .from = 0, .target = 1, .spelling = "o.zig" }}, .{});
    defer project.deinit();
    const project_rules = [_]Context.Rule{
        .{ .definition = .{ .id = reach_tests.syntactic, .name = "WRITTEN", .group = .family_policy, .purpose = "a ban read from the syntax", .version = 1 }, .check = reach_tests.written },
        .{ .definition = .{ .id = reach_tests.typed, .name = "RESOLVED", .group = .family_policy, .purpose = "a ban read from the site's declaration", .version = 1 }, .check = reach_tests.resolved },
    };
    const config: rules.Config = .{ .enabled = .empty, .selections = &.{ .{ .rule = reach_tests.syntactic, .level = .gate }, .{ .rule = reach_tests.typed, .level = .gate } } };
    var report = try run(gpa, &project, .{ .config = config, .project_rules = &project_rules, .compiled = &.{&compiled} });
    defer report.deinit();
    try std.testing.expectEqual(@as(usize, 0), report.errors.len);
    try std.testing.expect(report.complete);
    var by_rule = [_]usize{ 0, 0 };
    for (report.diagnostics) |d| {
        if (std.mem.eql(u8, d.name, "WRITTEN")) by_rule[0] += 1 else if (std.mem.eql(u8, d.name, "RESOLVED")) by_rule[1] += 1;
    }
    // The syntactic ban: both `marker`s, reached or not.
    try std.testing.expectEqual(@as(usize, 2), by_rule[0]);
    // The ban that needs a type: the reached one reads `marker`, a value the compiler fixed at
    // compile time and gave no type in the compilation (untyped), counted outside the ban; the
    // other is not reached. Neither is a finding, neither a pass.
    try std.testing.expectEqual(@as(usize, 0), by_rule[1]);
    try std.testing.expectEqual(@as(usize, 1), report.outside.len);
    try std.testing.expectEqualStrings("RESOLVED", report.outside[0].name);
    try std.testing.expectEqual(@as(usize, 1), report.outside[0].sites);
    try std.testing.expectEqual(@as(usize, 1), report.not_reached.len);
    try std.testing.expectEqualStrings("RESOLVED", report.not_reached[0].name);
    try std.testing.expectEqual(@as(usize, 1), report.not_reached[0].sites);
    // Without roots no type is the compiler's: both sites the ban reads are not reached.
    var plain = try run(gpa, &project, .{ .config = config, .project_rules = &project_rules });
    defer plain.deinit();
    try std.testing.expectEqual(@as(usize, 2), plain.diagnostics.len);
    try std.testing.expectEqual(@as(usize, 1), plain.not_reached.len);
    try std.testing.expectEqual(@as(usize, 2), plain.not_reached[0].sites);
}
test "P007 decides a cast of a *anyopaque on a compiled run: to a pointer to one item it is the owner recovery, to a many-item pointer a finding, neither counted" {
    const gpa = std.testing.allocator;
    const bytes = try Compiled.Dwarf.sampleForTests(gpa);
    defer gpa.free(bytes);
    var compiled = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
    defer compiled.deinit();
    // Lines as the sample declares them: List at 3, `erased` at 16.
    const recovery = "const owner: *List = @ptrCast(@alignCast(ctx));";
    const many = "const words: [*]usize = @ptrCast(@alignCast(ctx));";
    const text = "// s\n\npub const List = struct { len: usize };\n\n\n\n\n\n\n\n\n\n\n\n\n" ++
        "pub fn erased(ctx: *anyopaque) void { " ++ recovery ++ " " ++ many ++ " _ = owner; _ = words; }\n";
    var project = try Project.init(gpa, &.{.{ .name = "src/s.zig", .bytes = text }}, &.{}, .{});
    defer project.deinit();
    const config: rules.Config = .{ .enabled = .empty, .selections = &.{.{ .rule = .P007, .level = .gate }} };
    var decided = try run(gpa, &project, .{ .config = config, .compiled = &.{&compiled} });
    defer decided.deinit();
    try std.testing.expect(decided.complete);
    try std.testing.expectEqual(@as(usize, 0), decided.outside.len);
    try std.testing.expectEqual(@as(usize, 0), decided.not_reached.len);
    try std.testing.expectEqual(@as(usize, 1), decided.diagnostics.len);
    const at = std.mem.find(u8, text, many).? + std.mem.find(u8, many, "@ptrCast").?;
    try std.testing.expectEqual(at, decided.diagnostics[0].span.start);
    // Without roots nothing types `ctx`: both casts are counted, neither a finding.
    var plain = try run(gpa, &project, .{ .config = config });
    defer plain.deinit();
    try std.testing.expectEqual(@as(usize, 0), plain.diagnostics.len);
    try std.testing.expectEqual(@as(usize, 1), plain.not_reached.len);
    try std.testing.expectEqual(@as(usize, 2), plain.not_reached[0].sites);
}
test "a rule's run refuses a file AstGen refuses, though the run's roots hold its function: a rule reads no type of it" {
    const gpa = std.testing.allocator;
    const bytes = try Compiled.Dwarf.sampleForTests(gpa);
    defer gpa.free(bytes);
    var compiled = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
    defer compiled.deinit();
    // The sample's text, with an unused local after `first` on the same lines.
    const text = "// s\nconst other = @import(\"o.zig\");\npub const List = struct {\n    len: usize,\n    pub fn first(n: usize) usize { return n + marker; }\n    pub fn second() usize { const unused = 1; return marker; }\n};\nconst marker: usize = 1;\n";
    var project = try Project.init(gpa, &.{ .{ .name = "src/s.zig", .bytes = text }, .{ .name = "src/o.zig", .bytes = "// o\n" } }, &.{.{ .from = 0, .target = 1, .spelling = "o.zig" }}, .{});
    defer project.deinit();
    try std.testing.expectEqual(File.Status.invalid_lowering, project.at(project.sources[0].id).file.status);
    const project_rules = [_]Context.Rule{.{ .definition = .{ .id = counted_tests.id, .name = "NUMBER", .group = .family_policy, .purpose = "a ban that needs the site's type", .version = 1 }, .check = counted_tests.check }};
    const config: rules.Config = .{ .enabled = .empty, .selections = &.{.{ .rule = counted_tests.id, .level = .gate }}, .strict_suppressions = true };
    var report = try run(gpa, &project, .{ .config = config, .project_rules = &project_rules, .compiled = &.{&compiled} });
    defer report.deinit();
    // Neither decided nor counted: the site is unread, and the run is incomplete.
    try std.testing.expect(!report.complete);
    try std.testing.expectEqual(@as(usize, 0), report.diagnostics.len);
    try std.testing.expectEqual(@as(usize, 0), report.not_reached.len);
}
