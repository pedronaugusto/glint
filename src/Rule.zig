//! Reviewed rules. An id glint does not have is refused, never aliased or silently enabled.
pub const Group = enum { correctness, zig_style, family_policy };
const std = @import("std");

/// `path` with `/` between its parts: a Windows `\` read as `/`, on every host alike. The one form
/// glint compares a path in, a file's name against what names it (a configuration's seams, test
/// inputs and P006 sources, an escape record, std's own files), however the run was handed it.
pub fn slashed(a: std.mem.Allocator, path: []const u8) error{OutOfMemory}![]u8 {
    const copy = try a.dupe(u8, path);
    std.mem.replaceScalar(u8, copy, '\\', '/');
    return copy;
}

/// Whether two paths are one once both are `slashed`: `slashed` compared without a copy.
pub fn samePath(x: []const u8, y: []const u8) bool {
    if (x.len != y.len) return false;
    for (x, y) |p, q| if (p != q and !(isSeparator(p) and isSeparator(q))) return false;
    return true;
}
/// `path` as a package's own files name it, from its directory: `./`, `..` and a closing `/` gone, `/`
/// between its parts, `""` for the directory. A path a person wrote is read by this before it is
/// compared with one that was found. `a` is an arena: it holds more than the answer.
pub fn packagePath(a: std.mem.Allocator, path: []const u8) error{OutOfMemory}![]const u8 {
    if (path.len == 0) return "";
    const clean = try std.Io.Dir.path.resolveAllocPosix(a, &.{try slashed(a, path)});
    return if (std.mem.eql(u8, clean, ".")) "" else clean;
}
fn isSeparator(byte: u8) bool {
    return byte == '/' or byte == '\\';
}

test "a path is compared with / between its parts on every host" {
    var buffer: [64]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&buffer);
    try std.testing.expectEqualStrings("D:/zig/lib/std/c.zig", try slashed(fixed.allocator(), "D:\\zig\\lib\\std\\c.zig"));
    try std.testing.expect(samePath("src\\a.zig", "src/a.zig"));
    try std.testing.expect(!samePath("src/a.zig", "src/b.zig"));
    try std.testing.expect(!samePath("src/a.zig", "src/a.zigx"));
}
pub const Rule = enum(u16) {
    Z001 = 1,
    Z003 = 3,
    Z005 = 5,
    Z006 = 6,
    Z009 = 9,
    Z011 = 11,
    Z012 = 12,
    Z013 = 13,
    Z014 = 14,
    Z016 = 16,
    Z024 = 24,
    Z026 = 26,
    Z031 = 31,
    Z032 = 32,
    Z034 = 34,
    P003 = 42,
    P005 = 44,
    P006 = 45,
    D001 = 46,
    // The numbers of the rules below meet the ones above (Z042 and P003, Z046 and D001), so their
    // ids are 100 + the number for a Z, 200 + the number for a P.
    Z035 = 135,
    Z036 = 136,
    Z037 = 137,
    Z038 = 138,
    Z039 = 139,
    Z040 = 140,
    Z041 = 141,
    Z042 = 142,
    Z043 = 143,
    Z044 = 144,
    Z045 = 145,
    Z046 = 146,
    Z047 = 147,
    Z048 = 148,
    Z049 = 149,
    Z051 = 151,
    Z052 = 152,
    Z053 = 153,
    Z054 = 154,
    Z055 = 155,
    Z056 = 156,
    Z057 = 157,
    Z058 = 158,
    Z059 = 159,
    Z060 = 160,
    Z062 = 162,
    Z063 = 163,
    Z064 = 164,
    Z065 = 165,
    Z067 = 167,
    Z068 = 168,
    Z069 = 169,
    Z070 = 170,
    Z071 = 171,
    Z072 = 172,
    Z073 = 173,
    Z074 = 174,
    P007 = 207,
    P008 = 208,
    P009 = 209,
    P010 = 210,
    P011 = 211,
    P012 = 212,
    P013 = 213,
    P014 = 214,
    _,

    /// The group of a rule of glint's own; null for any other id: a rule a package declares or a
    /// project compiles in has its group in its `Definition`.
    pub fn group(self: Rule) ?Group {
        return switch (self) {
            .Z003, .Z011, .Z013, .Z026, .Z034, .D001 => .correctness,
            .Z035, .Z036, .Z037, .Z038, .Z039, .Z041, .Z043, .Z044, .Z047, .Z048, .Z049, .Z051, .Z052, .Z053, .Z054, .Z057, .Z058, .Z059, .Z060, .Z069 => .correctness,
            .Z012, .Z016, .P003, .P005, .P006 => .family_policy,
            .P007, .P008, .P009, .P010, .P011, .P012, .P013, .P014 => .family_policy,
            .Z001, .Z005, .Z006, .Z009, .Z014, .Z024, .Z031, .Z032, .Z040, .Z042, .Z045, .Z046, .Z055, .Z056, .Z062, .Z063, .Z064, .Z065, .Z067, .Z068, .Z070, .Z071, .Z072, .Z073, .Z074 => .zig_style,
            _ => null,
        };
    }
    /// What a rule of glint's own finds; null for any other id, as `group`.
    pub fn purpose(self: Rule) ?[]const u8 {
        return switch (self) {
            .P003 => "function exceeds the configured reading budget",
            .P005 => "production debug print violates explicit project policy",
            .P006 => "resolved declaration is disallowed by project policy",
            .D001 => "private declaration its file names nowhere",
            .Z003 => "syntax incompatibility",
            .Z034 => "operator precedence the next Zig refuses",
            .Z011 => "deprecated API migration",
            .Z013 => "dead private import binding",
            .Z012 => "public API type cannot be named by its caller",
            .Z026 => "discarded error needs a site-written reason",
            .Z016 => "assertion failure localization (advisory)",
            .Z035 => "operation on two operands written alike",
            .Z036 => "if whose condition or branches decide nothing",
            .Z037 => "narrow arithmetic widened only after it can overflow",
            .Z038 => "local array larger than the configured stack budget",
            .Z039 => "comparison its operand's type decides",
            .Z040 => "expect of an equality that expectEqual says better",
            .Z041 => "partial read or write count discarded",
            .Z042 => "expectEqual with the expected value second",
            .Z043 => "loop that leaves on its first pass",
            .Z044 => "function that recurses before anything can stop it",
            .Z045 => "public declaration without a doc comment",
            .Z046 => "field or tag not named as the style guide names it",
            .Z047 => "condition written as a literal",
            .Z048 => "float compared to a decimal literal it cannot hold exactly",
            .Z049 => "comparison with NaN",
            .Z051 => "loop counter narrower than its bound",
            .Z052 => "constant initialised to undefined",
            .Z053 => "errdefer in a function that cannot return an error",
            .Z054 => "build module that ignores -Doptimize or -Dtarget",
            .Z055 => "public function taking anytype",
            .Z056 => "empty if or else body with no comment",
            .Z057 => "compound assignment whose right side's call is handed the place it updates",
            .Z058 => "read on a file handle opened write-only",
            .Z059 => "iteration of a directory opened without .iterate",
            .Z060 => "descriptor duplicated onto a number the source fixes",
            .Z062 => "catch that only returns the error it caught",
            .Z063 => "try in a return of a call with the same result",
            .Z064 => "bool compared with true or false",
            .Z065 => "@as of the type its place already has",
            .Z067 => "private function that never returns the error it says it may",
            .Z068 => "else in a switch over an enum of the package's own",
            .Z069 => "literal that reads the place it is assigned to after changing it",
            .Z070 => "imports out of order",
            .Z071 => "fields or tags out of order",
            .Z072 => "code left in a comment",
            .Z073 => "task left in a comment with no issue named",
            .Z074 => "public function whose error set is inferred",
            .P007 => "operation Zig leaves unchecked, outside a seam",
            .P008 => "identifying integers of one type that one may pass for another",
            .P009 => "pointer into the frame carried out of the call",
            .P010 => "unwrap that traps where the optional is null",
            .P011 => "undefined outside a test",
            .P012 => "debugging left in the code",
            .P013 => "function over the configured parameter or nesting limit",
            .P014 => "standard output or error written through a positional writer",
            .Z001 => "function not named in camelCase",
            .Z005 => "function that returns a type not named in TitleCase",
            .Z006 => "constant or variable whose name does not fit what it holds",
            .Z009 => "file that is a struct not named in TitleCase",
            .Z014 => "error set not named in TitleCase",
            .Z024 => "line longer than the configured length",
            .Z031 => "name with a leading underscore",
            .Z032 => "acronym in capitals inside a name",
            _ => null,
        };
    }
    /// Whether a run leaves a rule of glint's own off until it is asked for by name: the opt-in
    /// rules no profile turns on. A package's rule says so itself (`Definition.Declared.default`).
    pub fn optIn(self: Rule) bool {
        return switch (self) {
            .Z045, .Z046, .Z054, .Z055, .Z056, .Z070, .Z071, .Z072, .Z073, .Z074, .P010, .P011, .P012, .P013 => true,
            .Z001, .Z003, .Z005, .Z006, .Z009, .Z011, .Z012, .Z013, .Z014, .Z016, .Z024, .Z026, .Z031, .Z032, .Z034, .P003, .P005, .P006, .D001, .Z035, .Z036, .Z037, .Z038, .Z039, .Z040, .Z041, .Z042, .Z043, .Z044, .Z047, .Z048, .Z049, .Z051, .Z052, .Z053, .Z057, .Z058, .Z059, .Z060, .Z062, .Z063, .Z064, .Z065, .Z067, .Z068, .Z069, .P007, .P008, .P009, .P014 => false,
            _ => false,
        };
    }
    pub fn parse(name: []const u8) ?Rule {
        return std.meta.stringToEnum(Rule, name);
    }
};

/// The rules a configuration turns on, by id: glint's own (below 1000) and the rules packages
/// declare in their `lint_rules` (`PackageRules`, from 1000), every id a `Rule` can hold.
pub const Set = std.bit_set.Array(usize, 1 << 16);

/// Explicit rule selection. Only the two inspected inherited core rules default on.
pub const Config = struct {
    enabled: Set = core,
    /// Whether each rule a package declares on by default (`.default = true`) runs unless the
    /// configuration sets it: off for a profile of none and for a run of named rules (`--only`).
    package_defaults: bool = true,
    max_line_length: u32 = 100,
    strict_suppressions: bool = false,
    max_function_lines: u32 = 120,
    /// The parameters and the nesting depth P013 allows a function.
    max_parameters: u32 = 7,
    max_nesting: u32 = 5,
    /// The bytes Z038 allows one local array.
    max_stack_array: u64 = 64 * 1024,
    function_exceptions: []const FunctionException = &.{},
    disallowed: []const Disallowed = &.{},
    selections: []const Selection = &.{},
    /// Count each selected file's functions and assertion calls into the report.
    metrics: bool = false,
    /// Where the project declares the rules it names are not reported, with one written reason:
    /// a file, or a directory (`module`). The report counts each one's sites per rule
    /// (`Report.seams`), and one whose rules ran and found nothing in it is stale.
    seams: []const Seam = &.{},
    /// The inputs that are test code beside `test` blocks: a path pattern or a directory. Every rule
    /// reads them as test code (`RuleContext.inTest`), whatever the caller classified; the report
    /// counts each one's files, and one matching none is stale.
    test_inputs: []const TestInput = &.{},
    /// The directory `seams` and `test_inputs` name paths from (the configuration file's): an
    /// input named under it is matched by its path from there.
    paths_from: ?[]const u8 = null,
    /// The working directory a relative input name is from, absolute: such a name is resolved
    /// against it before it is matched from `paths_from`, so a run in the configuration's
    /// directory, above it or below it (`--config ../glint.json main.zig`) reads one path.
    names_from: ?[]const u8 = null,

    pub const Level = enum { off, report, gate };
    pub const Selection = struct { rule: Rule, level: Level };
    /// One seam: exactly one of `file` (a sweep pattern over an input's whole path, so `build.zig`
    /// is the package's own and `**/build.zig` one at any depth) and `module` (a directory, every
    /// input under it), the rules it is a seam for by name, and why.
    pub const Seam = struct { file: ?[]const u8 = null, module: ?[]const u8 = null, rules: []const []const u8, reason: []const u8 };
    /// One test input entry: exactly one of `path` (a pattern, as a seam's `file`) and `module` (a
    /// directory).
    pub const TestInput = struct { path: ?[]const u8 = null, module: ?[]const u8 = null };

    pub const FunctionException = struct { function: []const u8, lines: u32, reason: []const u8 };
    pub const Disallowed = struct {
        source: ?[]const u8 = null,
        declaration: []const u8,
        reason: []const u8,
        replacement: []const u8,
        /// `production` leaves out test code: tests and test blocks.
        scope: enum { all, production } = .all,
        /// The packages that own the declaration (`Project.Input.package`): their files are
        /// where it is meant to be used, so a site in one is not governed by this entry.
        owners: []const []const u8 = &.{},
    };

    const core = blk: {
        var selection: Set = .empty;
        selection.set(3);
        selection.set(13);
        break :blk selection;
    };

    /// Unknown/removed IDs cannot silently enter a library configuration.
    pub fn validate(self: Config) error{InvalidSelection}!void {
        for (self.function_exceptions, 0..) |exception, i| {
            for (self.function_exceptions[0..i]) |earlier| if (std.mem.eql(u8, exception.function, earlier.function)) return error.InvalidSelection;
            if (exception.function.len == 0) return error.InvalidSelection;
        }
        for (self.function_exceptions) |exception| if (std.mem.trim(u8, exception.reason, " \t\r\n").len == 0 or exception.lines == 0) return error.InvalidSelection;
        for (self.disallowed) |entry| {
            if (std.mem.trim(u8, entry.reason, " \t\r\n").len == 0 or std.mem.trim(u8, entry.replacement, " \t\r\n").len == 0) return error.InvalidSelection;
            for (entry.owners) |owner| if (std.mem.trim(u8, owner, " \t\r\n").len == 0) return error.InvalidSelection;
            if (entry.source) |source| {
                if (std.mem.trim(u8, source, " \t\r\n").len == 0) return error.InvalidSelection;
                var parts = std.mem.splitScalar(u8, entry.declaration, '.');
                while (parts.next()) |part| if (part.len == 0) return error.InvalidSelection;
            } else if (entry.declaration.len == 0 or std.mem.findScalar(u8, entry.declaration, '.') != null) return error.InvalidSelection;
        }
        for (self.selections, 0..) |selection, i| for (self.selections[0..i]) |earlier| if (selection.rule == earlier.rule) return error.InvalidSelection;
        for (self.seams) |seam| {
            if ((seam.file == null) == (seam.module == null) or seam.rules.len == 0) return error.InvalidSelection;
            if (std.mem.trim(u8, seam.reason, " \t\r\n").len == 0) return error.InvalidSelection;
            for (seam.rules) |rule| if (rule.len == 0) return error.InvalidSelection;
        }
        for (self.test_inputs) |entry| if ((entry.path == null) == (entry.module == null)) return error.InvalidSelection;
        // An id below 1000 is glint's own and must be one it has; one from 1000 is a package's,
        // which the run checks against the rules the packages declare (Runner).
        var on = self.enabled.iterator(.{});
        while (on.next()) |index| {
            if (index >= 1000) continue;
            var known = false;
            for (std.meta.tags(Rule)) |rule| if (@backingInt(rule) == index) {
                known = true;
            };
            if (!known) return error.InvalidSelection;
        }
    }
    /// An empty selection for callers migrating explicit policy.
    pub fn none() Config {
        return .{ .enabled = .empty, .package_defaults = false };
    }
    /// All reviewed rules for reporting but the opt-in ones. A caller decides which groups gate.
    pub fn reviewed() Config {
        var config = none();
        for (std.meta.tags(Rule)) |rule| config.set(rule, !rule.optIn());
        config.package_defaults = true;
        return config;
    }
    /// Selects a stable rule ID.
    pub fn set(self: *Config, rule: Rule, enabled: bool) void {
        self.enabled.setValue(@backingInt(rule), enabled);
    }
    /// A required semantic fact for a gating rule cannot be ignored or suppressed.
    pub fn level(self: Config, rule: Rule) Level {
        for (self.selections) |selection| if (selection.rule == rule) return selection.level;
        return if (self.has(rule)) .report else .off;
    }
    /// Explicit family reporting profile. Adoption and gating belong to the caller.
    /// Whether a rule was selected.
    pub fn has(self: Config, rule: Rule) bool {
        for (self.selections) |selection| if (selection.rule == rule) return selection.level != .off;
        return self.enabled.isSet(@backingInt(rule));
    }
};

test "the inventory excludes removed identities, and keeps no alias of one" {
    try std.testing.expectEqual(null, Rule.parse("Z008"));
    // Folded into P007, P009 and Z026, never aliased.
    for ([_][]const u8{ "P001", "P002", "P004", "E001" }) |id| try std.testing.expectEqual(null, Rule.parse(id));
    try std.testing.expectEqual(null, Rule.parse("Z013-extra"));
    for ([_][]const u8{ "Z002", "Z004", "Z019", "Z020", "Z021", "Z022", "Z029", "Z030", "Z033" }) |id| try std.testing.expectEqual(null, Rule.parse(id));
    try std.testing.expect(!@as(Config, .{}).has(.Z011)); // safe: explicit compile-time type selection; the value is representable in that type.
}

test "each rule of glint's has a group and a purpose, and no other id has" {
    for (std.meta.tags(Rule)) |rule| try std.testing.expect(rule.group() != null and rule.purpose() != null);
    for ([_]u16{ 0, 2, 999, 1000, 2000 }) |id| {
        const other: Rule = @fromBackingInt(id);
        try std.testing.expect(other.group() == null and other.purpose() == null and !other.optIn());
    }
}

test "a configuration turns on any rule id, a package's from 1000 among them, with no table to outgrow" {
    var config = Config.none();
    const declared: Rule = @fromBackingInt(2000);
    config.set(declared, true);
    config.set(.D001, true);
    try std.testing.expect(config.has(declared) and config.has(.D001) and !config.has(.Z003));
    // Whether a package declares it is the run's to check, against the packages' rules.
    try config.validate();
    config.set(declared, false);
    try std.testing.expect(!config.has(declared));
}

test "the reviewed profile turns on every rule but the opt-in ones, which a selection by name turns on" {
    const reviewed = Config.reviewed();
    try std.testing.expect(reviewed.has(.Z035) and reviewed.has(.Z053) and reviewed.has(.Z026));
    for ([_]Rule{ .Z045, .Z046, .Z054, .Z055, .Z056, .Z070, .Z071, .Z072, .Z073, .Z074, .P010, .P011, .P012, .P013 }) |rule| try std.testing.expect(!reviewed.has(rule));
    var asked = reviewed;
    asked.set(.P013, true);
    try std.testing.expect(asked.has(.P013));
    try asked.validate();
}

test "inventory rejects unknown selection slots through public configuration" {
    var config = Config.none();
    config.enabled.set(8);
    try std.testing.expectError(error.InvalidSelection, config.validate());
}

/// A ban reports every site of what it names outside a seam; a hygiene rule only what it is
/// certain of.
pub const Kind = enum { ban, hygiene };
/// What a package's rule reads of its `lint_rules`: the governed types' internal fields, their
/// exits, or the `.replaces` or `.layouts` entries naming it.
pub const Reads = enum { governed, exits, replaces, layouts };

/// Stable metadata for both built-in and compiled project rules.
pub const Definition = struct {
    id: Rule,
    name: []const u8,
    group: Group,
    purpose: []const u8,
    version: u32 = 1,
    report_only: bool = false,
    /// Where a package declares the rule in its `lint_rules`; null for glint's own and a
    /// caller's compiled rules.
    declared: ?Declared = null,

    pub const Declared = struct {
        /// The package, as its `build.zig.zon` names it.
        package: []const u8,
        kind: Kind,
        reads: Reads,
        /// Whether a run selects it unasked.
        default: bool,
        /// The module root that declares it, by its position among the project's files: the
        /// rule applies to the files whose module graph reaches it (RuleReach), or one of `also`.
        root: u32,
        /// Where the package's other revisions in the program declare it, the nearest to the
        /// linted files first (`PackageRules.table`).
        also: []const Revision = &.{},

        /// One revision's declaration of the rule: its module root, and what the rule reads there.
        pub const Revision = struct { root: u32, reads: Reads };
    };
};
/// Whether `name` is of the form glint's own rules have, which no other rule may take.
pub fn ownForm(name: []const u8) bool {
    if (name.len < 2 or std.mem.findScalar(u8, "ZPD", name[0]) == null) return false;
    for (name[1..]) |byte| if (!std.ascii.isDigit(byte)) return false;
    return true;
}

/// Metadata is shared by suppression, reporting and project rule registration.
pub fn definition(id: Rule, project: []const Definition) ?Definition {
    for (std.meta.tags(Rule)) |builtin| if (builtin == id) return .{ .id = id, .name = @tagName(builtin), .group = builtin.group().?, .purpose = builtin.purpose().?, .version = 3 }; // unreachable: a named rule is glint's own
    for (project) |rule| if (rule.id == id) return rule;
    return null;
}
pub fn parseConfigured(name: []const u8, project: []const Definition) ?Rule {
    if (Rule.parse(name)) |id| return id;
    for (project) |rule| if (std.mem.eql(u8, name, rule.name)) return rule.id;
    return null;
}
