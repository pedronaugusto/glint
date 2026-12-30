//! Selected rules share one frozen project and one fact resolver.
const std = @import("std");
const sweep = @import("sweep");
const binding = @import("binding.zig");
const answers = @import("compiled/Answers.zig");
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
const Known = @import("Known.zig");
const GovernedState = @import("GovernedState.zig");

/// The report's memory, and what the run keeps from one system to the next.
arena: std.heap.ArenaAllocator,
a: std.mem.Allocator,
gpa: std.mem.Allocator,
project: *const Project,
/// The settings of the file whose rules run.
config: rules.Config,
/// The configuration given for every file no `files` entry names.
base: rules.Config,
project_rules: []const Context.Rule,
/// The caller's `Io` (`Options.io`).
io: ?std.Io,
/// What the project's packages declare, which no compiled root says: read once for every system.
packages: Typed,
/// The patterns of the base configuration, and of each file's setting that names others.
made_places: std.ArrayList(*Places) = .empty,
base_places: *const Places = undefined,
reach: RuleReach,
/// The systems judged so far, each by its place here; null for roots that name none.
systems: std.ArrayList(?std.Target.Os.Tag) = .empty,
/// The system whose types the rules read, into `systems`.
system: usize = 0,
/// What each judged system's roots hold nothing of (`answers.Owner`), in the files read: all that
/// is kept of a system once its roots are gone.
unheld: std.AutoHashMapUnmanaged(struct { usize, Project.FileId, answers.Owner }, void) = .empty,
/// The files read, in the project's order.
reading: []Reading = &.{},
/// The one whose rules run.
current: *Reading = undefined,
metrics: std.ArrayList(Report.Metrics.File) = .empty,
total: Report.Metrics.Counts = .{},
diagnostics: std.ArrayList(Report.Diagnostic) = .empty,
/// Each finding made, by its rule, span and message. A finding is one however many times its rule
/// reaches it (a generic's instances, paths to one site, each system); the related spans of each
/// time are its.
emitted: std.StringHashMapUnmanaged(Emitted) = .empty,
/// Each fix given a site, with the systems whose types gave it (`fixKey`).
fixes: std.StringHashMapUnmanaged(SystemSet) = .empty,
errors: std.ArrayList(Report.RunError) = .empty,
suppressed: usize = 0,
stale: std.ArrayList(Report.Stale) = .empty,
/// Where the rules' findings come in; each callback gets the runner back from it.
sink: Context.Sink = .{ .diagnostic = sinkDiagnostic, .refuse = sinkRefuse, .config = sinkConfig, .suppresses = sinkSuppresses, .outside = sinkOutside, .not_reached = sinkNotReached, .unread = sinkUnread, .undecided = sinkUndecided },
malformed: std.ArrayList(Report.Malformed) = .empty,
complete: bool = true,
definitions: []const rules.Definition = &.{},
files: []const FileConfig,
/// The file whose rules run; set before each file's run, and read only during it.
file: Project.FileId = undefined,
/// What the seams and test inputs of `config` name; set with it before each file's run.
places: *const Places = undefined,
/// The sites each seam held, by seam (its index in the base configuration) and rule, each finding
/// counted once (`emitted`).
seam_sites: std.AutoHashMapUnmanaged(struct { usize, rules.Rule }, usize) = .empty,
/// Each site a rule found outside its language (`Context.unknownAt`), on whichever system.
outside: Sites = .empty,
/// Each site a rule read in code no compiled root holds (`binding.Unknown.not_reached`), with the
/// systems whose roots hold it not: one that any system's hold is not such a site.
not_reached: Sites = .empty,
/// Each site of a declared ban that only reports, which glint does not resolve (`Context.unknownAt`).
unread: Sites = .empty,
/// Each site a hygiene rule could not decide, kept where the run has known findings to judge.
undecided: Sites = .empty,
/// The package's known findings (`Options.known`).
known: []const Known.Entry = &.{},
/// The modules the run was not given (`Project.Input.unseen`), by name; with any, it is not the
/// package's whole lint, and calls no suppression and no seam stale.
unseen: []const []const u8 = &.{},
/// The rules suppressions name that nothing in the run declares, where a module is unseen.
undeclared: Suppression.Names = .empty,

/// A file the run reads: its settings, and what its suppressions met on the systems judged so far.
/// The run's own: `begin` makes them.
pub const Reading = struct {
    source: *const Project.Source,
    config: rules.Config,
    places: *const Places,
    suppressions: []Suppression,
    /// The findings each suppression hid of each rule, by its index: those of one site, more than
    /// one where the site's type gives each system its own words. Put back where the suppression
    /// meets a second site of that rule on its line, which leaves it hiding neither.
    hidden: std.AutoHashMapUnmanaged(struct { usize, rules.Rule }, std.ArrayList(Hidden)) = .empty,
};
/// Systems of a run, by their index in `systems`: each of Zig's once, or the one no root names.
const SystemSet = std.bit_set.Static(std.meta.tags(std.Target.Os.Tag).len);
/// A finding made: the index of its diagnostic, null where a suppression took it, and the systems
/// it was made on.
const Emitted = struct { diagnostic: ?usize, on: SystemSet };
const Hidden = struct { key: []const u8, diagnostic: Report.Diagnostic };
/// Sites of rules, each with the systems it was counted on.
const Sites = std.AutoHashMapUnmanaged(struct { Project.FileId, rules.Rule, u32 }, SystemSet);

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
    /// compiler's, and a site that needs one is not reached. Where they name their systems
    /// (`Compiled.system`, every one or none: else `InvalidSelection`), each system is judged with
    /// its own roots alone, and a finding says which it holds on (`Report.Diagnostic.systems`). The
    /// order they are given in changes nothing.
    compiled: []const *const Compiled = &.{},
    /// The findings the package knows of: those an entry holds are none of the report's, and an entry that
    /// holds no longer is said (`Report.Known`).
    known: []const Known.Entry = &.{},
};
pub const FileConfig = struct { file: Project.FileId, config: rules.Config };

/// Runs the checks `options` selects over one frozen project: its rules and levels, the compiled
/// project rules, per-file settings and the caller's `Io` to ask for a cancel.
pub fn run(gpa: std.mem.Allocator, project: *const Project, options: Options) RunError!Report {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const tags = try a.alloc(?std.Target.Os.Tag, options.compiled.len);
    for (options.compiled, tags) |root, *tag| tag.* = root.system;
    var runner: Runner = undefined;
    try runner.begin(gpa, project, options);
    defer runner.deinit();
    for (try inOrder(a, tags)) |tag| {
        var roots: std.ArrayList(*const Compiled) = .empty;
        for (options.compiled) |root| if (root.system == tag) try roots.append(a, root);
        try runner.judge(tag, roots.items);
    }
    return runner.finish();
}

/// The systems a run judges, of those its roots name (null: a root that names none): each once, in
/// Zig's order of them, so what a run says never depends on the order it was given. One with no
/// name where there is no root; `InvalidSelection` where some name theirs and some do not.
pub fn inOrder(a: std.mem.Allocator, tags: []const ?std.Target.Os.Tag) error{ OutOfMemory, InvalidSelection }![]const ?std.Target.Os.Tag {
    var systems: std.ArrayList(?std.Target.Os.Tag) = .empty;
    for (tags) |tag| {
        if ((tag == null) != (tags[0] == null)) return error.InvalidSelection;
        if (std.mem.findScalar(?std.Target.Os.Tag, systems.items, tag) == null) try systems.append(a, tag);
    }
    if (systems.items.len == 0) try systems.append(a, null);
    std.mem.sort(?std.Target.Os.Tag, systems.items, {}, struct {
        fn less(_: void, x: ?std.Target.Os.Tag, y: ?std.Target.Os.Tag) bool {
            return @backingInt(x orelse return false) < @backingInt(y orelse return false);
        }
    }.less);
    return systems.items;
}

/// Starts a run in place, for a caller that holds one system's roots at a time: `judge` once for
/// each system, in `inOrder`'s order, then `finish`; `deinit` after either. `Options.compiled` is
/// not read here: each `judge` is given its own.
pub fn begin(runner: *Runner, gpa: std.mem.Allocator, project: *const Project, options: Options) RunError!void {
    const config = options.config;
    try config.validate();
    for (options.files, 0..) |setting, i| {
        // An id of another project.
        if (@backingInt(setting.file) >= project.count()) return error.InvalidHandle;
        for (options.files[0..i]) |earlier| if (setting.file == earlier.file) return error.InvalidSelection;
    }
    runner.* = .{ .arena = .init(gpa), .a = undefined, .gpa = gpa, .project = project, .config = config, .base = config, .project_rules = options.project_rules, .io = options.io, .known = options.known, .packages = undefined, .reach = .init(gpa, project), .files = options.files };
    const a = runner.arena.allocator();
    runner.a = a;
    runner.packages = .{ .project = project, .gpa = a, .compiled = &.{} };
    errdefer runner.deinit();
    runner.base_places = try placesOf(a, gpa, &runner.made_places, config);
    // The caller's rules, then those the project's packages declare (`PackageRules.table`).
    const declared = try declaredRules(&runner.packages);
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
    var unseen: std.ArrayList([]const u8) = .empty;
    for (project.sources) |*source| if (source.input.unseen) try unseen.append(a, try a.dupe(u8, source.input.stem));
    runner.unseen = unseen.items;
    var reading: std.ArrayList(Reading) = .empty;
    // A ZON file is data, not code: no rule runs on it and it raises no run error;
    // what it holds is read through the value an import of it resolves to.
    for (project.sources) |*source| if (source.input.selected and source.input.kind != .zon) try reading.append(a, try runner.opened(source));
    runner.reading = reading.items;
}

/// Gives back what the run holds; the report `finish` returned is its caller's, freed before or
/// after.
pub fn deinit(runner: *Runner) void {
    runner.closePlaces();
    runner.reach.deinit();
    runner.arena.deinit();
    runner.* = undefined;
}

fn closePlaces(runner: *Runner) void {
    for (runner.made_places.items) |places| places.deinit(runner.gpa);
    runner.made_places = .empty;
}

/// `source` as the run reads it: its settings, its suppressions, and what is wrong with it
/// whatever the system.
fn opened(runner: *Runner, source: *const Project.Source) RunError!Reading {
    const a = runner.a;
    const file = source.file;
    runner.file = source.id;
    runner.config = try withDefaults(a, runner.base, runner.definitions);
    for (runner.files) |setting| if (setting.file == runner.file) {
        runner.config = try withDefaults(a, setting.config, runner.definitions);
    };
    try runner.config.validate();
    try validateRules(runner.config, runner.definitions);
    var malformed: std.ArrayList(Suppression.Malformed) = .empty;
    const reading: Reading = .{ .source = source, .config = runner.config, .places = try placesOf(a, runner.gpa, &runner.made_places, runner.config), .suppressions = try Suppression.parseConfigured(a, file, runner.definitions, &malformed, if (runner.unseen.len != 0) &runner.undeclared else null) };
    for (malformed.items) |entry| {
        runner.complete = false;
        const begins = entry.comment.start;
        try runner.malformed.append(a, .{ .why = entry.why, .span = .{ .file = runner.file, .start = begins, .end = entry.comment.end, .line = entry.comment.line + 1, .column = file.column(begins) } });
    }
    switch (file.status) {
        .parsed => try runner.declarationProblems(file),
        // The compiler would refuse it too: the bans read none of it.
        .invalid_syntax => try runner.runError(try parseError(a, file)),
        .invalid_lowering => try runner.runError("Zig's AstGen rejects it, so no rule read it: `zig ast-check` names the error"),
        .budget_exhausted => try runner.runError("its front-end work ran out of budget, so no rule read it"),
    }
    if (file.status == .parsed and source.model.lowered_coverage == .budget_exhausted) try runner.runError("its lowering ran out of budget, so no rule read all of it");
    if (file.status == .parsed and file.zir == null) try runner.runError("its semantic lowering was not asked for, so the rules that read it did not run");
    return reading;
}

/// Runs the rules over every file with the types `compiled` gives, one system's roots (`tag`, null
/// where they name none): each system is judged apart, so no rule reads two systems' types of one
/// site. Once for each system; nothing of `compiled` is kept, so its roots can go before the next's
/// are read.
pub fn judge(runner: *Runner, tag: ?std.Target.Os.Tag, compiled: []const *const Compiled) RunError!void {
    for (runner.systems.items) |known| if (known == null or tag == null or known == tag) return error.InvalidSelection;
    const first = runner.systems.items.len == 0;
    runner.system = runner.systems.items.len;
    try runner.systems.append(runner.a, tag);
    // The types, and what a rule keeps of them (`Typed.memo`), for as long as the roots are held.
    var types: std.heap.ArenaAllocator = .init(runner.gpa);
    defer types.deinit();
    var typed: Typed = .{ .project = runner.project, .gpa = types.allocator(), .compiled = compiled };
    // A rule's own memory for one file (`Context.allocator`), given back when the rule is done
    // with the file: what a rule keeps past that is a `Typed.memo` and what it holds on
    // `Typed.gpa`, a finding copied by the sink. Its pages are unmapped when it is reset, so what
    // a rule kept by mistake faults where it is read again, not reads memory given to another.
    var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch.deinit();
    for (runner.reading) |*reading| {
        if (runner.io) |io| try io.checkCancel();
        const source = reading.source;
        runner.current = reading;
        runner.file = source.id;
        runner.config = reading.config;
        runner.places = reading.places;
        var context: Context = .{ .allocator = scratch.allocator(), .backing = runner.gpa, .project = runner.project, .file = runner.file, .config = runner.config, .test_input = runner.places.testInput(source.input.place()) != null, .held = Context.hold(&typed), .definitions = runner.definitions, .sink = &runner.sink, .compiled = runner.project_rules };
        try Builtins.check(&context);
        // What a run counts of a file is of its text, whatever the system.
        if (runner.base.metrics and first) {
            const counts = try Metrics.count(&context);
            runner.total.add(counts);
            try runner.metrics.append(runner.a, .{ .file = runner.file, .counts = counts });
        }
        _ = scratch.reset(.free_all);
        if (source.file.status != .parsed) continue;
        try runner.packageChecks(&context, &scratch);
        for (runner.project_rules) |rule| {
            if (!runner.config.has(rule.definition.id)) continue;
            try rule.check(&context);
            _ = scratch.reset(.free_all);
        }
        // Roots that name no system are the only ones a run has: nothing to join with.
        if (tag == null) continue;
        for (try answers.owners(scratch.allocator(), runner.project, runner.file)) |owner| {
            const reach = try answers.reachOf(scratch.allocator(), runner.project, typed.rootsOf(runner.file), runner.file, owner) orelse continue;
            if (reach == .not_reached) try runner.unheld.put(runner.a, .{ runner.system, runner.file, owner }, {});
        }
        _ = scratch.reset(.free_all);
    }
}

/// The report of the systems judged. It outlives the run; nothing is judged after it.
pub fn finish(runner: *Runner) RunError!Report {
    const a = runner.a;
    for (runner.reading) |*reading| {
        if (reading.source.file.status != .parsed) runner.complete = false;
        if (!wasRead(reading.source)) continue;
        runner.file = reading.source.id;
        runner.config = reading.config;
        if (runner.unseen.len == 0) try runner.judgeSuppressions(reading);
    }
    if (runner.base.strict_suppressions and runner.stale.items.len != 0) runner.complete = false;
    try runner.nameSystems();
    std.mem.sort(Report.Diagnostic, runner.diagnostics.items, runner.project, diagnosticLess);
    // In the files' order, whichever system met each: a file's own in the order they were met.
    std.mem.sort(Report.RunError, runner.errors.items, {}, struct {
        fn less(_: void, x: Report.RunError, y: Report.RunError) bool {
            return @backingInt(x.file orelse return false) < @backingInt(y.file orelse return false);
        }
    }.less);
    std.mem.sort(Report.Malformed, runner.malformed.items, {}, struct {
        fn less(_: void, x: Report.Malformed, y: Report.Malformed) bool {
            return @backingInt(x.span.file) < @backingInt(y.span.file);
        }
    }.less);
    // Everything the report holds is made before the arena is handed to it: what is allocated
    // after the copy would be lost with the arena's earlier state.
    const known = try runner.holdKnown();
    if (known.gone.len != 0) runner.complete = false;
    const seams = try runner.seamCounts(try withDefaults(a, runner.base, runner.definitions), runner.base_places);
    const test_inputs = try testInputCounts(a, runner.project, runner.base, runner.base_places);
    const outside = try runner.byName(&runner.outside, .any);
    const not_reached = try runner.byName(&runner.not_reached, .every);
    const unread = try runner.byName(&runner.unread, .any);
    // The places are in it too, and what they hold is not.
    runner.closePlaces();
    const arena = runner.arena;
    runner.arena = .init(runner.gpa);
    return .{ .arena = arena, .snapshot = runner.project.identity, .diagnostics = runner.diagnostics.items, .errors = runner.errors.items, .suppressed = runner.suppressed, .stale_suppressions = runner.stale.items.len, .stale = runner.stale.items, .malformed = runner.malformed.items, .complete = runner.complete, .metrics = if (runner.base.metrics) .{ .files = runner.metrics.items, .total = runner.total } else null, .seams = seams, .test_inputs = test_inputs, .outside = outside, .not_reached = not_reached, .unread = unread, .not_seen = .{ .modules = runner.unseen, .rules = runner.undeclared.keys() }, .known = known };
}

/// The sites met of one entry of the known findings, by where each starts, and how many the rule left
/// undecided on the same line of code.
const Met = struct { starts: std.ArrayList(u32) = .empty, open: u32 = 0, holds: bool = false };

/// Takes the findings the known ones hold out of the report's, and says which entries hold no longer. An
/// entry is not judged where the run cannot say: its rule did not run on the file, the file was not read
/// or not checked, a module is unseen, or the rule left as many sites of that line undecided.
fn holdKnown(runner: *Runner) error{OutOfMemory}!Report.Known {
    if (runner.known.len == 0) return .{};
    const a = runner.a;
    var met: std.StringHashMapUnmanaged(Met) = .empty;
    for (runner.known) |entry| try met.put(a, try entry.key(a), .{});
    var files: std.StringHashMapUnmanaged(Project.FileId) = .empty;
    for (runner.project.sources) |*source| if (try runner.base_places.pathOf(a, source.input.place())) |path| try files.put(a, path, source.id);
    for (runner.diagnostics.items) |found| {
        const at = met.getPtr(try runner.knownKey(found.rule, found.span.file, found.span.start) orelse continue) orelse continue;
        if (std.mem.findScalar(u32, at.starts.items, found.span.start) == null) try at.starts.append(a, found.span.start);
    }
    for ([_]*const Sites{ &runner.outside, &runner.not_reached, &runner.unread, &runner.undecided }) |sites| {
        var each = sites.iterator();
        while (each.next()) |site| {
            if (sites == &runner.not_reached and site.value_ptr.count() != runner.systems.items.len) continue;
            const file, const rule, const start = site.key_ptr.*;
            if (met.getPtr(try runner.knownKey(rule, file, start) orelse continue)) |at| at.open += 1;
        }
    }
    var unread: std.ArrayList(usize) = .empty;
    var over: std.ArrayList(Report.Known.Over) = .empty;
    var gone: std.ArrayList(Report.Known.Gone) = .empty;
    var held: std.array_hash_map.String(usize) = .empty;
    for (runner.known, 0..) |entry, index| {
        const at = met.getPtr(try entry.key(a)).?; // unreachable: put above
        const file = files.get(entry.file) orelse {
            try unread.append(a, index);
            continue;
        };
        const reading = for (runner.reading) |*reading| {
            if (reading.source.id == file) break reading;
        } else continue;
        const found: u32 = @intCast(at.starts.items.len);
        const rule, const path, const code = .{ try a.dupe(u8, entry.rule), try a.dupe(u8, entry.file), try a.dupe(u8, entry.code) };
        if (found > entry.count) {
            const lines = try a.alloc(u32, found);
            for (at.starts.items, lines) |start, *line| line.* = reading.source.file.line(start) + 1;
            try over.append(a, .{ .rule = rule, .file = path, .code = code, .count = entry.count, .lines = lines });
            continue;
        }
        at.holds = true;
        if (found != 0) (try held.getOrPutValue(a, rule, 0)).value_ptr.* += found;
        if (found + at.open >= entry.count or runner.unseen.len != 0 or !wasRead(reading.source)) continue;
        // A rule nothing in the run declares finds nothing; one that did not run may.
        if (rules.parseConfigured(entry.rule, runner.definitions)) |id| if (!reading.config.has(id)) continue;
        try gone.append(a, .{ .rule = rule, .file = path, .code = code, .count = entry.count, .there = found + at.open });
    }
    var kept: std.ArrayList(Report.Diagnostic) = .empty;
    var findings: std.ArrayList(Report.Diagnostic) = .empty;
    for (runner.diagnostics.items) |found| {
        const at: ?*const Met = if (try runner.knownKey(found.rule, found.span.file, found.span.start)) |key| met.getPtr(key) else null;
        try (if (at != null and at.?.holds) &findings else &kept).append(a, found); // unreachable: tested
    }
    runner.diagnostics = kept;
    const counts = try a.alloc(Report.RuleSites, held.count());
    for (held.keys(), held.values(), counts) |name, sites, *count| count.* = .{ .name = name, .sites = sites };
    std.mem.sort(Report.RuleSites, counts, {}, siteNameLess);
    return .{ .held = counts, .findings = findings.items, .over = over.items, .gone = gone.items, .unread = unread.items };
}

/// `Known.Entry.key` of a site of `rule`; null for one outside the configuration's directory.
fn knownKey(runner: *Runner, rule: rules.Rule, file: Project.FileId, start: u32) error{OutOfMemory}!?[]const u8 {
    const path = try runner.base_places.pathOf(runner.a, runner.project.at(file).input.place()) orelse return null;
    const definition = rules.definition(rule, runner.definitions) orelse return null;
    return try (Known.Entry{ .rule = definition.name, .file = path, .code = try Known.codeOf(runner.a, runner.project, file, start) }).key(runner.a);
}

/// The rules packages declare, each run over `context`'s file by the engine of what it reads.
fn packageChecks(runner: *Runner, context: *Context, scratch: *std.heap.ArenaAllocator) RunError!void {
    for (runner.definitions) |definition| {
        const declared_by = definition.declared orelse continue;
        if (!runner.config.has(definition.id)) continue;
        // A package's rules bind the files whose module graph has the package, each revision
        // of it read as that revision declares the rule.
        for (std.meta.tags(rules.Reads)) |reads| {
            const here = (try runner.reach.within(scratch.allocator(), runner.file, definition, declared_by, reads)) orelse continue;
            switch (reads) {
                .replaces => try Replaced.check(context, here),
                .governed => try GovernedState.check(context, here),
                .exits => try GovernedState.exits(context, here),
                .layouts => try Layouts.check(context, here),
            }
            _ = scratch.reset(.free_all);
        }
    }
}

/// Gives each finding the systems it holds on, where the run judged others it does not, and lets
/// its fix go where it is not right on every system judged: each other one must leave the site out
/// of its roots, or give the site the same fix, in whatever words its type puts the finding.
fn nameSystems(runner: *Runner) error{OutOfMemory}!void {
    const systems = runner.systems.items;
    if (systems.len < 2) return;
    var each = runner.emitted.valueIterator();
    while (each.next()) |emitted| {
        const diagnostic = &runner.diagnostics.items[emitted.diagnostic orelse continue];
        if (emitted.on.count() != systems.len) {
            var tags: std.ArrayList(std.Target.Os.Tag) = .empty;
            for (systems, 0..) |system, i| if (emitted.on.isSet(i)) try tags.append(runner.a, system.?); // unreachable: two systems are each named (judge)
            diagnostic.systems = tags.items;
        }
        if (diagnostic.fix.len == 0) continue;
        const span = diagnostic.span;
        const given = runner.fixes.get(try runner.fixKey(diagnostic.rule, span.file, span.start, diagnostic.fix)).?; // unreachable: emitRelated put each finding's
        // No owner, a container's own field: held wherever the file is.
        const owner = answers.ownerAt(runner.project, span.file, span.start);
        for (0..systems.len) |i| {
            if (given.isSet(i)) continue;
            if (owner == null or !runner.unheld.contains(.{ i, span.file, owner.? })) diagnostic.fix = &.{};
        }
    }
}

/// A fix of a site, as `fixes` names it.
fn fixKey(runner: *Runner, rule: rules.Rule, file: Project.FileId, start: u32, fix: []const Report.Edit) error{OutOfMemory}![]const u8 {
    var key: std.ArrayList(u8) = .empty;
    try key.print(runner.a, "{d} {d} {d}", .{ @backingInt(rule), @backingInt(file), start });
    for (fix) |edit| try key.print(runner.a, " {d} {d} {} {d}:{s}", .{ edit.start, edit.end, edit.nests, edit.text.len, edit.text });
    return key.items;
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
        var all_ran = runner.unseen.len == 0;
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
    const typed = &runner.packages;
    const declared = try PackageRules.of(typed.gpa, runner.project, try typed.memo(PackageRules.Memo), runner.file);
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
fn judgeSuppressions(runner: *Runner, reading: *const Reading) RunError!void {
    const file = reading.source.file;
    for (reading.suppressions) |suppression| {
        const start = suppression.comment.start;
        const span: Report.Span = .{ .file = runner.file, .start = start, .end = suppression.comment.end, .line = suppression.comment.line + 1, .column = file.column(start) };
        for (suppression.names(), suppression.matched[0..suppression.named_len], suppression.counted[0..suppression.named_len]) |rule, matched, counted| {
            if (matched != null or counted) continue;
            if (!runner.config.has(rule)) continue;
            if (runner.config.strict_suppressions) runner.complete = false;
            try runner.stale.append(runner.a, .{ .name = (rules.definition(rule, runner.definitions) orelse return error.InvalidSelection).name, .span = span });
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
    const span: Report.Span = .{ .file = self.file, .start = start, .end = end, .line = line + 1, .column = file.column(start) };
    const key = try self.a.print("{d} {d} {d} {d} {s}", .{ @backingInt(rule), @backingInt(self.file), start, end, message });
    if (fix.len != 0) {
        const given = try self.fixes.getOrPutValue(self.a, try self.fixKey(rule, self.file, start, fix), .empty);
        given.value_ptr.set(self.system);
    }
    const seen = try self.emitted.getOrPut(self.a, key);
    if (seen.found_existing) {
        seen.value_ptr.on.set(self.system);
        const index = seen.value_ptr.diagnostic orelse return;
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
    seen.value_ptr.* = .{ .diagnostic = null, .on = .empty };
    seen.value_ptr.on.set(self.system);
    // A site in a seam the project declares for this rule is the seam's, counted, not reported.
    if (self.places.seamOf(self.project.at(self.file).input.place(), metadata.name)) |seam| {
        const held = try self.seam_sites.getOrPutValue(self.a, .{ seam, rule }, 0);
        held.value_ptr.* += 1;
        return;
    }
    const diagnostic: Report.Diagnostic = .{ .rule = rule, .name = metadata.name, .rule_version = metadata.version, .class = switch (metadata.group) {
        .correctness => .correctness,
        .zig_style => .zig_style,
        .family_policy => .family_policy,
    }, .level = self.config.level(rule), .severity = if (rule == .Z003) .@"error" else .warning, .span = span, .message = try self.a.dupe(u8, message), .related = try self.a.dupe(Report.Span, related), .bug_class = metadata.purpose, .fix = if (fix.len != 0) try Fix.copy(self.a, fix) else &.{} };
    for (self.current.suppressions, 0..) |*suppression, index| {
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
            if (self.current.hidden.fetchRemove(.{ index, rule })) |first| for (first.value.items) |hid| {
                self.suppressed -= 1;
                self.emitted.getPtr(hid.key).?.diagnostic = self.diagnostics.items.len; // unreachable: a hidden finding was emitted
                try self.diagnostics.append(self.a, hid.diagnostic);
            };
            break;
        };
        if (!matched) continue;
        self.suppressed += 1;
        const hid = try self.current.hidden.getOrPutValue(self.a, .{ index, rule }, .empty);
        try hid.value_ptr.append(self.a, .{ .key = key, .diagnostic = diagnostic });
        return;
    }
    self.emitted.getPtr(key).?.diagnostic = self.diagnostics.items.len; // unreachable: put above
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
    for (runner.current.suppressions) |suppression| if (suppression.applies(rule, line)) return true;
    return false;
}
/// A site of `rule` at `start` of the current file outside its language: counted once.
fn sinkOutside(sink: *Context.Sink, rule: rules.Rule, start: u32) Context.Error!void {
    const runner: *Runner = @fieldParentPtr("sink", sink);
    try runner.countSite(&runner.outside, rule, start);
    runner.countSuppressed(rule, start);
}
/// A site of `rule` at `start` of the current file in code no compiled root holds: counted once.
fn sinkNotReached(sink: *Context.Sink, rule: rules.Rule, start: u32) Context.Error!void {
    const runner: *Runner = @fieldParentPtr("sink", sink);
    try runner.countSite(&runner.not_reached, rule, start);
    runner.countSuppressed(rule, start);
}
/// A site of a declared ban that only reports at `start` of the current file, which glint does not
/// resolve: counted once.
fn sinkUnread(sink: *Context.Sink, rule: rules.Rule, start: u32) Context.Error!void {
    const runner: *Runner = @fieldParentPtr("sink", sink);
    try runner.countSite(&runner.unread, rule, start);
    runner.countSuppressed(rule, start);
}
/// A site of a hygiene rule at `start` of the current file that the rule cannot decide: neither
/// a finding nor counted, but a suppression covering it met a site of its rule.
fn sinkUndecided(sink: *Context.Sink, rule: rules.Rule, start: u32) Context.Error!void {
    const runner: *Runner = @fieldParentPtr("sink", sink);
    if (runner.known.len != 0) try runner.countSite(&runner.undecided, rule, start);
    runner.countSuppressed(rule, start);
}
/// A site the run does not decide (counted, or a hygiene site left silent) that a suppression
/// covers: the suppression met a site of its rule, and is not stale.
fn countSuppressed(runner: *Runner, rule: rules.Rule, start: u32) void {
    if (!runner.config.has(rule)) return;
    const line = runner.project.at(runner.file).file.line(start);
    for (runner.current.suppressions) |*suppression| suppression.count(rule, line);
}
/// Counts a site of `rule` at `start` of the current file on the current system.
fn countSite(runner: *Runner, sites: *Sites, rule: rules.Rule, start: u32) error{OutOfMemory}!void {
    const site = try sites.getOrPutValue(runner.a, .{ runner.file, rule, start }, .empty);
    site.value_ptr.set(runner.system);
}
/// How many of `sites` each rule has, by the rule's name: those counted on any system, or on
/// every one the run judged.
fn byName(runner: *const Runner, sites: *const Sites, on: enum { any, every }) error{OutOfMemory}![]const Report.RuleSites {
    var held: std.array_hash_map.Auto(rules.Rule, usize) = .empty;
    var each = sites.iterator();
    while (each.next()) |site| {
        if (on == .every and site.value_ptr.count() != runner.systems.items.len) continue;
        const count = try held.getOrPutValue(runner.a, site.key_ptr[1], 0);
        count.value_ptr.* += 1;
    }
    const counts = try runner.a.alloc(Report.RuleSites, held.count());
    for (held.keys(), held.values(), counts) |rule, sites_held, *count| {
        const named = rules.definition(rule, runner.definitions) orelse unreachable; // safe: a rule that ran is defined.
        count.* = .{ .name = named.name, .sites = sites_held };
    }
    std.mem.sort(Report.RuleSites, counts, {}, siteNameLess);
    return counts;
}
fn siteNameLess(_: void, a: Report.RuleSites, b: Report.RuleSites) bool {
    return std.mem.lessThan(u8, a.name, b.name);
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
const system_tests = struct {
    const id: rules.Rule = @fromBackingInt(1004); // safe: a test's own extension identity.
    /// Each `n` the compilation types unsigned, with a fix, and each `marker` written.
    fn check(c: *Context) Context.Error!void {
        const tree = &c.project.at(c.file).file.tree;
        for (0..tree.nodes.len) |i| {
            const node: std.zig.Ast.Node.Index = @fromBackingInt(@intCast(i)); // safe: a test's few nodes
            if (tree.nodeTag(node) != .identifier) continue;
            const token = tree.nodeMainToken(node);
            const start = tree.tokenStart(token);
            if (std.mem.eql(u8, tree.tokenSlice(token), "marker")) try c.at(id, token, "marker written");
            if (!std.mem.eql(u8, tree.tokenSlice(token), "n")) continue;
            switch (try c.resolveIn(c.file, node)) {
                .unknown => |why| try c.unknownAt(id, token, why),
                .primitive => |name| if (name[0] == 'u') try c.emitFixed(id, start, start + 1, "n is unsigned", &.{}, &.{.{ .start = start, .end = start + 1, .text = "0" }}),
                else => {},
            }
        }
    }
};
const system_words = struct {
    const id: rules.Rule = @fromBackingInt(1005); // safe: a test's own extension identity.
    /// Each `n`, by the type the compilation gives it, and each `marker` written.
    fn check(c: *Context) Context.Error!void {
        const tree = &c.project.at(c.file).file.tree;
        for (0..tree.nodes.len) |i| {
            const node: std.zig.Ast.Node.Index = @fromBackingInt(@intCast(i)); // safe: a test's few nodes
            if (tree.nodeTag(node) != .identifier) continue;
            const token = tree.nodeMainToken(node);
            if (std.mem.eql(u8, tree.tokenSlice(token), "marker")) try c.at(id, token, "marker written");
            if (!std.mem.eql(u8, tree.tokenSlice(token), "n")) continue;
            switch (try c.resolveIn(c.file, node)) {
                .primitive => |name| try c.at(id, token, name),
                else => {},
            }
        }
    }
};
test "a suppression hides its site on every system, whatever words each gives it, and where its line holds another site every one of them stands" {
    const gpa = std.testing.allocator;
    const bytes = try Compiled.Dwarf.sampleForTests(gpa);
    defer gpa.free(bytes);
    const signed = try gpa.dupe(u8, bytes);
    defer gpa.free(signed);
    signed[std.mem.find(u8, signed, "usize").?] = 'i'; // unreachable: the sample's first type
    var windows = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
    defer windows.deinit();
    windows.system = .windows;
    var linux = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, signed), "/pkg");
    defer linux.deinit();
    linux.system = .linux;
    const project_rules = [_]Context.Rule{.{ .definition = .{ .id = system_words.id, .name = "WORDS", .group = .family_policy, .purpose = "what each system calls a type", .version = 1 }, .check = system_words.check }};
    const config: rules.Config = .{ .enabled = .empty, .selections = &.{.{ .rule = system_words.id, .level = .gate }} };
    for ([_]struct { value: []const u8, found: usize, suppressed: usize }{
        .{ .value = "n + 1", .found = 0, .suppressed = 2 },
        .{ .value = "n + marker", .found = 3, .suppressed = 0 },
    }) |case| {
        const text = try std.mem.concatWithSentinel(gpa, u8, &.{ "// s\n\npub const List = struct {\n    len: usize,\n    pub fn first(n: usize) usize { return ", case.value, "; } " ++ Suppression.opening ++ "WORDS -- either type\n    pub fn second(n: usize) usize { return n; }\n};\nconst marker: usize = 1;\n" }, 0);
        defer gpa.free(text);
        var project = try Project.init(gpa, &.{.{ .name = "src/s.zig", .bytes = text }}, &.{}, .{});
        defer project.deinit();
        var report = try run(gpa, &project, .{ .config = config, .project_rules = &project_rules, .compiled = &.{ &windows, &linux } });
        defer report.deinit();
        try std.testing.expectEqual(case.found, report.diagnostics.len);
        try std.testing.expectEqual(case.suppressed, report.suppressed);
        try std.testing.expectEqual(0, report.stale_suppressions);
        for (report.diagnostics) |diagnostic| {
            const on: []const std.Target.Os.Tag = if (std.mem.eql(u8, diagnostic.message, "usize")) &.{.windows} else if (std.mem.eql(u8, diagnostic.message, "isize")) &.{.linux} else &.{};
            try std.testing.expectEqualSlices(std.Target.Os.Tag, on, diagnostic.systems);
        }
    }
}
/// A rule whose every `n` has a fix, on whichever system: in one wording or the system's own, and
/// one edit or the system's own.
fn SystemFixes(comptime number: u16, comptime own_words: bool, comptime own_fix: bool) type {
    return struct {
        const id: rules.Rule = @fromBackingInt(number); // safe: a test's own extension identity.
        fn check(c: *Context) Context.Error!void {
            const tree = &c.project.at(c.file).file.tree;
            for (0..tree.nodes.len) |i| {
                const node: std.zig.Ast.Node.Index = @fromBackingInt(@intCast(i)); // safe: a test's few nodes
                if (tree.nodeTag(node) != .identifier or !std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(node)), "n")) continue;
                const start = tree.tokenStart(tree.nodeMainToken(node));
                switch (try c.resolveIn(c.file, node)) {
                    .primitive => |name| try c.emitFixed(id, start, start + 1, if (own_words) name else "a number", &.{}, &.{.{ .start = start, .end = start + 1, .text = if (own_fix) name else "0" }}),
                    else => {},
                }
            }
        }
    };
}
test "a fix stays only where every system that holds its site gives the site that fix, whatever the words of each" {
    const gpa = std.testing.allocator;
    const bytes = try Compiled.Dwarf.sampleForTests(gpa);
    defer gpa.free(bytes);
    const signed = try gpa.dupe(u8, bytes);
    defer gpa.free(signed);
    signed[std.mem.find(u8, signed, "usize").?] = 'i'; // unreachable: the sample's first type
    var windows = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
    defer windows.deinit();
    windows.system = .windows;
    var linux = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, signed), "/pkg");
    defer linux.deinit();
    linux.system = .linux;
    const text = "// s\n\npub const List = struct {\n    len: usize,\n    pub fn first(n: usize) usize { return n + 1; }\n    pub fn second(n: usize) usize { return n; }\n};\n";
    var project = try Project.init(gpa, &.{.{ .name = "src/s.zig", .bytes = text }}, &.{}, .{});
    defer project.deinit();
    inline for (.{ .{ false, false, 1, true }, .{ false, true, 1, false }, .{ true, false, 2, true }, .{ true, true, 2, false } }, 1006..) |case, number| {
        const own_words, const own_fix, const found: usize, const stays = case;
        const rule = SystemFixes(number, own_words, own_fix);
        const project_rules = [_]Context.Rule{.{ .definition = .{ .id = rule.id, .name = "FIXES", .group = .family_policy, .purpose = "a fix each system may give another", .version = 1 }, .check = rule.check }};
        const config: rules.Config = .{ .enabled = .empty, .selections = &.{.{ .rule = rule.id, .level = .gate }} };
        for ([_][]const *const Compiled{ &.{ &windows, &linux }, &.{ &linux, &windows }, &.{&windows} }) |roots| {
            var report = try run(gpa, &project, .{ .config = config, .project_rules = &project_rules, .compiled = roots });
            defer report.deinit();
            try std.testing.expectEqual(if (roots.len == 1) 1 else found, report.diagnostics.len);
            for (report.diagnostics) |diagnostic| try std.testing.expectEqual(stays or roots.len == 1, diagnostic.fix.len != 0);
        }
    }
}
test "a run and its report are freed in either order, and a system is judged once" {
    const gpa = std.testing.allocator;
    var project = try Project.init(gpa, &.{.{ .name = "src/s.zig", .bytes = "//! S.\npub fn f() void {}\n" }}, &.{}, .{});
    defer project.deinit();
    for ([_]bool{ true, false }) |report_first| {
        var runner: Runner = undefined;
        try runner.begin(gpa, &project, .{ .config = .{ .seams = &.{.{ .file = "src/s.zig", .rules = &.{"P007"}, .reason = "the seam" }} } });
        var held = true;
        defer if (held) runner.deinit();
        try runner.judge(.linux, &.{});
        try runner.judge(.windows, &.{});
        try std.testing.expectError(error.InvalidSelection, runner.judge(.linux, &.{}));
        try std.testing.expectError(error.InvalidSelection, runner.judge(null, &.{}));
        var report = try runner.finish();
        if (!report_first) {
            runner.deinit();
            held = false;
        }
        defer report.deinit();
        try std.testing.expect(report.complete);
        try std.testing.expectEqual(1, report.seams.len);
    }
}
test "each system's roots are judged apart: a finding names the systems it holds on where it does not hold on all, its fix goes where another's hold the site, and a site one system's hold is reached" {
    const gpa = std.testing.allocator;
    const bytes = try Compiled.Dwarf.sampleForTests(gpa);
    defer gpa.free(bytes);
    // Another system's object, whose `n` is signed, and one that holds nothing of the file.
    const signed = try gpa.dupe(u8, bytes);
    defer gpa.free(signed);
    signed[std.mem.find(u8, signed, "usize").?] = 'i'; // unreachable: the sample's first type
    const nothing = try Compiled.Dwarf.unnamedForTests(gpa, &.{});
    defer gpa.free(nothing);
    var roots: [3]Compiled = undefined;
    var made: usize = 0;
    defer for (roots[0..made]) |*root| root.deinit();
    for ([_][]const u8{ bytes, signed, nothing }, [_]std.Target.Os.Tag{ .windows, .linux, .macos }) |object, system| {
        roots[made] = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, object), "/pkg");
        roots[made].system = system;
        made += 1;
    }
    const windows = &roots[0];
    const linux = &roots[1];
    const macos = &roots[2];
    const text = "// s\n\npub const List = struct {\n    len: usize,\n    pub fn first(n: usize) usize { return n + marker; }\n    pub fn second(n: usize) usize { return n; }\n};\nconst marker: usize = 1;\n";
    var project = try Project.init(gpa, &.{.{ .name = "src/s.zig", .bytes = text }}, &.{}, .{});
    defer project.deinit();
    const project_rules = [_]Context.Rule{.{ .definition = .{ .id = system_tests.id, .name = "SIGN", .group = .family_policy, .purpose = "what one system's types make wrong", .version = 1 }, .check = system_tests.check }};
    const config: rules.Config = .{ .enabled = .empty, .selections = &.{.{ .rule = system_tests.id, .level = .gate }} };
    const Case = struct { roots: []const *const Compiled, on: ?[]const std.Target.Os.Tag, fixes: bool };
    for ([_]Case{
        // Wrong on Windows and right on Linux, whichever is given first: the fix would break Linux.
        .{ .roots = &.{ windows, linux }, .on = &.{.windows}, .fixes = false },
        .{ .roots = &.{ linux, windows }, .on = &.{.windows}, .fixes = false },
        // The other system's roots never hold the site.
        .{ .roots = &.{ windows, macos }, .on = &.{.windows}, .fixes = true },
        // One system judged, by one root or two: nothing to tell apart.
        .{ .roots = &.{windows}, .on = &.{}, .fixes = true },
        .{ .roots = &.{ windows, windows }, .on = &.{}, .fixes = true },
        .{ .roots = &.{ linux, macos }, .on = null, .fixes = false },
    }) |case| {
        var report = try run(gpa, &project, .{ .config = config, .project_rules = &project_rules, .compiled = case.roots });
        defer report.deinit();
        // `marker`, which no type decides, holds on every system.
        const found: usize = if (case.on == null) 1 else 2;
        try std.testing.expectEqual(found, report.diagnostics.len);
        try std.testing.expectEqualStrings("marker written", report.diagnostics[found - 1].message);
        try std.testing.expectEqual(0, report.diagnostics[found - 1].systems.len);
        if (case.on) |on| {
            try std.testing.expectEqualStrings("n is unsigned", report.diagnostics[0].message);
            try std.testing.expectEqualSlices(std.Target.Os.Tag, on, report.diagnostics[0].systems);
            try std.testing.expectEqual(case.fixes, report.diagnostics[0].fix.len != 0);
        }
        // `second`'s `n`, which no system's roots hold: `first`'s is held by one at least.
        try std.testing.expectEqual(1, report.not_reached.len);
        try std.testing.expectEqual(1, report.not_reached[0].sites);
    }
    // Three systems in every order they can be given: one report, byte for byte, and what holds on
    // two of them is in it once.
    var first: ?[]const u8 = null;
    defer if (first) |rendered| gpa.free(rendered);
    for ([_][3]*const Compiled{ .{ windows, linux, macos }, .{ windows, macos, linux }, .{ linux, windows, macos }, .{ linux, macos, windows }, .{ macos, windows, linux }, .{ macos, linux, windows } }) |order| {
        var report = try run(gpa, &project, .{ .config = config, .project_rules = &project_rules, .compiled = &order });
        defer report.deinit();
        var rendered: std.Io.Writer.Allocating = .init(gpa);
        defer rendered.deinit();
        try report.write(&rendered.writer, &project, .json);
        try std.testing.expectEqual(2, report.diagnostics.len);
        if (first) |expected| try std.testing.expectEqualStrings(expected, rendered.written()) else first = try rendered.toOwnedSlice();
    }
    // A root that names no system beside one that does is no system's.
    roots[1].system = null;
    try std.testing.expectError(error.InvalidSelection, run(gpa, &project, .{ .config = config, .project_rules = &project_rules, .compiled = &.{ windows, linux } }));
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
