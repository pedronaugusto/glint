//! A package's lint: what is linted, how each rule weighs and what each file is held to, read from
//! its `glint.json` and its `build.zig.zon`. The command line, a gate and an editor read one
//! `Policy`, so each judges a site alike. Bytes in: the caller reads the files, and says what is
//! wrong where it says anything.
const std = @import("std");
const aegis = @import("aegis");
const sweep = @import("sweep");
const rules = @import("Rule.zig");
const Package = @import("Package.zig");
const manifest_reader = @import("manifest.zig");
const Places = @import("Places.zig");
const Project = @import("Project.zig");
const Allocator = std.mem.Allocator;
const Config = rules.Config;
const Level = Config.Level;
const Rule = rules.Rule;
const Policy = @This();

/// Private: what the policy owns, at one address: a pattern keeps its allocator. The functions here
/// are the way in.
state: *State,

/// Where the document and the manifest are, from the package's directory.
pub const document_path = "glint.json";
pub const manifest_path = "build.zig.zon";

/// What the levels start from.
pub const Profile = enum {
    /// No rule.
    none,
    /// Z003 and Z013 at gate, and what packages declare as `standard` has it.
    core,
    /// Correctness at gate, the style, dead code and glint's bans reported. Of what packages declare,
    /// a ban on their governed types' internals is at gate and the rest reported. A document that names
    /// no profile has this one.
    standard,
    /// `standard`, with glint's bans (P007, P008, P009) and every ban a package declares at gate.
    strict,
    /// Every reviewed rule but the opt-in ones reported, and what packages declare on by default.
    reviewed,

    /// Where the profile holds a rule of glint's own or one a package declares; a rule compiled
    /// into the linter is the project's, whose level no profile says.
    pub fn level(profile: Profile, definition: rules.Definition) Level {
        return if (definition.declared) |declared| declaredIn(profile, declared) else levelIn(profile, definition.id);
    }
};
/// What a file is: a test by its name, what tests use (`test_support`), or neither.
pub const Kind = enum { production, test_file, support };
/// Why a file is linted: the package ships it, or the repository keeps it beside.
pub const Scope = enum { ships, kept };

/// A file kept as its upstream wrote it: where it comes from, how the upstream's copy is verified,
/// and that copy's SHA-256 in hex. While the file is the copy (`unchanged`), its verification is
/// the reason every finding in it carries, and no fix writes it.
pub const Vendored = struct {
    path: []const u8,
    upstream: []const u8,
    verification: []const u8,
    sha256: [64]u8,

    /// Whether `bytes`, the file's, are the upstream's copy.
    pub fn unchanged(entry: Vendored, bytes: []const u8) bool {
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
        return std.ascii.eqlIgnoreCase(&std.fmt.bytesToHex(digest, .lower), &entry.sha256);
    }
};

/// A file or a directory the lint reads the Zig files of, from the package's directory, `/`
/// between its parts, `""` for the whole of it. `named`: as `paths` wrote it, for a caller to
/// refuse one that is not there.
pub const Root = struct { path: []const u8, scope: Scope, named: ?[]const u8 = null };

pub const Options = struct {
    diagnostics: ?*Diagnostics = null,
    /// Whether the run read every package the lint's files reach (`resolve`). Where it did not, a name
    /// that no rule has may be one a package declares: it is let stand, and `undeclared` gives it.
    packages_read: bool = true,
};
/// `InvalidConfiguration` comes with at least one refusal in `Options.diagnostics`.
pub const Error = error{ InvalidConfiguration, OutOfMemory };

/// What a document cannot have (a refusal), and what is said and holds (a note), in the order
/// read. It owns its messages.
pub const Diagnostics = struct {
    gpa: Allocator,
    problems: std.ArrayList(Problem) = .empty,

    pub const Problem = struct {
        kind: enum { refusal, note },
        /// What it is about: `glint.json`, `build.zig.zon`, or the rules compiled into the linter.
        file: File,
        message: []const u8,
    };
    pub const File = enum { document, manifest, project_rules };

    pub fn init(gpa: Allocator) Diagnostics {
        return .{ .gpa = gpa };
    }
    pub fn deinit(d: *Diagnostics) void {
        for (d.problems.items) |problem| d.gpa.free(problem.message);
        d.problems.deinit(d.gpa);
        d.* = undefined;
    }
    pub fn items(d: *const Diagnostics) []const Problem {
        return d.problems.items;
    }
};

/// Where the parts of a read say what is wrong, and how many of them were refusals.
const Told = struct {
    out: ?*Diagnostics,
    refusals: usize = 0,

    fn refuse(told: *Told, file: Diagnostics.File, comptime fmt: []const u8, args: anytype) error{OutOfMemory}!void {
        told.refusals += 1;
        const out = told.out orelse return;
        try out.problems.ensureUnusedCapacity(out.gpa, 1);
        out.problems.appendAssumeCapacity(.{ .kind = .refusal, .file = file, .message = try out.gpa.print(fmt, args) });
    }
    fn note(told: *Told, file: Diagnostics.File, comptime fmt: []const u8, args: anytype) error{OutOfMemory}!void {
        const out = told.out orelse return;
        try out.problems.ensureUnusedCapacity(out.gpa, 1);
        out.problems.appendAssumeCapacity(.{ .kind = .note, .file = file, .message = try out.gpa.print(fmt, args) });
    }
};

/// Private: a rule named by the document that glint does not have: a package's or the linter's,
/// until `resolve` reads those.
pub const Setting = struct { id: []const u8, level: Level };
/// One function's own length: the file it is in, from the package's directory, and why.
pub const Exception = struct { path: []const u8, function: []const u8, lines: u32, reason: []const u8 };

/// `glint.json`.
const Document = struct {
    profile: []const u8 = "standard",
    rules: []const Setting = &.{},
    sources: []const []const u8 = &.{"src"},
    paths: []const []const u8 = &.{},
    test_support: []const []const u8 = &.{"src/testing/**"},
    max_line_length: u32 = 100,
    max_function_lines: u32 = 120,
    max_parameters: u32 = 7,
    max_nesting: u32 = 5,
    max_stack_array: u64 = 64 * 1024,
    function_exceptions: []const Exception = &.{},
    vendored: []const struct { path: []const u8, upstream: []const u8, verification: []const u8, sha256: []const u8 } = &.{},
    disallowed: []const Config.Disallowed = &.{},
    strict_suppressions: ?bool = null,
    metrics: ?bool = null,
    seams: []const Config.Seam = &.{},
    test_inputs: []const Config.TestInput = &.{},
    known: ?[]const u8 = null,
};

/// Files that are tests by their name, at any depth.
const test_names = [_][]const u8{ "**/*_test.zig", "**/test_*.zig", "**/tests.zig" };
/// The directories a repository keeps code in beside what it ships.
const code_directories = [_][]const u8{ "examples", "ci", "conformance", "bench" };
/// glint's own bans, which hold what a package ships, as those packages declare do.
const shipped_bans = [_]Rule{ .P007, .P008, .P009 };

/// Private: what a `Policy` holds, which its functions read and write.
pub const State = struct {
    arena: std.heap.ArenaAllocator,
    profile: Profile = .standard,
    base: Config = .none(),
    /// The document's rule settings `resolve` has yet to find a rule for.
    pending: []const Setting = &.{},
    declared: []const rules.Definition = &.{},
    /// The declared bans the text report gives one line each (`summed`).
    summed: []const Rule = &.{},
    resolved: bool = false,
    sources: []const []const u8 = &.{},
    exceptions: []const Exception = &.{},
    vendored: []const Vendored = &.{},
    /// `test_names`, then `test_support`, as text and compiled.
    test_paths: []const []const u8 = &.{},
    tests: []const sweep.Pattern = &.{},
    /// What `.paths` ships, each as Zig resolves it: the bans' scope, which no setting narrows.
    shipped: []const []const u8 = &.{},
    roots: []const Root = &.{},
    known: ?[]const u8 = null,
};

/// The policy of `document`, `glint.json`'s bytes (null: the package has none, which is every
/// default), and `manifest`, `build.zig.zon`'s. With no manifest every file counts as shipped, and
/// a note says so; one that cannot be read is refused. Nothing given is kept.
pub fn read(gpa: Allocator, document: ?[]const u8, manifest: ?[]const u8, options: Options) Error!Policy {
    var told: Told = .{ .out = options.diagnostics };
    const state = try gpa.create(State);
    errdefer gpa.destroy(state);
    state.* = .{ .arena = .init(gpa) };
    errdefer state.arena.deinit();
    const a = state.arena.allocator();
    try readManifest(&told, state, a, manifest);
    const given: Document = if (document) |bytes| try parse(&told, a, bytes) orelse return error.InvalidConfiguration else .{};
    try readLevels(&told, state, a, given);
    try readFiles(&told, state, a, given);
    try readOptions(&told, state, a, given);
    if (told.refusals != 0) return error.InvalidConfiguration;
    return .{ .state = state };
}

pub fn deinit(policy: *Policy) void {
    const gpa = policy.state.arena.child_allocator;
    policy.state.arena.deinit();
    gpa.destroy(policy.state);
    policy.* = undefined;
}

fn parse(told: *Told, a: Allocator, bytes: []const u8) error{OutOfMemory}!?Document {
    var scanner: std.json.Scanner = .initCompleteInput(a, bytes);
    var at: std.json.Diagnostics = .{};
    scanner.enableDiagnostics(&at);
    return std.json.parseFromTokenSourceLeaky(Document, a, &scanner, .{ .allocate = .alloc_always }) catch |err| {
        const line, const column = .{ at.getLine(), at.getColumn() };
        switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.UnknownField => try told.refuse(.document, "{d}:{d}: a key glint does not have", .{ line, column }),
            error.DuplicateField => try told.refuse(.document, "{d}:{d}: a key given twice", .{ line, column }),
            error.MissingField => try told.refuse(.document, "{d}:{d}: an entry that lacks a key it needs", .{ line, column }),
            error.InvalidEnumTag => try told.refuse(.document, "{d}:{d}: a level is off, report or gate", .{ line, column }),
            else => try told.refuse(.document, "{d}:{d}: not the JSON glint reads ({t})", .{ line, column, err }),
        }
        return null;
    };
}

fn readManifest(told: *Told, state: *State, a: Allocator, manifest: ?[]const u8) error{OutOfMemory}!void {
    const bytes = manifest orelse {
        state.shipped = &.{""};
        return told.note(.manifest, "none here: every file linted is held to what a package ships", .{});
    };
    if (!std.unicode.utf8ValidateSlice(bytes)) return told.refuse(.manifest, "not UTF-8", .{});
    var said: []const u8 = "";
    const package = manifest_reader.read(a, bytes, .required, &said) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidManifest => return told.refuse(.manifest, "{s}:{s}", .{ manifest_path, said }),
    };
    state.shipped = try allResolved(a, package.paths);
}

fn readLevels(told: *Told, state: *State, a: Allocator, given: Document) error{OutOfMemory}!void {
    state.profile = std.meta.stringToEnum(Profile, given.profile) orelse unknown: {
        try told.refuse(.document, "profile `{s}` is not one glint has: none, core, standard, strict or reviewed", .{given.profile});
        break :unknown .standard;
    };
    var selections: std.ArrayList(Config.Selection) = .empty;
    for (std.meta.tags(Rule)) |rule| {
        const level = levelIn(state.profile, rule);
        if (level != .off) try selections.append(a, .{ .rule = rule, .level = level });
    }
    var pending: std.ArrayList(Setting) = .empty;
    for (given.rules, 0..) |setting, i| {
        const twice = for (given.rules[0..i]) |earlier| {
            if (std.mem.eql(u8, earlier.id, setting.id)) break true;
        } else false;
        if (twice) {
            try told.refuse(.document, "{s} is listed twice in `rules`", .{setting.id});
            continue;
        }
        const rule = Rule.parse(setting.id) orelse {
            // A name of glint's own form that glint does not have is no package's either.
            if (rules.ownForm(setting.id)) try told.refuse(.document, "`{s}` is not a rule glint has", .{setting.id}) else try pending.append(a, setting);
            continue;
        };
        try lowered(told, setting, levelIn(state.profile, rule), state.profile);
        try setLevel(a, &selections, rule, setting.level);
    }
    state.base.selections = selections.items;
    // What a package declares joins in `resolve`, at the level the profile and the document give it.
    state.base.package_defaults = false;
    state.pending = pending.items;
}

/// Says a rule set below what the profile gives it.
fn lowered(told: *Told, setting: Setting, given: Level, profile: Profile) error{OutOfMemory}!void {
    if (@backingInt(setting.level) >= @backingInt(given)) return;
    try told.note(.document, "{s} is set to {t}, below the {t} the profile `{t}` gives it", .{ setting.id, setting.level, given, profile });
}

fn setLevel(a: Allocator, selections: *std.ArrayList(Config.Selection), rule: Rule, level: Level) error{OutOfMemory}!void {
    for (selections.items) |*selection| if (selection.rule == rule) {
        selection.level = level;
        return;
    };
    try selections.append(a, .{ .rule = rule, .level = level });
}

/// Where `profile` holds one of glint's own rules.
fn levelIn(profile: Profile, rule: Rule) Level {
    switch (profile) {
        .none => return .off,
        .core => return switch (rule) {
            .Z003, .Z013 => .gate,
            else => .off,
        },
        .reviewed => return if (rule.optIn()) .off else .report,
        .standard, .strict => {},
    }
    return switch (rule) {
        // What is wrong whatever the house style, or stops the build under the next Zig (Z034).
        .Z003, .Z011, .Z013, .Z026, .Z034, .P005, .P006, .P014, .Z044, .Z049, .Z052, .Z053, .Z058, .Z059 => .gate,
        .P007, .P008, .P009, .Z069 => if (profile == .strict) .gate else .report,
        .P003, .D001, .Z001, .Z005, .Z006, .Z009, .Z012, .Z014, .Z016, .Z031, .Z032 => .report,
        // Off until a package asks for it by name.
        .Z024, .Z035, .Z036, .Z037, .Z038, .Z039, .Z040, .Z041, .Z042, .Z043, .Z045, .Z046, .Z047, .Z048, .Z051, .Z054, .Z055, .Z056, .Z057, .Z060, .Z062, .Z063, .Z064, .Z065, .Z067, .Z068, .Z070, .Z071, .Z072, .Z073, .Z074, .P010, .P011, .P012, .P013 => .off,
        // No rule of glint's own.
        _ => .off,
    };
}

/// Where `profile` holds a rule a package declares. A ban on the internals of the package's governed types
/// speaks of code that uses them and is at gate; one on what the package replaces speaks of a whole
/// program, which says itself (`strict`, or the package's name in `rules`) that it is held to it.
fn declaredIn(profile: Profile, declared: rules.Definition.Declared) Level {
    if (!declared.default) return .off;
    return switch (profile) {
        .none => .off,
        .reviewed => .report,
        .core, .standard => if (declared.kind == .ban and declared.reads == .governed) .gate else .report,
        .strict => if (declared.kind == .ban) .gate else .report,
    };
}

fn readFiles(told: *Told, state: *State, a: Allocator, given: Document) error{OutOfMemory}!void {
    state.sources = try allResolved(a, given.sources);
    state.test_paths = try std.mem.concat(a, []const u8, &.{ &test_names, given.test_support });
    const tests = try a.alloc(sweep.Pattern, state.test_paths.len);
    for (state.test_paths, tests) |text, *pattern| {
        var problem: sweep.Diagnostics = .{};
        pattern.* = sweep.Pattern.compile(a, text, .{ .diagnostics = &problem }) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidPattern, error.PatternTooLong => {
                try refusePattern(told, "test_support", text, problem);
                // The refusal ends the read; a pattern stands in until then.
                pattern.* = sweep.Pattern.compile(a, "x", .{}) catch return error.OutOfMemory;
                continue;
            },
        };
    }
    state.tests = tests;
    var looked: std.ArrayList(Root) = .empty;
    for (state.shipped) |path| try looked.append(a, .{ .path = path, .scope = .ships });
    try looked.append(a, .{ .path = "build.zig", .scope = .ships });
    for (code_directories) |path| try looked.append(a, .{ .path = path, .scope = .kept });
    for (given.paths) |path| {
        if (path.len == 0) try told.refuse(.document, "`paths` names files and directories, and one of its entries is empty", .{});
        try looked.append(a, .{ .path = try resolvedPath(a, path), .scope = .kept, .named = path });
    }
    state.roots = looked.items;
    const copies = try a.alloc(Vendored, given.vendored.len);
    for (given.vendored, copies) |entry, *copy| {
        copy.* = .{ .path = try resolvedPath(a, entry.path), .upstream = trimmed(entry.upstream), .verification = trimmed(entry.verification), .sha256 = @splat('0') };
        var digest: [32]u8 = undefined;
        const hex = entry.sha256.len == 64 and if (std.fmt.hexToBytes(&digest, entry.sha256)) |_| true else |_| false;
        if (hex) copy.sha256 = entry.sha256[0..64].*;
        if (!hex or copy.path.len == 0 or copy.upstream.len == 0 or copy.verification.len == 0) try told.refuse(.document, "vendored: `{s}` needs its upstream, its verification and the SHA-256 of the upstream's file, 64 hex digits", .{entry.path});
    }
    state.vendored = copies;
}

fn readOptions(told: *Told, state: *State, a: Allocator, given: Document) error{OutOfMemory}!void {
    const base = &state.base;
    const strict = state.profile == .standard or state.profile == .strict;
    base.strict_suppressions = given.strict_suppressions orelse strict;
    base.metrics = given.metrics orelse strict;
    base.max_line_length = given.max_line_length;
    base.max_function_lines = given.max_function_lines;
    base.max_parameters = given.max_parameters;
    base.max_nesting = given.max_nesting;
    base.max_stack_array = given.max_stack_array;
    if (given.max_function_lines == 0) try told.refuse(.document, "`max_function_lines` is a line count over 0", .{});
    const apart = try a.dupe(Exception, given.function_exceptions);
    for (apart, 0..) |*entry, i| {
        entry.path = try resolvedPath(a, entry.path);
        entry.reason = trimmed(entry.reason);
        if (entry.path.len == 0 or entry.function.len == 0 or entry.lines == 0 or entry.reason.len == 0) try told.refuse(.document, "function_exceptions: `{s}` in `{s}` needs its path, its function, a line count over 0 and a reason", .{ entry.function, entry.path });
        for (apart[0..i]) |earlier| if (std.mem.eql(u8, earlier.path, entry.path) and std.mem.eql(u8, earlier.function, entry.function)) try told.refuse(.document, "function_exceptions: `{s}` in `{s}` is listed twice", .{ entry.function, entry.path });
    }
    state.exceptions = apart;
    if (given.known) |path| {
        const resolved = try resolvedPath(a, path);
        if (resolved.len == 0 or std.Io.Dir.path.isAbsolutePosix(resolved) or std.mem.startsWith(u8, resolved, "..")) try told.refuse(.document, "known: `{s}` is no file of the package", .{path});
        state.known = resolved;
    }
    // Each entry by itself, so the one that is wrong is the one named.
    const before = told.refusals;
    for (given.seams, 0..) |seam, i| (Config{ .seams = &.{seam} }).validate() catch
        try told.refuse(.document, "seams[{d}]: a seam names one `file` or one `module`, the rules it is for, and a reason", .{i});
    for (given.test_inputs, 0..) |entry, i| (Config{ .test_inputs = &.{entry} }).validate() catch
        try told.refuse(.document, "test_inputs[{d}]: an entry names one `path` or one `module`", .{i});
    for (given.disallowed, 0..) |entry, i| (Config{ .disallowed = &.{entry} }).validate() catch
        try told.refuse(.document, "disallowed[{d}]: an entry names a declaration (one name, or a path in its `source`), a reason and a replacement", .{i});
    if (told.refusals != before) return;
    base.seams = given.seams;
    base.test_inputs = given.test_inputs;
    base.disallowed = given.disallowed;
    // A run compiles these again; here a malformed one is refused by name.
    var refused: Places.Refused = undefined;
    _ = Places.init(a, base.*, &refused) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidPattern, error.PatternTooLong => try refusePattern(told, "seams and test_inputs", refused.pattern, refused.problem),
    };
}

fn refusePattern(told: *Told, where: []const u8, pattern: []const u8, problem: sweep.Diagnostics) error{OutOfMemory}!void {
    try told.refuse(.document, "{s}: the pattern `{s}` is refused at byte {d}: {t}", .{ where, pattern, problem.offset, problem.reason });
}

/// Adds the rules the run's packages declare and those compiled into the linter, each at the level
/// the document or else the profile gives it: a compiled rule is the project's own and gates, unless it
/// is `report_only`. Once
/// per policy, when the packages are read, whose definitions the policy borrows from then on.
/// Refused: a name in `rules` or in a seam that no rule has, and a compiled rule a run would refuse.
pub fn resolve(policy: *Policy, declared: []const rules.Definition, compiled: []const rules.Definition, options: Options) Error!void {
    const state = policy.state;
    aegis.assert.invariant(!state.resolved, "Policy.resolve: this policy was resolved before");
    state.resolved = true;
    state.declared = declared;
    const a = state.arena.allocator();
    var told: Told = .{ .out = options.diagnostics };
    try checkCompiled(&told, compiled, declared);
    var selections: std.ArrayList(Config.Selection) = .empty;
    try selections.appendSlice(a, state.base.selections);
    for (state.pending) |setting| try loweredBans(&told, setting, state, declared);
    var brief: std.ArrayList(Rule) = .empty;
    for (declared) |definition| {
        const by = definition.declared orelse continue;
        const default = declaredIn(state.profile, by);
        const asked = settingOf(state.pending, definition.name);
        if (asked) |setting| try lowered(&told, setting, default, state.profile);
        const level = if (asked orelse packageSetting(state.pending, by)) |setting| setting.level else default;
        try setLevel(a, &selections, definition.id, level);
        const unasked = state.profile == .core or state.profile == .standard;
        if (unasked and by.kind == .ban and level == .report) try brief.append(a, definition.id);
    }
    state.summed = brief.items;
    for (compiled) |definition| {
        const asked = settingOf(state.pending, definition.name);
        if (definition.report_only) if (asked) |setting| if (setting.level == .gate) try told.refuse(.document, "{s} only reports: it is set to report or off", .{setting.id});
        try setLevel(a, &selections, definition.id, if (asked) |setting| setting.level else if (definition.report_only) .report else .gate);
    }
    state.base.selections = selections.items;
    if (options.packages_read) for (state.pending) |setting| if (!named(setting.id, declared, compiled) and !declaresBan(setting.id, declared)) try told.refuse(.document, "`{s}` is neither a rule this run has nor a package in it that declares a ban", .{setting.id});
    if (options.packages_read) for (state.base.seams, 0..) |seam, i| for (seam.rules) |name| if (!named(name, declared, compiled)) try told.refuse(.document, "seams[{d}]: `{s}` is not a rule this run has", .{ i, name });
    if (told.refusals != 0) return error.InvalidConfiguration;
}

/// Each name of the document's `rules` and seams that no rule of the run has, once it is resolved. On
/// `a`; the names are the policy's.
pub fn undeclared(policy: *const Policy, a: Allocator, compiled: []const rules.Definition) error{OutOfMemory}![]const []const u8 {
    const state = policy.state;
    var names: std.array_hash_map.String(void) = .empty;
    for (state.pending) |setting| if (!named(setting.id, state.declared, compiled) and !declaresBan(setting.id, state.declared)) try names.put(a, setting.id, {});
    for (state.base.seams) |seam| for (seam.rules) |name| if (!named(name, state.declared, compiled)) try names.put(a, name, {});
    return names.keys();
}

fn settingOf(settings: []const Setting, name: []const u8) ?Setting {
    for (settings) |setting| if (std.mem.eql(u8, setting.id, name)) return setting;
    return null;
}
/// The setting that names the package declaring the rule `by` is of: it sets the package's bans, those
/// that wait to be asked for by name left out, and a rule's own setting goes over it.
fn packageSetting(settings: []const Setting, by: rules.Definition.Declared) ?Setting {
    return if (by.kind == .ban and by.default) settingOf(settings, by.package) else null;
}
fn declaresBan(package: []const u8, declared: []const rules.Definition) bool {
    for (declared) |definition| if (definition.declared) |by| if (by.kind == .ban and by.default and std.mem.eql(u8, by.package, package)) return true;
    return false;
}
/// Says once that a setting naming a package puts one of its bans below what the profile gives it.
fn loweredBans(told: *Told, setting: Setting, state: *const State, declared: []const rules.Definition) error{OutOfMemory}!void {
    var given: Level = .off;
    for (declared) |definition| {
        const by = definition.declared orelse continue;
        if (settingOf(state.pending, definition.name) != null or !std.mem.eql(u8, setting.id, by.package)) continue;
        if (packageSetting(state.pending, by) == null) continue;
        const default = declaredIn(state.profile, by);
        if (@backingInt(default) > @backingInt(given)) given = default;
    }
    try lowered(told, setting, given, state.profile);
}
fn named(name: []const u8, declared: []const rules.Definition, compiled: []const rules.Definition) bool {
    return rules.parseConfigured(name, declared) != null or rules.parseConfigured(name, compiled) != null;
}

/// Refuses by name each compiled rule for which a run would refuse them all (Runner).
fn checkCompiled(told: *Told, compiled: []const rules.Definition, declared: []const rules.Definition) error{OutOfMemory}!void {
    for (compiled, 0..) |definition, i| {
        const name = definition.name;
        const id = @backingInt(definition.id);
        if (id < 1000) try told.refuse(.project_rules, "{s} has id {d}: glint keeps the ids below 1000 for its own rules", .{ name, id });
        const formed = name.len != 0 and name.len <= 64 and for (name) |byte| {
            if (!std.ascii.isAlphanumeric(byte) and byte != '_') break false;
        } else true;
        if (!formed) try told.refuse(.project_rules, "`{s}`: a name is 1 to 64 letters, digits and underscores", .{name});
        if (name.len != 0 and std.mem.findScalar(u8, "ZPD", name[0]) != null) try told.refuse(.project_rules, "{s}: a name starting Z, P or D is of glint's own form", .{name});
        if (definition.purpose.len == 0) try told.refuse(.project_rules, "{s} says no purpose", .{name});
        if (definition.version == 0) try told.refuse(.project_rules, "{s} has version 0: a rule's version starts at 1", .{name});
        for (compiled[0..i]) |earlier| if (earlier.id == definition.id or std.mem.eql(u8, earlier.name, name)) try told.refuse(.project_rules, "{s} and {s} share an id or a name", .{ earlier.name, name });
        for (declared) |other| if (other.id == definition.id or std.mem.eql(u8, other.name, name)) try told.refuse(.project_rules, "{s} has the id or the name of {s}, which {s} declares", .{ name, other.name, if (other.declared) |by| by.package else "a package" });
    }
}

/// The run's configuration, for a file nothing sets apart. `forFile` alone has the exceptions to
/// the function length, which name their file.
pub fn config(policy: *const Policy) Config {
    return policy.state.base;
}

/// What the file at `path`, from the package's directory, is held to: the function length in the
/// sources alone, the bans in what ships alone, and no style in a vendored file, whose text is its
/// upstream's. On `a`; it borrows from the policy.
pub fn forFile(policy: *const Policy, a: Allocator, path: []const u8) error{OutOfMemory}!Config {
    const state = policy.state;
    var held = state.base;
    const selections = try a.dupe(Config.Selection, held.selections);
    held.selections = selections;
    const measured = for (state.sources) |root| {
        if (under(path, root)) |rest| if (rest.len != 0) break true;
    } else false;
    const shipping = policy.ships(path);
    const upstreams = for (state.vendored) |entry| {
        if (std.mem.eql(u8, entry.path, path)) break true;
    } else false;
    for (selections) |*selection| {
        const off = (selection.rule == .P003 and !measured) or (!shipping and policy.shippedBan(selection.rule)) or (upstreams and textual(selection.rule));
        if (off) selection.level = .off;
    }
    var here: std.ArrayList(Config.FunctionException) = .empty;
    for (state.exceptions) |entry| if (std.mem.eql(u8, entry.path, path)) try here.append(a, .{ .function = entry.function, .lines = entry.lines, .reason = entry.reason });
    held.function_exceptions = here.items;
    return held;
}

/// A rule of glint's whose finding only an edit of the text clears, and which claims nothing of
/// what the code does: the house style and dead code. A rule a package declares or the project
/// compiles in is none: a vendored file is held to it.
fn textual(rule: Rule) bool {
    return switch (rule) {
        .P003, .Z016, .D001, .Z013 => true,
        else => rule.group() == .zig_style,
    };
}

/// Whether `rule` holds what a package ships and nothing beside: glint's bans, and every rule a
/// package of the run declares.
fn shippedBan(policy: *const Policy, rule: Rule) bool {
    if (std.mem.findScalar(Rule, &shipped_bans, rule) != null) return true;
    for (policy.state.declared) |definition| if (definition.id == rule) return true;
    return false;
}

/// Whether the lint reads the file at `path`, and why: a Zig file under one of `roots`, below no
/// hidden directory and none of a build's outputs. A nested build beside what ships is left to its
/// own lint: `builds.nested(directory) !bool` answers whether a directory (`""` the package's own)
/// holds a `build.zig` or a `build.zig.zon`, and is asked only of those down to the file.
pub fn selects(policy: *const Policy, path: []const u8, builds: anytype) !?Scope {
    if (!std.mem.endsWith(u8, path, ".zig")) return null;
    var kept = false;
    for (policy.state.roots) |root| {
        const rest = under(path, root.path) orelse continue;
        if (!holdsSource(rest)) continue;
        if (root.scope == .ships) return .ships;
        if (!kept) kept = !try nestedOnTheWay(path, root.path, rest, builds);
    }
    return if (kept) .kept else null;
}

/// Where the lint looks for the files it reads, in order: what ships, the build script, the
/// directories a repository keeps code in, then `paths`.
pub fn roots(policy: *const Policy) []const Root {
    return policy.state.roots;
}

pub fn kind(policy: *const Policy, path: []const u8) Kind {
    for (policy.state.tests, 0..) |*pattern, i| if (pattern.matches(path)) return if (i < test_names.len) .test_file else .support;
    return .production;
}

/// Whether the package ships the file at `path`.
pub fn ships(policy: *const Policy, path: []const u8) bool {
    for (policy.state.shipped) |entry| if (under(path, entry) != null) return true;
    return false;
}

pub fn vendored(policy: *const Policy) []const Vendored {
    return policy.state.vendored;
}

/// The functions with a length of their own. An entry holds nothing where its file is not there,
/// which a caller that reads the package's directory can say.
pub fn exceptions(policy: *const Policy) []const Exception {
    return policy.state.exceptions;
}

/// The file of the package's known findings (`Known.parse`), from its directory; null where it has none.
pub fn known(policy: *const Policy) ?[]const u8 {
    return policy.state.known;
}

/// The directories function length is checked in.
pub fn sources(policy: *const Policy) []const []const u8 {
    return policy.state.sources;
}

/// The patterns of test code: the names glint knows, then `test_support`.
pub fn testPaths(policy: *const Policy) []const []const u8 {
    return policy.state.test_paths;
}

/// Whether a finding fails the run: one at gate, and at a `release` a shipped ban's at any level, but
/// one of a declared ban the profile leaves reported (`summed`): only the project puts that at gate.
pub fn fails(policy: *const Policy, rule: Rule, level: Level, release: bool) bool {
    if (level == .gate) return true;
    return release and policy.shippedBan(rule) and std.mem.findScalar(Rule, policy.summed(), rule) == null;
}

/// The bans packages declare that only report under the profile `core` or `standard`, once the policy is
/// resolved: what shows findings to a person says one line for each, its number of sites and how to see
/// them. The policy's own.
pub fn summed(policy: *const Policy) []const Rule {
    return policy.state.summed;
}

/// What a policy holds below a floor.
pub const Below = struct { name: []const u8, level: Level, floor: Level };

/// Each rule this policy holds below `floor`, those packages declare once it is resolved among
/// them, and `strict_suppressions` (off for `gate`). Empty: none. On `a`; names are borrowed.
pub fn below(policy: *const Policy, a: Allocator, floor: Profile) error{OutOfMemory}![]const Below {
    const state = policy.state;
    var out: std.ArrayList(Below) = .empty;
    for (std.meta.tags(Rule)) |rule| try underFloor(a, &out, @tagName(rule), state.base.level(rule), levelIn(floor, rule));
    for (state.declared) |definition| try underFloor(a, &out, definition.name, state.base.level(definition.id), declaredIn(floor, definition.declared orelse continue));
    const strict = floor == .standard or floor == .strict;
    if (strict and !state.base.strict_suppressions) try out.append(a, .{ .name = "strict_suppressions", .level = .off, .floor = .gate });
    return out.items;
}
fn underFloor(a: Allocator, out: *std.ArrayList(Below), name: []const u8, level: Level, floor: Level) error{OutOfMemory}!void {
    if (@backingInt(level) < @backingInt(floor)) try out.append(a, .{ .name = name, .level = level, .floor = floor });
}

/// The file at `path`, from the package's directory, as a project's input: what it is by this
/// policy, and `package`, that of the nearest `build.zig.zon` above it. `selected`: glint checks it,
/// and else reads it only for what imports it.
pub fn input(policy: *const Policy, path: []const u8, bytes: []const u8, selected: bool, package: Package) Project.Input {
    const base = std.Io.Dir.path.basenamePosix(path);
    return .{
        .name = path,
        .bytes = bytes,
        .stem = if (std.mem.endsWith(u8, base, ".zig")) base[0 .. base.len - 4] else base,
        .kind = if (std.mem.endsWith(u8, base, ".zon")) .zon else .zig,
        .selected = selected,
        .classification = if (policy.kind(path) == .production) .production else .@"test",
        .package = package.name,
        .fingerprint = package.fingerprint,
    };
}

/// Whether a directory of this name holds no source of a repository's: a hidden one, or a build's
/// output.
pub fn generated(name: []const u8) bool {
    if (name.len != 0 and name[0] == '.') return true;
    return std.mem.eql(u8, name, "zig-out") or std.mem.eql(u8, name, "zig-pkg");
}

/// What of `path` lies below `entry`: all of it below the package's directory (`""`), nothing for
/// `entry` itself, null for a path not under it.
fn under(path: []const u8, entry: []const u8) ?[]const u8 {
    if (entry.len == 0) return path;
    if (std.mem.eql(u8, path, entry)) return "";
    if (std.mem.startsWith(u8, path, entry) and path[entry.len] == '/') return path[entry.len + 1 ..];
    return null;
}

fn holdsSource(rest: []const u8) bool {
    var parts = std.mem.splitScalar(u8, rest, '/');
    while (parts.next()) |part| {
        if (parts.peek() == null) break;
        if (generated(part)) return false;
    }
    return true;
}

/// Whether a directory from `root` down to `path`'s own is a nested build. A root that is the file
/// itself has none.
fn nestedOnTheWay(path: []const u8, root: []const u8, rest: []const u8, builds: anytype) !bool {
    if (rest.len == 0) return false;
    if (try builds.nested(root)) return true;
    var end = std.mem.findScalarPos(u8, path, if (root.len == 0) 0 else root.len + 1, '/');
    while (end) |at| : (end = std.mem.findScalarPos(u8, path, at + 1, '/')) if (try builds.nested(path[0..at])) return true;
    return false;
}

/// A path as the document or the manifest writes it, as the lint names it.
const resolvedPath = rules.packagePath;
fn allResolved(a: Allocator, paths: []const []const u8) error{OutOfMemory}![]const []const u8 {
    const out = try a.alloc([]const u8, paths.len);
    for (paths, out) |path, *clean| clean.* = try resolvedPath(a, path);
    return out;
}

fn trimmed(text: []const u8) []const u8 {
    return std.mem.trim(u8, text, " \t\r\n");
}
