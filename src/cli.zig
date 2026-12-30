//! Filesystem front end for explicit inputs. No globs, build execution or hidden cache.
const std = @import("std");
const sweep = @import("sweep");
const Compiled = @import("Compiled.zig");
const Lines = @import("compiled/Lines.zig");
const Package = @import("Package.zig");
const PackageFiles = @import("PackageFiles.zig");
const ZigLibrary = @import("ZigLibrary.zig");
const Policy = @import("Policy.zig");
const Project = @import("Project.zig");
const Places = @import("Places.zig");
const Rule = @import("Rule.zig");
const Report = @import("Report.zig");
const RuleContext = @import("RuleContext.zig");
const RuleTexts = @import("RuleTexts.zig");
const Runner = @import("Runner.zig");
const PackageRules = @import("PackageRules.zig");
const Fix = @import("Fix.zig");
const airlock = @import("airlock");
const Known = @import("Known.zig");
const Suppression = @import("Suppression.zig");
const Result = @import("Result.zig");
const aegis = @import("aegis");
const ensign = @import("ensign");
const release = @import("release");

const Module = struct { name: []const u8, path: []const u8 };
const Parsed = struct {
    policy: Policy,
    /// The package's directory, canonical, where its document and its manifest are: the
    /// configuration's, or the one glint runs in.
    directory: []const u8,
    /// The policy's configuration under the command line's options, before the rules it names.
    config: Rule.Config,
    format: Report.Format = .text,
    files: std.ArrayList([]const u8) = .empty,
    modules: std.ArrayList(Module) = .empty,
    /// The roots of the modules the package exports (`Project.Input.exported`).
    exported: std.ArrayList([]const u8) = .empty,
    /// Modules whose bytes a build step makes, by name (`Project.Input.external`).
    externals: std.ArrayList([]const u8) = .empty,
    /// Dependencies' build scripts, by the name a build script imports each as.
    build_modules: std.ArrayList(Module) = .empty,
    /// Directories whose files belong to a named package (`Project.Input.package`).
    packages: std.ArrayList(Module) = .empty,
    roots: std.ArrayList([]const u8) = .empty,
    zig_lib_path: ?[]const u8 = null,
    /// Apply the findings' fixes to the files they are in.
    fix: bool = false,
    /// The rules asked by name, over the policy's in every file given (`held`): `--only`, then each
    /// level's names.
    only: []const []const u8 = &.{},
    /// Whether a directory was given: every file the package's lint checks is read, and a module only its
    /// build maps is left out and named, not refused.
    partial: bool = false,
    /// Whether the package's own directory was: every file its lint checks is checked.
    whole: bool = false,
    /// The files of the package's lint a directory in it leaves out: read, as what the checked ones are
    /// used for is in them, and not checked.
    beside: std.ArrayList([]const u8) = .empty,
    /// Whether `config` was read from the package, not named by the command line.
    found: bool = false,
    /// The package's file of known findings, as read; null where it has none, or the run was asked for a
    /// rule by name, whose every finding it is then to give.
    known: ?KnownFile = null,
    /// Where `--write-known` makes that file.
    write_known: ?[]const u8 = null,
    /// Whether the build script exports a module whose root is not read from it (`PackageFiles.exports`).
    exports_unread: bool = false,
    levels: [3]struct { []const []const u8, Rule.Config.Level } = .{ .{ &.{}, .report }, .{ &.{}, .gate }, .{ &.{}, .off } },

    /// `canonical`'s path from the package's directory, `/` between its parts; null for a file
    /// outside it.
    fn inPackage(self: *const Parsed, a: std.mem.Allocator, canonical: []const u8) error{OutOfMemory}!?[]const u8 {
        if (!within(self.directory, canonical)) return null;
        return std.mem.trimStart(u8, try Rule.slashed(a, canonical[self.directory.len..]), "/");
    }
};

const Loader = struct {
    a: std.mem.Allocator,
    io: std.Io,
    options: *const Parsed,
    /// What the configuration's seams and test inputs name.
    places: *const Places,
    /// Where an import the run cannot follow is named (`unread`).
    problems: *std.Io.Writer,
    inputs: std.ArrayList(Project.Input) = .empty,
    mappings: std.ArrayList(Project.Import) = .empty,
    /// The compilation each mapping's name is bound in (`compile`).
    bound: std.ArrayList(Bound) = .empty,
    /// Each loaded file's position in `inputs`, by its canonical path.
    paths: std.StringHashMapUnmanaged(usize) = .empty,
    canonical_paths: std.ArrayList([]const u8) = .empty,
    roots: std.ArrayList([]const u8) = .empty,
    /// Package directories, canonical.
    packages: std.ArrayList(Module) = .empty,
    /// Each directory's package as its nearest `build.zig.zon` names it, found once.
    manifests: std.StringHashMapUnmanaged(?Package) = .empty,
    bytes: usize = 0,

    fn load(self: *Loader, path: []const u8, selected: bool) !usize {
        const canonical = try std.Io.Dir.cwd().realPathFileAlloc(self.io, path, self.a);
        if (self.paths.get(canonical)) |position| {
            if (selected) self.inputs.items[position].selected = true;
            return position;
        }
        if (self.inputs.items.len >= 4096) return error.FileBudgetExceeded;
        if (!selected) {
            var permitted = false;
            for (self.roots.items) |root| if (within(root, canonical)) {
                permitted = true;
                break;
            };
            if (!permitted) return error.ImportOutsideRoots;
        }
        const read = try aegis.own.readFileSentinel(self.io, std.Io.Dir.cwd(), canonical, self.a, .fromRaw(file_bytes), 0);
        // A file's bytes are input until the project's budget has taken them.
        const source = try aegis.input.Untrusted([:0]const u8).init(read).parse(self, Loader.take);
        const bytes = source.bytes;
        const position = self.inputs.items.len;
        const basename = std.Io.Dir.path.basename(path);
        const stem = if (std.mem.endsWith(u8, basename, ".zig")) basename[0 .. basename.len - 4] else basename;
        const package = try self.packageOf(canonical);
        // Test code by its name, or as the configuration names it (`test_support`, `test_inputs`),
        // is test code throughout.
        const tested = self.places.testInput(canonical) != null or
            if (try self.options.inPackage(self.a, canonical)) |inside| self.options.policy.kind(inside) != .production else false;
        const classification: @FieldType(Project.Input, "classification") = if (tested) .@"test" else .production;
        try self.inputs.append(self.a, .{ .name = path, .path = canonical, .stem = stem, .kind = if (std.mem.endsWith(u8, basename, ".zon")) .zon else .zig, .bytes = bytes, .selected = selected, .package = package.name, .fingerprint = package.fingerprint, .classification = classification });
        try self.canonical_paths.append(self.a, canonical);
        try self.paths.put(self.a, canonical, position);
        return position;
    }

    /// The bodiless input of a module a build step makes, by its name: one for the run.
    fn externalInput(self: *Loader, name: []const u8) !usize {
        const key = try self.a.print("<external {s}>", .{name});
        if (self.paths.get(key)) |position| return position;
        const position = self.inputs.items.len;
        try self.inputs.append(self.a, .{ .name = key, .stem = name, .bytes = "", .selected = false, .external = true });
        try self.canonical_paths.append(self.a, key);
        try self.paths.put(self.a, key, position);
        return position;
    }

    /// The bodiless input of a module only the package's build maps, by its name: one for the run.
    fn unseenInput(self: *Loader, name: []const u8) !usize {
        const key = try self.a.print("<module {s}>", .{name});
        if (self.paths.get(key)) |position| return position;
        const position = self.inputs.items.len;
        try self.inputs.append(self.a, .{ .name = key, .stem = try self.a.dupe(u8, name), .bytes = "", .selected = false, .unseen = true });
        try self.canonical_paths.append(self.a, key);
        try self.paths.put(self.a, key, position);
        return position;
    }

    /// A file's bytes, counted against the project's source budget.
    const Source = struct { bytes: [:0]const u8 };
    fn take(self: *Loader, bytes: [:0]const u8) error{SourceBudgetExceeded}!Source {
        self.bytes = std.math.add(usize, self.bytes, bytes.len) catch return error.SourceBudgetExceeded;
        if (self.bytes > 128 * 1024 * 1024) return error.SourceBudgetExceeded;
        return .{ .bytes = bytes };
    }

    /// The package of the innermost directory holding `canonical`: one `--package` names, or
    /// the one the nearest `build.zig.zon` names, with its fingerprint; none where neither is.
    fn packageOf(self: *Loader, canonical: []const u8) !Package {
        var best: ?Module = null;
        for (self.packages.items) |package| if (within(package.path, canonical)) {
            if (best == null or package.path.len > best.?.path.len) best = package;
        };
        var dir = std.Io.Dir.path.dirname(canonical);
        while (dir) |at| : (dir = std.Io.Dir.path.dirname(at)) {
            // A named package deeper than any manifest above it: its name, no identity.
            if (best) |explicit| if (explicit.path.len > at.len) return .{ .name = explicit.name };
            const found = (try self.manifest(at)) orelse continue;
            if (best) |explicit| if (explicit.path.len == at.len) return .{ .name = explicit.name, .fingerprint = found.fingerprint };
            return found;
        }
        return .{ .name = if (best) |explicit| explicit.name else "" };
    }

    /// The package `dir/build.zig.zon` names, with its fingerprint; null where there is none. One
    /// that is no manifest names nothing: it is another package's, or the policy has refused it.
    fn manifest(self: *Loader, dir: []const u8) !?Package {
        if (self.manifests.get(dir)) |known| return known;
        const found: ?Package = if (try manifestIn(self.a, self.io, dir)) |bytes| Package.read(self.a, bytes) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidManifest => .{},
        } else null;
        try self.manifests.put(self.a, try self.a.dupe(u8, dir), found);
        return found;
    }

    fn imports(self: *Loader) !void {
        var cursor: usize = 0;
        while (cursor < self.inputs.items.len) : (cursor += 1) {
            const from = cursor;
            const bytes = self.inputs.items[cursor].bytes;
            const sentinel = try self.a.dupeSentinel(u8, bytes, 0);
            var lexer: std.zig.Tokenizer = .init(sentinel);
            // Discovery only: actual semantics comes from each model's AST/ZIR.
            while (true) {
                // A source as long as the limit allows is a long walk: it stops when the run does.
                try self.io.checkCancel();
                const token = lexer.next();
                if (token.tag == .eof) break;
                if (token.tag != .builtin or !std.mem.eql(u8, sentinel[token.loc.start..token.loc.end], "@import")) continue;
                if (lexer.next().tag != .l_paren) continue;
                const literal = lexer.next();
                if (literal.tag != .string_literal) continue;
                const spelling = std.zig.string_literal.parseAlloc(self.a, sentinel[literal.loc.start..literal.loc.end]) catch |err| switch (err) {
                    // No string: std's lowering of the file refuses it, and says where.
                    error.InvalidLiteral => continue,
                    error.OutOfMemory => |e| return e,
                };
                if (lexer.next().tag != .r_paren) continue;
                // The spelling is the source's: a path it names is parsed into one inside the
                // roots before anything opens it.
                const external = for (self.options.externals.items) |name| {
                    if (std.mem.eql(u8, name, spelling)) break true;
                } else false;
                if (external) {
                    try self.map(from, spelling, try self.externalInput(spelling), .every);
                    continue;
                }
                // A dependency's build script, by the name a build script imports it as.
                for (self.options.build_modules.items) |module| if (std.mem.eql(u8, spelling, module.name)) {
                    try self.map(from, spelling, self.load(module.path, false) catch |err| return unopened(self.problems, module.path, err, file_bytes), .build);
                };
                // A program's module, by its name: each root a `--module` of the name gives, as
                // modules of the program bind the name apart (a benchmark's `relic` is not the
                // library's root), an import of it read as any of them.
                var by_module = false;
                if (!std.mem.eql(u8, spelling, Project.std_module)) for (self.options.modules.items) |module| if (std.mem.eql(u8, spelling, module.name)) {
                    by_module = true;
                    try self.map(from, spelling, self.load(module.path, false) catch |err| return unopened(self.problems, module.path, err, file_bytes), .program);
                };
                if (by_module) continue;
                const target_path = (aegis.input.Untrusted(Spelling).init(.{ .from = cursor, .text = spelling }).parse(self, Loader.importPath) catch |err| switch (err) {
                    error.ImportOutsideRoots => return self.unread(from, token.loc.start, spelling, err),
                    else => return err,
                }) orelse {
                    // A module no `--module` names. `builtin` and `root` are Zig's own.
                    if (!self.options.partial or std.mem.eql(u8, spelling, "builtin") or std.mem.eql(u8, spelling, "root")) continue;
                    // std is no module of the build's: without it no rule reads what it is to.
                    if (std.mem.eql(u8, spelling, Project.std_module)) {
                        try self.problems.writeAll("glint: Zig's library is not found, and the files import std: give it (`--zig-lib-path DIR`, the `lib_dir` of `zig env`), or put zig on the path\n");
                        try self.problems.flush();
                        return error.FileNotFound;
                    }
                    try self.map(from, spelling, try self.unseenInput(spelling), .every);
                    continue;
                };
                const target = self.load(target_path, false) catch |err| switch (err) {
                    // A module may be named like a file that the build makes.
                    error.FileNotFound, error.NotDir => if (self.options.partial) {
                        try self.map(from, spelling, try self.unseenInput(spelling), .every);
                        continue;
                    } else return self.unread(from, token.loc.start, spelling, err),
                    error.ImportOutsideRoots => return self.unread(from, token.loc.start, spelling, err),
                    else => return unopened(self.problems, target_path, err, file_bytes),
                };
                try self.map(from, spelling, target, .every);
            }
        }
    }

    /// Where an import's name is bound: in every compilation that compiles the file (a path,
    /// std, an external module), or in one alone: a `--module`'s in the program's, a
    /// `--build-module`'s in the build runner's.
    const Bound = enum { every, program, build };

    fn map(self: *Loader, from: usize, spelling: []const u8, target: usize, bound: Bound) !void {
        for (self.mappings.items) |m| if (m.from == from and m.target == target and std.mem.eql(u8, m.spelling, spelling)) return;
        try self.mappings.append(self.a, .{ .from = from, .spelling = spelling, .target = target });
        try self.bound.append(self.a, bound);
    }

    /// The compilations that compile each loaded file, as Zig's build has them. A build script
    /// (a `build.zig` beside its package's `build.zig.zon`) is the build runner's, and so is
    /// each file it reaches; every other file is the program's, and so is each file it reaches.
    /// A `--module` names a module of the program's and a `--build-module` a dependency's build
    /// script: the build runner binds a name to the second, the program to the first. A build
    /// script's import of a name only `--module` gives reaches nothing
    /// (`binding.Unknown.missing_mapping`), never the library's root.
    fn compile(self: *Loader) !void {
        const count = self.inputs.items.len;
        const build = try self.a.alloc(bool, count);
        const program = try self.a.alloc(bool, count);
        for (build, 0..) |*is, position| is.* = self.inputs.items[position].bodiless() == null and try self.buildScript(self.canonical_paths.items[position]);
        self.reach(build, .build);
        for (program, build) |*is, built| is.* = !built;
        self.reach(program, .program);
        for (self.inputs.items, build, program) |*input, built, made| input.compilations = if (built and made) .both else if (built) .build else .program;
        // A name bound in one compilation holds in it alone; from a file only the other
        // compiles it reaches nothing.
        var kept: usize = 0;
        for (self.mappings.items, self.bound.items) |mapping, bound| {
            var edge = mapping;
            const in: Project.Compilations = switch (bound) {
                .every => mapping.compilation orelse self.inputs.items[mapping.from].compilations,
                .program => .program,
                .build => .build,
            };
            switch (self.inputs.items[mapping.from].compilations) {
                .both => if (bound != .every) {
                    edge.compilation = in;
                },
                else => |only| if (only != in) continue,
            }
            self.mappings.items[kept] = edge;
            kept += 1;
        }
        self.mappings.shrinkRetainingCapacity(kept);
    }

    /// Marks every file an import of a marked file reaches in `compilation`.
    fn reach(self: *Loader, marked: []bool, compilation: Bound) void {
        var changed = true;
        while (changed) {
            changed = false;
            for (self.mappings.items, self.bound.items) |mapping, bound| {
                if (bound != .every and bound != compilation) continue;
                if (marked[mapping.from] and !marked[mapping.target]) {
                    marked[mapping.target] = true;
                    changed = true;
                }
            }
        }
    }

    /// Whether `canonical` is a build script: `build.zig` in a package's root, beside the
    /// `build.zig.zon` that names the package.
    fn buildScript(self: *Loader, canonical: []const u8) !bool {
        if (!std.mem.eql(u8, std.Io.Dir.path.basename(canonical), "build.zig")) return false;
        return try self.manifest(std.Io.Dir.path.dirname(canonical) orelse return false) != null;
    }

    /// Names the `@import` the run could not follow, where it is written, and how to map it,
    /// then fails the run with `err` (`traversal_failure`): a module name spelled like a file
    /// (`@import("gantry.zig")`) that no `--module` maps is read as a relative path, as Zig does.
    fn unread(self: *Loader, from: usize, offset: usize, spelling: []const u8, err: anytype) (@TypeOf(err) || std.Io.Writer.Error) {
        const input = self.inputs.items[from];
        const at = std.zig.findLineColumn(input.bytes, offset);
        const why = switch (err) {
            error.ImportOutsideRoots => "is a path outside the run's roots",
            else => "names no module this run maps and no file",
        };
        try self.problems.print("{s}:{d}:{d}: `@import(\"{f}\")` {s}: map the module (`--module {f}=FILE`), or give the file\n", .{ input.name, at.line + 1, at.column + 1, std.zig.fmtString(spelling), why, std.zig.fmtString(spelling) });
        return err;
    }

    /// An `@import` a loaded file spells, and the file it is written in.
    const Spelling = struct { from: usize, text: []const u8 };

    /// The file an import names: std's root, or a relative path,
    /// resolved against the importing file's directory, inside the roots as Zig requires of a
    /// module's imports; null for a name that is no file of the run.
    fn importPath(self: *Loader, spelling: Spelling) error{ OutOfMemory, ImportOutsideRoots }!?[]const u8 {
        if (std.mem.eql(u8, spelling.text, "std")) {
            const lib = self.options.zig_lib_path orelse return null;
            return try std.Io.Dir.path.join(self.a, &.{ lib, "std", "std.zig" });
        }
        // A relative path names a Zig file or a ZON one (`@import("data.zon")`), read as ZON.
        if (!std.mem.endsWith(u8, spelling.text, ".zig") and !std.mem.endsWith(u8, spelling.text, ".zon")) return null;
        if (spelling.from >= self.canonical_paths.items.len) return null;
        const path = try std.Io.Dir.path.resolveAlloc(self.a, &.{ std.Io.Dir.path.dirname(self.canonical_paths.items[spelling.from]) orelse ".", spelling.text });
        for (self.roots.items) |root| if (within(root, path)) return path;
        return error.ImportOutsideRoots;
    }
};

/// The bytes of `dir/build.zig.zon`; null where there is none.
fn manifestIn(a: std.mem.Allocator, io: std.Io, dir: []const u8) !?[]const u8 {
    const path = try std.Io.Dir.path.join(a, &.{ dir, Policy.manifest_path });
    return aegis.own.readFile(io, std.Io.Dir.cwd(), path, a, .fromRaw(1024 * 1024)) catch |err| switch (err) {
        error.FileNotFound, error.NotDir => null,
        else => return err,
    };
}

/// Whether `path` is `root` or below it, both canonical: absolute, with the host's separator alone. A
/// root of the file system ends in one (`/`, `D:\`).
fn within(root: []const u8, path: []const u8) bool {
    if (!std.mem.startsWith(u8, path, root)) return false;
    return path.len == root.len or (root.len != 0 and std.Io.Dir.path.isSep(root[root.len - 1])) or std.Io.Dir.path.isSep(path[root.len]);
}

/// What a caller asks of the run before its line is read: a record of how the run went, at
/// `--result`, so a line glint refuses still leaves one. It comes first; the rest of the line
/// is glint's own (`Arguments`).
const Request = struct {
    result: ?[]const u8 = null,
    run_id: ?[]const u8 = null,
    arguments: []const []const u8 = &.{},
    pub const spec: ensign.Spec(@This()) = .{
        .name = "glint",
        .help = null,
        .options = .{
            .result = .{ .value_name = "FILE", .hint = .file, .help = "Write the run's record here" },
            .run_id = .{ .value_name = "ID", .help = "The run's name in its record" },
            .arguments = .{ .positional = true, .raw = true, .value_name = "ARGUMENT" },
        },
    };
};

/// glint's command line, read from this declaration by ensign: the rules and their levels,
/// the code options, and the files with what their imports reach.
pub const Arguments = struct {
    files: []const []const u8 = &.{},
    only: []const []const u8 = &.{},
    reviewed: bool = false,
    config: ?[]const u8 = null,
    report: []const []const u8 = &.{},
    gate: []const []const u8 = &.{},
    disable: []const []const u8 = &.{},
    rules: bool = false,
    explain: ?[]const u8 = null,
    format: Report.Format = .text,
    max_line_length: ?u32 = null,
    max_function_lines: ?u32 = null,
    strict_suppressions: bool = false,
    metrics: bool = false,
    fix: bool = false,
    write_known: bool = false,
    zig_lib_path: ?[]const u8 = null,
    module: []const []const u8 = &.{},
    build_module: []const []const u8 = &.{},
    exported: []const []const u8 = &.{},
    external: []const []const u8 = &.{},
    root: []const []const u8 = &.{},
    package: []const []const u8 = &.{},
    files_from: []const []const u8 = &.{},
    input_directory: []const []const u8 = &.{},
    compiled: []const []const u8 = &.{},
    completions: ?ensign.Shell = null,
    man: bool = false,
    pub const spec: ensign.Spec(@This()) = .{
        .name = "glint",
        .version = release.version,
        .about = "A linter for Zig on Zig's own parser and semantic form",
        .description = "Give a package's directory (`glint .`) to check the files its lint step checks, a directory in it for those below it, or files; no path patterns, no build.zig execution. A run on a directory says what only the build could give it: the modules it maps, the rules those declare, the types without --compiled. The rules are those of the package the first of them is in, by its glint.json and build.zig.zon, or the profile `standard` where it has no glint.json; --config names another, --reviewed reads none, and --only checks its rules alone under the configuration's options; --report, --gate and --disable then set a rule's level, in every file given. What the package ships, by the build.zig.zon beside the configuration or in this directory, is held to the bans too; with none, every file is. The rules a package the files import declares in its lint_rules join the run, each at its own default. A caller that wants the run's record names it first: --result FILE --run-id ID. Suppress one site with " ++ Suppression.opening ++ "Z013 -- written reason. Exit: 0 complete, with no finding at gate; 1 a finding at gate; 2 input, tool or incomplete analysis.",
        .options = .{
            .files = .{ .positional = true, .value_name = "PATH", .hint = .file, .help = "A package's directory, a directory in it, or a file, to check" },
            .only = .{ .value_name = "ID", .section = "Rules", .help = "Check only this rule, repeated, and gate on it" },
            .reviewed = .{ .negatable = false, .section = "Rules", .help = "Every rule not off by default, at report level, whatever the package's glint.json says" },
            .config = .{ .value_name = "FILE", .hint = .file, .section = "Rules", .help = "The glint.json to read, in place of the package's own: its profile, rule levels and code options; beside --only, its options alone" },
            .report = .{ .value_name = "ID", .section = "Rules", .help = "Report this rule, repeated: a finding is printed and fails nothing" },
            .gate = .{ .value_name = "ID", .section = "Rules", .help = "Gate on this rule, repeated: a finding fails the run" },
            .disable = .{ .value_name = "ID", .section = "Rules", .help = "Leave this rule out, repeated" },
            .rules = .{ .negatable = false, .section = "Rules", .help = "List every rule with its level (gate, report or off) under these options, its kind and what it finds, and check nothing; with files, the rules the packages they import declare too" },
            .explain = .{ .value_name = "ID", .section = "Rules", .help = "Say what this rule claims, what it reads and what it leaves, with its level here and under each profile, and check nothing; a package's rule is read with a file that imports the package" },
            .format = .{ .help = "How the report is written: text shows each finding's line of source with its place marked, line is one line a finding, for editors and logs" },
            .max_line_length = .{ .value_name = "N", .help = "The line length Z024's readability report allows, in bytes; 100 by default" },
            .max_function_lines = .{ .value_name = "N", .help = "The lines P003 allows a function; 120 by default" },
            .strict_suppressions = .{ .negatable = false, .help = "A suppression that suppresses nothing makes the run incomplete" },
            .metrics = .{ .negatable = false, .help = "Count each file's functions and assertion calls into the report" },
            .fix = .{ .negatable = false, .help = "Write each finding's fix to its file, and drop from each suppression the rules that met no site under it; the report is the run before them" },
            .write_known = .{ .negatable = false, .help = "Make the file glint.json names as `known` of what fails the run now, once: from then on those findings fail nothing, and one that is gone must leave the file, which --fix does" },
            .zig_lib_path = .{ .value_name = "DIR", .hint = .directory, .section = "Inputs", .help = "Zig's library, for std's imports; without it, ZIG_LIB_DIR, or the library beside the zig on the path" },
            .module = .{ .value_name = "NAME=FILE", .section = "Inputs", .help = "A module the files import by name, and its root file, repeated; a name given several roots (modules that bind it apart) reaches each" },
            .build_module = .{ .value_name = "NAME=FILE", .section = "Inputs", .help = "A dependency's build script a build script imports by name (`@import(\"aegis\")` in build.zig), repeated: without one, a build script's import of a name only --module gives reaches nothing" },
            .exported = .{ .value_name = "FILE", .hint = .file, .section = "Inputs", .help = "The root of a module the package exports, repeated: Z012 reads the public surface these reach, and none without one" },
            .external = .{ .value_name = "NAME", .section = "Inputs", .help = "A module whose bytes a build step makes (translate-c, a Run step's output), repeated: an import of it is read as nothing glint has, never linted" },
            .root = .{ .value_name = "DIR", .hint = .directory, .section = "Inputs", .help = "A directory imports may read files from, repeated" },
            .package = .{ .value_name = "NAME=DIR", .section = "Inputs", .help = "The package whose files a directory holds, repeated" },
            .files_from = .{ .value_name = "FILE", .hint = .file, .section = "Inputs", .help = "A file naming files to check under this directory, one a line, repeated" },
            .input_directory = .{ .value_name = "DIR", .hint = .directory, .hidden = true, .help = "A directory the caller's build reads; never a selection of files" },
            .compiled = .{ .value_name = "[SYSTEM=]BINARY", .hint = .file, .section = "Inputs", .help = "A test root the package's build compiled with Zig's self-hosted x86_64 backend (-ofmt=elf -fno-llvm -fno-lld), its files named relative to this directory, repeated: a local's or parameter's type is what its DWARF gives, and one of a function no binary holds is not reached. With the system each was compiled for (windows=BINARY), each system is judged by its own, and a finding that does not hold on all says where it does" },
            .completions = .{ .value_name = "SHELL", .section = "Documentation", .help = "Write the completion script for this shell, to put where it loads completions from, and check nothing" },
            .man = .{ .negatable = false, .section = "Documentation", .help = "Write the manual page, to put in a man path as man1/glint.1, and check nothing" },
        },
        // A run of some rules sees only what they cover: it never names an older escape.
        // A document says its own profile.
        .conflicts = &.{ &.{ .only, .reviewed }, &.{ .config, .reviewed }, &.{ .completions, .man, .rules, .explain }, &.{ .rules, .format }, &.{ .explain, .format }, &.{ .rules, .fix }, &.{ .explain, .fix }, &.{ .write_known, .fix }, &.{ .write_known, .only }, &.{ .write_known, .reviewed }, &.{ .write_known, .rules }, &.{ .write_known, .explain } },
    };
};

/// A file of known findings, and the bytes a change of it is made from.
const KnownFile = struct { path: []const u8, bytes: []const u8, entries: []const Known.Entry };

/// Reads the package's known findings, or, with `--write-known`, sees that there is no file of them yet.
fn knownOf(a: std.mem.Allocator, io: std.Io, result: *Parsed, arguments: Arguments, problems: *std.Io.Writer) !void {
    const document = arguments.config orelse Policy.document_path;
    const name = result.policy.known() orelse {
        if (!arguments.write_known) return;
        try problems.print("glint: {s} names no file of known findings to write: give it one (`\"known\": \"glint-known.json\"`)\n", .{document});
        try problems.flush();
        return error.InvalidConfiguration;
    };
    const path = try std.Io.Dir.path.join(a, &.{ result.directory, name });
    const bytes = aegis.own.readFile(io, std.Io.Dir.cwd(), path, a, .fromRaw(document_bytes)) catch |err| switch (err) {
        error.FileNotFound => {
            if (arguments.write_known) {
                result.write_known = path;
                return;
            }
            try problems.print("glint: {s}: known: `{s}` is not there: `--write-known` makes it, of what fails the run now\n", .{ document, name });
            try problems.flush();
            return error.InvalidConfiguration;
        },
        else => return unopened(problems, path, err, document_bytes),
    };
    if (arguments.write_known) {
        try problems.print("glint: {s} is there: `--write-known` makes it once, and it only shrinks; a finding is added to it by hand\n", .{name});
        try problems.flush();
        return error.InvalidConfiguration;
    }
    if (arguments.only.len != 0) return;
    var problem: Known.Problem = .{};
    const entries = Known.parse(a, bytes, &problem) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidKnown => {
            try problems.print("glint: {s}: ", .{name});
            if (problem.line != 0) try problems.print("{d}:{d}: ", .{ problem.line, problem.column });
            try problems.print("{s}\n", .{problem.why});
            try problems.flush();
            return error.InvalidConfiguration;
        },
    };
    result.known = .{ .path = path, .bytes = bytes, .entries = entries };
}

/// Makes the file of known findings of what `report` found that fails a run, at a release too, and says
/// how many of each rule it holds. A vendored copy's findings fail nothing. False where the run is
/// incomplete, which leaves some out.
fn writeKnown(a: std.mem.Allocator, io: std.Io, path: []const u8, project: *const Project, places: *const Places, report: *const Report, policy: *const Policy, vendored: []const ?Policy.Vendored, problems: *std.Io.Writer) !bool {
    if (!report.complete) {
        try problems.writeAll("glint: no known findings are written: the run is incomplete, and would leave some out\n");
        try problems.flush();
        return false;
    }
    var failing: std.ArrayList(Report.Diagnostic) = .empty;
    for (report.diagnostics) |found| if (vendored[@backingInt(found.span.file)] == null and policy.fails(found.rule, found.level, true)) try failing.append(a, found);
    const entries = try Known.of(a, project, places, failing.items);
    if (entries.len == 0) {
        try problems.writeAll("glint: no known findings are written: there is none, so take `known` out of the configuration\n");
        try problems.flush();
        return true;
    }
    var bytes: std.Io.Writer.Allocating = .init(a);
    try Known.write(&bytes.writer, entries);
    _ = airlock.writeFile(io, std.Io.Dir.cwd(), path, bytes.written(), .{}) catch |err| return unopened(problems, path, err, document_bytes);
    var counts: std.array_hash_map.String(usize) = .empty;
    for (entries) |entry| (try counts.getOrPutValue(a, entry.rule, 0)).value_ptr.* += entry.count;
    try problems.print("glint: {s}: written, and these fail nothing from the next run on:", .{path});
    for (counts.keys(), counts.values(), 0..) |rule, count, i| try problems.print("{s} {s} {d}", .{ if (i == 0) "" else ",", rule, count });
    try problems.writeByte('\n');
    try problems.flush();
    return true;
}

/// Takes out of the file of known findings what the run says is gone. False, and the file left, where it
/// changed since the run read it.
fn shrinkKnown(a: std.mem.Allocator, io: std.Io, file: KnownFile, gone: []const Report.Known.Gone, problems: *std.Io.Writer) !bool {
    if (gone.len == 0) return true;
    const left = try Known.without(a, file.entries, gone);
    var bytes: std.Io.Writer.Allocating = .init(a);
    try Known.write(&bytes.writer, left);
    const made = Fix.write(a, io, file.path, file.bytes, bytes.written()) catch |err| return unopened(problems, file.path, err, document_bytes);
    if (made)
        try problems.print("glint: {s}: {d} entries that hold no longer are out of it{s}\n", .{ file.path, gone.len, if (left.len == 0) "; it holds none now, so remove it and `known`" else "" })
    else
        try problems.print("glint: {s}: changed since this run read it, and left as it is; run glint again\n", .{file.path});
    try problems.flush();
    return made;
}

/// The package the arguments name files of, and its configuration.
const Home = struct {
    /// The package's directory, canonical; the one glint runs in where they are in no package.
    directory: []const u8,
    /// Whether that is a package's.
    package: bool,
    /// Its `glint.json`, or what stands for one; null for every default.
    document: ?[]const u8,
    /// Whether the document is the package's own, which no argument named.
    found: bool = false,
};

/// Where the configuration is: `--config`'s file, else the package the first path given is in, by its
/// `glint.json` and `build.zig.zon`; with no path, the package glint runs in.
fn homeOf(a: std.mem.Allocator, io: std.Io, arguments: Arguments, problems: *std.Io.Writer) !Home {
    const working = try std.Io.Dir.cwd().realPathFileAlloc(io, ".", a);
    if (arguments.config) |path| {
        const document = aegis.own.readFile(io, std.Io.Dir.cwd(), path, a, .fromRaw(document_bytes)) catch |err| return unopened(problems, path, err, document_bytes);
        return .{ .directory = std.Io.Dir.path.dirname(try std.Io.Dir.cwd().realPathFileAlloc(io, path, a)) orelse ".", .package = true, .document = document };
    }
    // `--only` starts from no rule and no code option but a configuration's.
    const bare: ?[]const u8 = if (arguments.only.len != 0) "{\"profile\": \"none\"}" else if (arguments.reviewed) "{\"profile\": \"reviewed\"}" else null;
    const start = if (arguments.files.len == 0) working else at: {
        const first = arguments.files[0];
        // One that cannot be opened is named where the run reads it.
        const canonical = std.Io.Dir.cwd().realPathFileAlloc(io, first, a) catch |err| switch (err) {
            error.Canceled, error.OutOfMemory => |e| return e,
            else => break :at working,
        };
        break :at if (try isDirectory(io, canonical)) canonical else std.Io.Dir.path.dirname(canonical) orelse canonical;
    };
    const directory = try PackageFiles.packageAt(a, io, start) orelse return .{ .directory = working, .package = false, .document = bare };
    if (arguments.reviewed) return .{ .directory = directory, .package = true, .document = bare };
    const path = try std.Io.Dir.path.join(a, &.{ directory, Policy.document_path });
    const document = aegis.own.readFile(io, std.Io.Dir.cwd(), path, a, .fromRaw(document_bytes)) catch |err| switch (err) {
        error.FileNotFound => return .{ .directory = directory, .package = true, .document = bare },
        else => return unopened(problems, path, err, document_bytes),
    };
    return .{ .directory = directory, .package = true, .document = document, .found = true };
}

/// Whether `path` is a directory. One that cannot be told is taken for a file, and named where it is read.
fn isDirectory(io: std.Io, path: []const u8) error{Canceled}!bool {
    const stat = std.Io.Dir.cwd().statFile(io, path, .{}) catch |err| switch (err) {
        error.Canceled => |e| return e,
        else => return false,
    };
    return stat.kind == .directory;
}

/// What the arguments ask: the policy, the rules named (checked once the packages' rules are read),
/// the code options and the inputs.
fn options(a: std.mem.Allocator, io: std.Io, arguments: Arguments, environ: ?*const std.process.Environ.Map, problems: *std.Io.Writer) !Parsed {
    const home = try homeOf(a, io, arguments, problems);
    const directory = home.directory;
    const document = home.document;
    const manifest = if (home.package) try manifestIn(a, io, directory) else null;
    var diagnostics: Policy.Diagnostics = .init(a);
    // Both are the checked repository's content: input, which `Policy.read` parses. `--only` takes
    // no level from the policy, so what is said of its levels is not said.
    const policy = Policy.read(a, document, manifest, .{ .diagnostics = &diagnostics }) catch |err| {
        try tell(problems, &diagnostics, arguments.config);
        return err;
    };
    // `--rules` and `--explain` outside a package check no file, so nothing is held to what one ships.
    const answers = !home.package and arguments.files.len + arguments.files_from.len == 0 and (arguments.rules or arguments.explain != null);
    if (arguments.only.len == 0 and !answers) try tell(problems, &diagnostics, arguments.config);
    for (policy.exceptions()) |entry| std.Io.Dir.cwd().access(io, try std.Io.Dir.path.join(a, &.{ directory, entry.path }), .{}) catch |err| switch (err) {
        error.FileNotFound => {
            try problems.print("glint: {s}: function_exceptions: `{s}` is no file, so `{s}` has no length of its own: name the file it is in, or remove the entry\n", .{ arguments.config orelse Policy.document_path, entry.path, entry.function });
            try problems.flush();
            return error.InvalidConfiguration;
        },
        else => return unopened(problems, entry.path, err, file_bytes),
    };
    var result: Parsed = .{ .policy = policy, .directory = directory, .config = policy.config(), .format = arguments.format, .zig_lib_path = arguments.zig_lib_path, .found = home.found };
    if (result.zig_lib_path == null) if (environ) |map| {
        result.zig_lib_path = try ZigLibrary.find(a, io, map);
    };
    // A seam's and a test input's paths are from the package's directory, a relative input's name
    // from the working one.
    result.config.paths_from = directory;
    result.config.names_from = try std.Io.Dir.cwd().realPathFileAlloc(io, ".", a);
    result.only = arguments.only;
    result.levels = .{ .{ arguments.report, .report }, .{ arguments.gate, .gate }, .{ arguments.disable, .off } };
    if (arguments.max_line_length) |n| result.config.max_line_length = n;
    if (arguments.max_function_lines) |n| result.config.max_function_lines = n;
    if (arguments.strict_suppressions) result.config.strict_suppressions = true;
    if (arguments.metrics) result.config.metrics = true;
    result.fix = arguments.fix;
    try result.roots.appendSlice(a, arguments.root);
    for (arguments.module) |mapping| try result.modules.append(a, named(mapping) orelse return error.InvalidModule);
    for (arguments.build_module) |mapping| try result.build_modules.append(a, named(mapping) orelse return error.InvalidModule);
    try result.exported.appendSlice(a, arguments.exported);
    try result.externals.appendSlice(a, arguments.external);
    for (arguments.package) |mapping| try result.packages.append(a, named(mapping) orelse return error.InvalidPackage);
    for (arguments.files) |path| if (try isDirectory(io, path))
        try checked(a, io, &result, home, path, try canonicalOf(a, io, path, problems), problems)
    else
        try result.files.append(a, path);
    if (result.partial and result.exported.items.len == 0) try exportsOf(a, io, &result);
    if (!arguments.rules and arguments.explain == null) try knownOf(a, io, &result, arguments, problems);
    for (arguments.files_from) |from| {
        const read = aegis.own.readFile(io, std.Io.Dir.cwd(), from, a, .fromRaw(document_bytes)) catch |err| return unopened(problems, from, err, document_bytes);
        // A list is a file, which may be what a repository holds: its paths are parsed into
        // ones under the directory glint runs in before any is opened.
        try result.files.appendSlice(a, try aegis.input.Untrusted([]const u8).init(read).parse(a, fileList));
    }
    return result;
}

/// Adds the files of the directory `path`, `canonical` where it is: those of the package's lint below it,
/// the others of that lint beside them (`Parsed.beside`), or every Zig file where it is in no package. One with none, or of another package than the run's, is
/// refused.
fn checked(a: std.mem.Allocator, io: std.Io, result: *Parsed, home: Home, path: []const u8, canonical: []const u8, problems: *std.Io.Writer) !void {
    result.partial = true;
    if (home.package) {
        const own = try PackageFiles.packageAt(a, io, canonical);
        if (own == null or !std.mem.eql(u8, own.?, home.directory)) return refusedPath(problems, path, "is not of the package this run reads ({s}): run glint once for each", .{home.directory});
    }
    const from = if (home.package) home.directory else canonical;
    var opened = try std.Io.Dir.cwd().openDir(io, from, .{});
    defer opened.close(io);
    const found = if (home.package) try PackageFiles.select(a, io, opened, &result.policy) else try PackageFiles.loose(a, io, opened);
    for (found.absent) |entry| try problems.print("glint: {s}: paths: {s}: not found\n", .{ Policy.document_path, entry });
    for (found.other) |entry| try problems.print("glint: {s}: paths: {s}: not a Zig file or a directory\n", .{ Policy.document_path, entry });
    if (found.absent.len + found.other.len != 0) {
        try problems.flush();
        return error.InvalidConfiguration;
    }
    const cwd = try std.Io.Dir.cwd().realPathFileAlloc(io, ".", a);
    const before = result.files.items.len;
    for (found.files) |file| {
        // Found by its path from the package, `/` between the parts: canonical, as `path` is, before the
        // two are compared, and named with `/` on every system.
        const absolute = try std.Io.Dir.path.resolveAlloc(a, &.{ from, file });
        const list = if (within(canonical, absolute)) &result.files else &result.beside;
        const name = try std.Io.Dir.path.relativeAlloc(a, cwd, null, cwd, absolute);
        if (std.Io.Dir.path.sep == '\\') std.mem.replaceScalar(u8, name, '\\', '/');
        try list.append(a, name);
    }
    if (result.files.items.len == before) return refusedPath(problems, path, "holds no Zig file {s}", .{if (home.package) "the package's lint checks: it checks what the package ships, build.zig, examples, ci, conformance, bench and what `paths` in glint.json adds, and leaves a build of its own to that build's lint" else "outside a build of its own"});
    result.whole = result.whole or std.mem.eql(u8, canonical, home.directory);
    // An import may name any file of the package, whichever were asked.
    try result.roots.append(a, from);
}

fn refusedPath(problems: *std.Io.Writer, path: []const u8, comptime why: []const u8, args: anytype) (std.Io.Writer.Error || error{InvalidArguments}) {
    try problems.print("glint: {s} " ++ why ++ "\n", .{path} ++ args);
    try problems.flush();
    return error.InvalidArguments;
}

/// The modules the package's build script exports, where the command line states none.
fn exportsOf(a: std.mem.Allocator, io: std.Io, result: *Parsed) !void {
    const path = try std.Io.Dir.path.join(a, &.{ result.directory, "build.zig" });
    const source = aegis.own.readFileSentinel(io, std.Io.Dir.cwd(), path, a, .fromRaw(file_bytes), 0) catch |err| switch (err) {
        error.FileNotFound => return,
        // The run reads the script again as one of its files, and says there what is wrong with it.
        error.StreamTooLong => return,
        else => return err,
    };
    const exported = try PackageFiles.exports(a, source);
    result.exports_unread = exported.unread;
    for (exported.roots) |root| {
        const absolute = try std.Io.Dir.path.join(a, &.{ result.directory, root });
        std.Io.Dir.cwd().access(io, absolute, .{}) catch |err| switch (err) {
            error.FileNotFound => {
                result.exports_unread = true;
                continue;
            },
            else => return err,
        };
        try result.exported.append(a, absolute);
    }
}

/// The first rule the command line names that glint and `definitions` do not have. Where
/// `own_form`, only a name of glint's own form (Z, P, D), which no package may declare: it is
/// unknown before the project is read, where any other waits for the packages' rules.
fn unknownRule(result: *const Parsed, definitions: []const Rule.Definition, own_form: bool) ?[]const u8 {
    for (result.only) |id| if (unknown(id, definitions, own_form)) return id;
    for (result.levels) |level| for (level[0]) |id| if (unknown(id, definitions, own_form)) return id;
    return null;
}

fn unknown(name: []const u8, definitions: []const Rule.Definition, own_form: bool) bool {
    if (own_form and (name.len == 0 or std.mem.findScalar(u8, "ZPD", name[0]) == null)) return false;
    return Rule.parseConfigured(name, definitions) == null;
}

/// Writes what `Policy` says of the document at `config` (null: there is none), the manifest and
/// the linter's own rules, a line each.
fn tell(problems: *std.Io.Writer, diagnostics: *const Policy.Diagnostics, config: ?[]const u8) std.Io.Writer.Error!void {
    if (diagnostics.items().len == 0) return;
    for (diagnostics.items()) |problem| try problems.print("glint: {s}: {s}\n", .{ switch (problem.file) {
        .document => config orelse Policy.document_path,
        .manifest => Policy.manifest_path,
        .project_rules => "the linter's own rules",
    }, problem.message });
    try problems.flush();
}

/// Refuses a run that names a rule it does not have (`unknownRule`), saying which.
fn refuseUnknown(result: *const Parsed, definitions: []const Rule.Definition, own_form: bool, problems: *std.Io.Writer) !void {
    const name = unknownRule(result, definitions, own_form) orelse return;
    try unknownNamed(problems, name, own_form or result.files.items.len != 0);
    return error.UnknownRule;
}

/// Says that no rule is named `name`; where the run read no file (`packages_read` false) and the name
/// may be a package's, how to have those.
fn unknownNamed(problems: *std.Io.Writer, name: []const u8, packages_read: bool) std.Io.Writer.Error!void {
    const may = !packages_read and !unknown(name, &.{}, true);
    try problems.print("glint: `{s}` is not a rule glint has{s}\n", .{ name, if (may) " of its own: one a package declares is read with a file that imports the package" else "" });
    try problems.flush();
}

/// What the configuration's seams and test inputs name. A pattern sweep refuses is named, with what
/// is wrong with it and where.
fn placesOf(a: std.mem.Allocator, config: Rule.Config, problems: *std.Io.Writer) (sweep.CompileError || std.Io.Writer.Error)!Places {
    var refused_pattern: Places.Refused = undefined;
    return Places.init(a, config, &refused_pattern) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidPattern, error.PatternTooLong => {
            try problems.print("glint: the pattern \"{s}\" in the configuration is refused at byte {d}: {t}\n", .{ refused_pattern.pattern, refused_pattern.problem.offset, refused_pattern.problem.reason });
            try problems.flush();
            return err;
        },
    };
}

/// What a file is held to, once the policy is resolved: `path`'s setting (from the package's
/// directory; null for a file outside it, which has the run's), under the command line's options and
/// then the rules it names, which hold in every file given. `definitions` has every rule of the run.
fn held(a: std.mem.Allocator, result: *const Parsed, definitions: []const Rule.Definition, path: ?[]const u8) !Rule.Config {
    const policy = if (path) |inside| try result.policy.forFile(a, inside) else result.policy.config();
    var config = result.config;
    config.selections = policy.selections;
    config.function_exceptions = policy.function_exceptions;
    if (result.only.len != 0) {
        config.selections = &.{};
        for (result.only) |id| {
            const rule = Rule.parseConfigured(id, definitions) orelse return error.UnknownRule;
            const reports = if (Rule.definition(rule, definitions)) |known| known.report_only else false;
            try select(a, &config, rule, if (reports) .report else .gate);
        }
    }
    for (result.levels) |level| for (level[0]) |id| try select(a, &config, Rule.parseConfigured(id, definitions) orelse return error.UnknownRule, level[1]);
    try config.validate();
    return config;
}

/// The bans the text report gives one line each: those the profile leaves reported, but the ones the
/// command line names, whose every site was asked for. `definitions` has every rule of the run.
fn inOneLine(a: std.mem.Allocator, result: *const Parsed, definitions: []const Rule.Definition) error{OutOfMemory}![]const Rule.Rule {
    if (result.only.len != 0) return &.{};
    var left: std.ArrayList(Rule.Rule) = .empty;
    next: for (result.policy.summed()) |rule| {
        for (result.levels) |level| for (level[0]) |id| if (Rule.parseConfigured(id, definitions) == rule) continue :next;
        try left.append(a, rule);
    }
    return left.items;
}

/// `config` with nothing at gate: what holds a vendored file while it is its upstream's copy, whose
/// verification answers for what is found in it.
fn reported(a: std.mem.Allocator, config: Rule.Config) !Rule.Config {
    const selections = try a.dupe(Rule.Config.Selection, config.selections);
    for (selections) |*selection| if (selection.level == .gate) {
        selection.level = .report;
    };
    var changed = config;
    changed.selections = selections;
    return changed;
}

/// The files a `--files-from` list names, one a line, blank lines aside: each a relative path
/// with no `..` part, so a file under the directory glint runs in.
fn fileList(a: std.mem.Allocator, bytes: []const u8) error{ OutOfMemory, FileListPathOutside }![]const []const u8 {
    var paths: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    while (lines.next()) |line| {
        const path = std.mem.trim(u8, line, "\r");
        if (path.len == 0) continue;
        if (std.Io.Dir.path.isAbsolute(path)) return error.FileListPathOutside;
        var parts = std.mem.tokenizeAny(u8, path, "/\\");
        while (parts.next()) |part| if (std.mem.eql(u8, part, "..")) return error.FileListPathOutside;
        try paths.append(a, path);
    }
    return paths.items;
}

/// `NAME=VALUE`, neither empty.
fn named(mapping: []const u8) ?Module {
    const equals = std.mem.findScalar(u8, mapping, '=') orelse return null;
    if (equals == 0 or equals + 1 == mapping.len) return null;
    return .{ .name = mapping[0..equals], .path = mapping[equals + 1 ..] };
}

/// What a command line runs with beside its arguments.
pub const Options = struct {
    /// Compiled project rules, run beside glint's own: a standalone command line for them.
    project_rules: []const RuleContext.Rule = &.{},
    /// Where each file is read: runs sharing a store read a file they share once, std's among
    /// them (glint's soundness suite, a run per case). Null: each run reads its own.
    store: ?*Project.Store = null,
    /// Where `--fix` puts each file it fixes. Null: over the file. Else in here, and no file is
    /// written: a caller that shows fixes (glint's soundness suite holds a hole's to the case's
    /// `fixed.zig`).
    fixed: ?*Fixed = null,
    /// Whether the text report has a terminal's colours: what `colours` says of the file the report
    /// goes to.
    colour: bool = false,
    /// The environment Zig's library is looked for in where the command line names none
    /// (`ZigLibrary`). Null: it is not looked for.
    environ: ?*const std.process.Environ.Map = null,
};

/// Whether a report written to `file` has colours: it is a terminal that takes them, and `NO_COLOR` is
/// not set, or is empty (no-color.org).
pub fn colours(io: std.Io, file: std.Io.File, environ: *const std.process.Environ.Map) std.Io.Cancelable!bool {
    const refused_colour = if (environ.get("NO_COLOR")) |value| value.len != 0 else false;
    // Windows's old console takes a call for each colour, not text: it has none.
    return try std.Io.Terminal.Mode.detect(io, file, refused_colour, false) == .escape_codes;
}

/// The files a run's fixes make, each made on `gpa`.
pub const Fixed = struct {
    gpa: std.mem.Allocator,
    files: std.ArrayList(File) = .empty,

    pub const File = struct { name: []const u8, bytes: []const u8 };

    pub fn deinit(self: *Fixed) void {
        for (self.files.items) |file| {
            self.gpa.free(file.name);
            self.gpa.free(file.bytes);
        }
        self.files.deinit(self.gpa);
    }
};

/// What `execute` fails with, beside the exit status it answers: a writer's failure, a cancel, the
/// file system's errors reading sources, configuration and records and writing results and fixes,
/// a refused command line or configuration, and the project's and the run's own.
pub const ExecuteError = error{
    WriteFailed,
    Canceled,
    InputOutput,
    SystemResources,
    IsDir,
    ConnectionResetByPeer,
    NotOpenForReading,
    SocketUnconnected,
    WouldBlock,
    AccessDenied,
    LockViolation,
    Unexpected,
    DiskQuota,
    FileTooBig,
    NoSpaceLeft,
    DeviceBusy,
    PermissionDenied,
    BrokenPipe,
    NotOpenForWriting,
    NoDevice,
    FileBusy,
    ProcessFdQuotaExceeded,
    SystemFdQuotaExceeded,
    PathAlreadyExists,
    SymLinkLoop,
    LinkQuotaExceeded,
    FileNotFound,
    NotDir,
    ReadOnlyFileSystem,
    NetworkNotFound,
    NameTooLong,
    BadPathName,
    PipeBusy,
    AntivirusInterference,
    FileLocksUnsupported,
    Streaming,
    OperationUnsupported,
    FileSystem,
    UnrecognizedVolume,
    DirNotEmpty,
    CrossDevice,
    HardwareFailure,
    OutOfMemory,
    StreamTooLong,
    Overflow,
    InvalidCharacter,
    InvalidIdentifier,
    InvalidHandle,
    AmbiguousSuppression,
    InvalidSelection,
    InvalidPattern,
    PatternTooLong,
    InvalidArguments,
    InvalidResultRequest,
    InvalidConfiguration,
    InvalidEscapeRecord,
    InvalidModule,
    InvalidPackage,
    FileListPathOutside,
    UnknownRule,
    MissingSource,
    FileBudgetExceeded,
    ImportOutsideRoots,
    SourceBudgetExceeded,
    SourceTooLarge,
    SourceTooComplex,
    InvalidMapping,
    DuplicateMapping,
    ProjectBudgetExceeded,
    SnapshotLimit,
    MalformedSuppression,
    InvalidProject,
    InvalidEdit,
} || Fix.WriteError;

/// Runs glint on `args`, the program's name first: the report, help or version to `writer`,
/// a mistake in the arguments to `problems`.
pub fn execute(gpa: std.mem.Allocator, io: std.Io, args: []const []const u8, writer: *std.Io.Writer, problems: *std.Io.Writer, setup: Options) ExecuteError!u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var diagnostic: ensign.Diagnostic = .{};
    const line = if (args.len == 0) args else args[1..];
    const request = switch (ensign.parse(Request, arena.allocator(), line, .{ .diagnostic = &diagnostic }) catch |err| return refused(err, diagnostic, problems)) {
        .parsed => |parsed| parsed,
        // `Request` leaves `--help` to the arguments and has no version, and a completion is
        // answered only where the environment is given.
        .help, .version, .complete => unreachable,
    };
    return executeRequest(gpa, io, request, writer, problems, setup);
}

/// `execute` over the process's own arguments, as ensign reads them (`parseArgs`, which decodes
/// them where the system's are not UTF-8): the program's entry.
pub fn executeArgs(gpa: std.mem.Allocator, io: std.Io, args: std.process.Args, writer: *std.Io.Writer, problems: *std.Io.Writer, setup: Options) ExecuteError!u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var diagnostic: ensign.Diagnostic = .{};
    const request = switch (ensign.parseArgs(Request, arena.allocator(), args, .{ .diagnostic = &diagnostic }) catch |err| return refused(err, diagnostic, problems)) {
        .parsed => |parsed| parsed,
        // As in `execute`: no environment is given, so no completion is asked.
        .help, .version, .complete => unreachable,
    };
    return executeRequest(gpa, io, request, writer, problems, setup);
}

fn executeRequest(gpa: std.mem.Allocator, io: std.Io, request: Request, writer: *std.Io.Writer, problems: *std.Io.Writer, setup: Options) ExecuteError!u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const requested = try Result.request(request.result, request.run_id);
    var record: Result.Record = .{ .run_id = if (requested) |req| req.run_id else "", .version = 1, .completed = false, .outcome = .running, .sources = 0, .findings = 0, .suppressed = 0, .output_bytes = 0, .output_sha256 = "" };
    try Result.publish(a, io, requested, record);
    const status = executeInner(gpa, a, io, request.arguments, writer, problems, &record, setup) catch |err| {
        if (err == error.Canceled) record.outcome = .canceled;
        if (err == error.OutOfMemory) record.outcome = .tool_failure;
        switch (err) {
            error.SourceTooLarge, error.SourceTooComplex, error.FileBudgetExceeded, error.SourceBudgetExceeded, error.ProjectBudgetExceeded, error.SnapshotLimit => record.outcome = .analysis_incomplete,
            else => {},
        }
        try Result.publish(a, io, requested, record);
        return err;
    };
    try Result.publish(a, io, requested, record);
    return status;
}

/// The compiled root `given` names (`--compiled [SYSTEM=]BINARY`), its files named under
/// `package_root` (`Compiled.load`). One that is not such a root is refused, saying why. What
/// stands before the `=` is a system only where it is one of Zig's: a path may hold an `=`.
fn readCompiled(gpa: std.mem.Allocator, io: std.Io, given: []const u8, package_root: []const u8, problems: *std.Io.Writer) !Compiled {
    const system = systemOf(given);
    const path = if (system != null) named(given).?.path else given; // unreachable: a system was named
    var root = Compiled.load(gpa, io, path, package_root) catch |err| switch (err) {
        error.OutOfMemory, error.Canceled => |e| return e,
        else => {
            try problems.print("glint: --compiled {s}: not read as an x86_64 ELF with Zig's DWARF ({t}); build it for x86_64, on any system, with -ofmt=elf -fno-llvm -fno-lld\n", .{ path, err });
            try problems.flush();
            return error.InvalidArguments;
        },
    };
    root.system = system;
    return root;
}

/// The system a `--compiled` names (`windows=BINARY`), null where it names none.
fn systemOf(given: []const u8) ?std.Target.Os.Tag {
    return std.meta.stringToEnum(std.Target.Os.Tag, (named(given) orelse return null).name);
}

/// The systems the `--compiled` in `given` name, in the order they are judged (`Runner.inOrder`).
/// Refused where some name theirs and some do not: what an unnamed one holds would be no system's.
fn systemsGiven(a: std.mem.Allocator, given: []const []const u8, problems: *std.Io.Writer) ![]const ?std.Target.Os.Tag {
    const tags = try a.alloc(?std.Target.Os.Tag, given.len);
    for (given, tags) |argument, *tag| {
        tag.* = systemOf(argument);
        if ((tag.* == null) == (tags[0] == null)) continue;
        try problems.print("glint: --compiled {s}: name the system of every root (windows=BINARY) or of none\n", .{argument});
        try problems.flush();
        return error.InvalidArguments;
    }
    return Runner.inOrder(a, tags);
}

/// Judges one system with its own roots of `given`, each read whole, and lets them go: the next
/// system's are read after, so a run holds one system's at a time however many it judges.
fn judgeSystem(gpa: std.mem.Allocator, io: std.Io, runner: *Runner, project: *const Project, tag: ?std.Target.Os.Tag, given: []const []const u8, package_root: []const u8, problems: *std.Io.Writer) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var roots: std.ArrayList(Compiled) = .empty;
    defer for (roots.items) |*root| root.deinit();
    try roots.ensureTotalCapacity(a, given.len);
    for (given) |argument| if (systemOf(argument) == tag) roots.appendAssumeCapacity(try readCompiled(gpa, io, argument, package_root, problems));
    const compiled = try a.alloc(*const Compiled, roots.items.len);
    for (compiled, roots.items) |*slot, *root| {
        try Lines.follow(root, project);
        slot.* = root;
    }
    try runner.judge(tag, compiled);
}

/// Reads into `loader` all the run was given: the files, the others of their package, the modules, what they
/// import and the compiled roots' own.
fn loadAll(loader: *Loader, configured: *const Parsed, record: *Result.Record) !void {
    const a = loader.a;
    const io = loader.io;
    const problems = loader.problems;
    for (configured.packages.items) |package| try loader.packages.append(a, .{ .name = package.name, .path = try canonicalOf(a, io, package.path, problems) });
    for (configured.roots.items) |root| try loader.roots.append(a, try canonicalOf(a, io, root, problems));
    for (configured.files.items) |path| {
        const position = loader.load(path, true) catch |err| return unopened(problems, path, err, file_bytes);
        const canonical = loader.canonical_paths.items[position];
        try loader.roots.append(a, std.Io.Dir.path.dirname(canonical) orelse canonical);
    }
    for (configured.beside.items) |path| _ = loader.load(path, false) catch |err| return unopened(problems, path, err, file_bytes);
    if (configured.zig_lib_path) |lib| try loader.roots.append(a, try canonicalOf(a, io, lib, problems));
    for ([_][]const Module{ configured.modules.items, configured.build_modules.items }) |modules| for (modules) |module| {
        const canonical = try canonicalOf(a, io, module.path, problems);
        try loader.roots.append(a, std.Io.Dir.path.dirname(canonical) orelse canonical);
    };
    record.outcome = .traversal_failure;
    try loader.imports();
    try loader.compile();
    for (configured.exported.items) |root| {
        const canonical = try canonicalOf(a, io, root, problems);
        if (loader.paths.get(canonical)) |position| loader.inputs.items[position].exported = true;
    }
}

fn executeInner(gpa: std.mem.Allocator, result_a: std.mem.Allocator, io: std.Io, args: []const []const u8, writer: *std.Io.Writer, problems: *std.Io.Writer, record: *Result.Record, setup: Options) !u8 {
    const project_rules = setup.project_rules;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    record.outcome = .argument_failure;
    const definitions = try a.alloc(Rule.Definition, project_rules.len);
    for (project_rules, 0..) |rule, i| definitions[i] = rule.definition;
    var diagnostic: ensign.Diagnostic = .{};
    const outcome = ensign.parse(Arguments, a, args, .{ .diagnostic = &diagnostic }) catch |err| return refused(err, diagnostic, problems);
    const arguments = switch (outcome) {
        .parsed => |parsed| parsed,
        .help => |page| {
            record.outcome = .output_failure;
            try page.write(writer, style);
            return told(writer, record);
        },
        .version => |version| {
            record.outcome = .output_failure;
            try version.write(writer);
            return told(writer, record);
        },
        // Only `parseArgs` answers a completion; these are the arguments themselves, and an
        // outcome no parse of them gives is a refusal, not a state the program cannot reach.
        .complete => return error.InvalidArguments,
    };
    if (arguments.completions != null or arguments.man) {
        record.outcome = .output_failure;
        try documentation(arguments, writer);
        return told(writer, record);
    }
    var configured = try options(a, io, arguments, setup.environ, problems);
    try refuseUnknown(&configured, definitions, true, problems);
    if (arguments.explain) |name| if (unknown(name, definitions, true)) {
        try unknownNamed(problems, name, true);
        return error.UnknownRule;
    };
    const asked = arguments.rules or arguments.explain != null;
    if (configured.files.items.len == 0) {
        if (!asked) {
            try problems.writeAll("glint: nothing to check: give a package's directory (`glint .`), a directory in it, or files\n");
            try problems.flush();
            return error.MissingSource;
        }
        // No file, so no package's rules: those the linter has, and what the document says of them.
        try refuseUnknown(&configured, definitions, false, problems);
        var noted: Policy.Diagnostics = .init(a);
        configured.policy.resolve(&.{}, definitions, .{ .diagnostics = &noted, .packages_read = false }) catch |err| {
            try tell(problems, &noted, arguments.config);
            return err;
        };
        return answerRules(arguments, try held(a, &configured, definitions, null), definitions, false, writer, problems, record);
    }
    const places = try placesOf(a, configured.config, problems);
    record.outcome = .input_failure;
    var loader: Loader = .{ .a = a, .io = io, .options = &configured, .places = &places, .problems = problems };
    try loadAll(&loader, &configured, record);
    record.outcome = .tool_failure;
    var over: ?usize = null;
    const reading: Project.Options = .{ .io = io, .store = setup.store, .refused = &over };
    var project = Project.init(gpa, loader.inputs.items, loader.mappings.items, reading) catch |err| {
        if (over) |position| try overLimit(problems, loader.inputs.items[position].name, err == error.SourceTooComplex, reading);
        return err;
    };
    defer project.deinit();
    // The rules the project's packages declare, then every name asked, now resolvable.
    const declared = Runner.packageRules(a, &project) catch |err| {
        if (err == error.InvalidSelection) if (try Runner.packageClash(a, &project)) |clash| try clashing(problems, &project, clash);
        return err;
    };
    const all = try std.mem.concat(a, Rule.Definition, &.{ definitions, declared });
    record.outcome = .argument_failure;
    try refuseUnknown(&configured, all, false, problems);
    var said: Policy.Diagnostics = .init(a);
    const unseen = for (loader.inputs.items) |input| {
        if (input.unseen) break true;
    } else false;
    // A name no rule of the run has is a mistake only where the run reads all the lint reads: else a
    // package may declare it that these files do not import, or that was left out.
    const all_read = !unseen and (configured.partial or !configured.found);
    configured.policy.resolve(declared, definitions, .{ .diagnostics = &said, .packages_read = all_read }) catch |err| {
        try tell(problems, &said, arguments.config);
        return err;
    };
    if (configured.only.len == 0) try tell(problems, &said, arguments.config);
    const config = try held(a, &configured, all, null);
    if (asked) return answerRules(arguments, config, all, true, writer, problems, record);
    const vendored = try a.alloc(?Policy.Vendored, loader.inputs.items.len);
    const files = try fileConfigs(a, &configured, all, &loader, &project, vendored);
    record.outcome = .tool_failure;
    const systems = try systemsGiven(a, arguments.compiled, problems);
    const package_root: []const u8 = if (arguments.compiled.len > 0) try std.Io.Dir.cwd().realPathFileAlloc(io, ".", a) else "";
    var runner: Runner = undefined;
    try runner.begin(gpa, &project, .{ .config = config, .files = files, .project_rules = project_rules, .io = io, .known = if (configured.known) |file| file.entries else &.{} });
    defer runner.deinit();
    for (systems) |tag| try judgeSystem(gpa, io, &runner, &project, tag, arguments.compiled, package_root, problems);
    var report = try runner.finish();
    defer report.deinit();
    if (configured.known) |file| {
        var directory = try std.Io.Dir.cwd().openDir(io, configured.directory, .{});
        defer directory.close(io);
        try Known.settle(&report, io, directory, file.entries, configured.whole);
    }
    if (unseen) report.not_seen.rules = try merged(a, report.not_seen.rules, try configured.policy.undeclared(a, definitions));
    // The package's own configuration, over some of its files: a seam or a test input that met none of them
    // is not said, as it may hold others.
    if (configured.found and !configured.whole) {
        report.seams = try met(a, Report.SeamCount, report.seams);
        report.test_inputs = try met(a, Report.TestInputCount, report.test_inputs);
    }
    const judged: Judged = .{ .project = &project, .report = &report, .inputs = loader.inputs.items, .places = &places, .vendored = vendored, .configured = &configured, .typed = arguments.compiled.len != 0, .exports_unread = configured.exports_unread and config.has(.Z012), .summed = try inOneLine(a, &configured, all) };
    return conclude(a, result_a, io, judged, setup, writer, problems, record);
}

/// A run whose rules have judged, as its end reads it.
const Judged = struct {
    project: *const Project,
    report: *const Report,
    inputs: []const Project.Input,
    places: *const Places,
    /// What each file is a copy of, by its place among the inputs.
    vendored: []const ?Policy.Vendored,
    configured: *const Parsed,
    /// Whether the run read compiled roots.
    typed: bool,
    /// Whether the package's build exports a module that Z012 would hold and the run could not read.
    exports_unread: bool,
    /// The rules whose findings the text report gives in one line (`inOneLine`).
    summed: []const Rule.Rule,
};

/// Writes the report, then the fixes and the known findings asked for, and answers the exit code.
fn conclude(a: std.mem.Allocator, result_a: std.mem.Allocator, io: std.Io, run: Judged, setup: Options, writer: *std.Io.Writer, problems: *std.Io.Writer, record: *Result.Record) !u8 {
    const report = run.report;
    const configured = run.configured;
    record.outcome = .output_failure;
    var rendered: std.Io.Writer.Allocating = .init(a);
    if (configured.format == .text)
        try report.writeText(&rendered.writer, run.project, .{ .colour = setup.colour, .summed = run.summed })
    else
        try report.write(&rendered.writer, run.project, configured.format);
    const bytes = rendered.written();
    try writer.writeAll(bytes);
    try writer.flush();
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    record.output_bytes = bytes.len;
    record.output_sha256 = try result_a.dupe(u8, &std.fmt.bytesToHex(&digest, .lower));
    if (configured.partial) try notSeen(problems, report, run.typed, run.exports_unread);
    try carried(problems, report, run.vendored);
    var moved = if (configured.fix) try fixFiles(a, io, run.project, report, run.vendored, setup.fixed, problems) else 0;
    if (configured.fix) if (configured.known) |file| {
        if (!try shrinkKnown(a, io, file, report.known.gone, problems)) moved += 1;
    };
    const written = if (configured.write_known) |path| try writeKnown(a, io, path, run.project, run.places, report, &configured.policy, run.vendored, problems) else false;
    for (run.inputs) |input| if (input.selected) {
        record.sources += 1;
    };
    record.findings = report.diagnostics.len;
    record.suppressed = report.suppressed;
    record.completed = report.complete and moved == 0;
    const failed = !written and for (report.diagnostics) |found| {
        if (configured.policy.fails(found.rule, found.level, false)) break true;
    } else false;
    record.outcome = if (!report.complete) .analysis_incomplete else if (moved != 0) .input_failure else if (failed) .findings else .clean;
    return if (!record.completed) 2 else if (failed) 1 else 0;
}

/// Answers `--rules` or `--explain`: `others` are the rules the run has beside glint's own, a
/// package's among them where `packages_read`. The levels are those of what the package ships.
fn answerRules(arguments: Arguments, config: Rule.Config, others: []const Rule.Definition, packages_read: bool, writer: *std.Io.Writer, problems: *std.Io.Writer, record: *Result.Record) !u8 {
    if (arguments.explain) |name| {
        const id = Rule.parseConfigured(name, others) orelse {
            try unknownNamed(problems, name, packages_read);
            return error.UnknownRule;
        };
        record.outcome = .output_failure;
        try RuleTexts.explain(writer, config, Rule.definition(id, others).?, style.width); // unreachable: parseConfigured gave an id of theirs
        return told(writer, record);
    }
    record.outcome = .output_failure;
    const counts = try RuleTexts.list(writer, config, others);
    const status = try told(writer, record);
    try problems.print("glint: {d} rules at gate, {d} only reported, {d} off{s}\n", .{ counts.get(.gate), counts.get(.report), counts.get(.off), if (packages_read) "" else "; the rules a package declares are listed with a file that imports it" });
    try problems.flush();
    return status;
}

/// The entries of `counts` that held anything.
fn met(a: std.mem.Allocator, comptime Count: type, counts: []const Count) error{OutOfMemory}![]const Count {
    var kept: std.ArrayList(Count) = .empty;
    for (counts) |count| {
        const held_any = if (Count == Report.TestInputCount) count.files != 0 else for (count.rules) |rule| {
            if (rule.sites != 0) break true;
        } else false;
        if (held_any) try kept.append(a, count);
    }
    return kept.items;
}

/// `first` and what of `second` is not in it, in order.
fn merged(a: std.mem.Allocator, first: []const []const u8, second: []const []const u8) error{OutOfMemory}![]const []const u8 {
    var names: std.array_hash_map.String(void) = .empty;
    for ([_][]const []const u8{ first, second }) |list| for (list) |name| try names.put(a, name, {});
    std.mem.sort([]const u8, names.keys(), {}, struct {
        fn less(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.less);
    return names.keys();
}

/// Says what the package's lint step sees and a run on a directory did not, so that nobody takes the one
/// for the other: the modules only the build maps, the rules those may declare, and the types of the
/// sites a rule left for want of a compiled root. Nothing where nothing was missed.
fn notSeen(problems: *std.Io.Writer, report: *const Report, typed: bool, exports: bool) std.Io.Writer.Error!void {
    const missed = report.not_seen;
    var sites: usize = 0;
    if (!typed) for (report.not_reached) |rule| {
        sites += rule.sites;
    };
    if (missed.modules.len == 0 and missed.rules.len == 0 and sites == 0 and !exports) return;
    try problems.writeAll("glint: this is not the package's whole lint, which its build's lint step runs. Not seen here:\n");
    if (missed.modules.len != 0) try listNames(problems, "modules the build maps (--module NAME=FILE gives one)", missed.modules);
    if (missed.rules.len != 0) try listNames(problems, "rules named here that those modules may declare", missed.rules);
    if (exports) try problems.writeAll("  modules the package exports whose root build.zig does not write as b.path(\"...\") (--exported FILE gives one), for Z012\n");
    if (sites != 0) try problems.print("  types: {d} sites a rule reads by type, left as not reached (--compiled gives a root)\n", .{sites});
    try problems.flush();
}

fn listNames(problems: *std.Io.Writer, what: []const u8, listed: []const []const u8) std.Io.Writer.Error!void {
    try problems.print("  {s}:", .{what});
    for (listed, 0..) |name, i| try problems.print("{s} {s}", .{ if (i == 0) "" else ",", name });
    try problems.writeByte('\n');
}

/// The setting each file given is held to, its own. A vendored one that is its upstream's copy
/// fails nothing, and no fix writes it: `vendored`, one for each input, is set to its entry, and to
/// null for every other.
fn fileConfigs(a: std.mem.Allocator, configured: *const Parsed, definitions: []const Rule.Definition, loader: *const Loader, project: *const Project, vendored: []?Policy.Vendored) ![]const Runner.FileConfig {
    @memset(vendored, null);
    var files: std.ArrayList(Runner.FileConfig) = .empty;
    for (loader.inputs.items, loader.canonical_paths.items, vendored, 0..) |input, canonical, *copy, position| {
        if (!input.selected) continue;
        const inside = try configured.inPackage(a, canonical) orelse continue;
        for (configured.policy.vendored()) |entry| if (std.mem.eql(u8, entry.path, inside) and entry.unchanged(input.bytes)) {
            copy.* = entry;
        };
        const setting = try held(a, configured, definitions, inside);
        try files.append(a, .{ .file = try project.fileAt(position), .config = if (copy.* != null) try reported(a, setting) else setting });
    }
    return files.items;
}

/// Says of each vendored file that is its upstream's copy what was found in it, and what answers for
/// that.
fn carried(problems: *std.Io.Writer, report: *const Report, vendored: []const ?Policy.Vendored) std.Io.Writer.Error!void {
    for (vendored, 0..) |copy, position| if (copy) |entry| {
        var found: usize = 0;
        for (report.diagnostics) |diagnostic| found += @intFromBool(@backingInt(diagnostic.span.file) == position);
        try problems.print("glint: {s}: {d} findings, carried by {s}'s verification: {s}\n", .{ entry.path, found, entry.upstream, entry.verification });
    };
    try problems.flush();
}

/// Makes the fixes `report` carries: each file they change replaced, or kept in `fixed` where a caller
/// asks for it, a vendored copy never. How many files were left as they are: each held other bytes by
/// then than the run read.
fn fixFiles(a: std.mem.Allocator, io: std.Io, project: *const Project, report: *const Report, vendored: []const ?Policy.Vendored, fixed: ?*Fixed, problems: *std.Io.Writer) !usize {
    var made: usize = 0;
    var written: usize = 0;
    var moved: usize = 0;
    const changed = try Fix.apply(a, project, report);
    for (changed) |file| {
        if (vendored[@backingInt(file.file)] != null) continue;
        const name = project.at(file.file).input.name;
        if (fixed) |keep| {
            const kept = try keep.files.addOne(keep.gpa);
            kept.* = .{ .name = try keep.gpa.dupe(u8, name), .bytes = &.{} };
            kept.bytes = try keep.gpa.dupe(u8, file.bytes);
        } else if (!try Fix.write(a, io, name, project.at(file.file).file.source, file.bytes)) {
            try problems.print("glint: {s}: changed since this run read it, and left as it is; run glint again\n", .{name});
            moved += 1;
            continue;
        }
        made += file.sites;
        written += 1;
    }
    try problems.print("glint: fixed {d} sites in {d} files\n", .{ made, written });
    try problems.flush();
    return moved;
}

/// Names a rule id two packages declare, and the files that declare it.
fn clashing(problems: *std.Io.Writer, project: *const Project, clash: PackageRules.Clash) std.Io.Writer.Error!void {
    const first, const second = clash.files;
    try problems.print("glint: `{s}` is declared by two packages, in {s} and in {s}: a run reads one rule under an id\n", .{ clash.id, project.at(first).input.name, project.at(second).input.name });
    try problems.flush();
}

/// The most bytes of one file glint reads.
const file_bytes = 16 * 1024 * 1024;

/// The most bytes of a configuration or a `--files-from` list glint reads.
const document_bytes = 4 * 1024 * 1024;

/// Names a file over the `limit` it is read to, and what to do.
fn tooLarge(problems: *std.Io.Writer, name: []const u8, limit: usize) std.Io.Writer.Error!void {
    try problems.print("{s}: over the {d} bytes glint reads of one file: split it\n", .{ name, limit });
}

/// Says which limit of `reading` the file named `name` is past: how deep or long its code is
/// (`complex`), or its bytes.
fn overLimit(problems: *std.Io.Writer, name: []const u8, complex: bool, reading: Project.Options) std.Io.Writer.Error!void {
    if (complex)
        try problems.print("{s}: brackets nested over {d} deep, or a statement of over {d} tokens, which glint does not read: split it\n", .{ name, reading.limits.nesting, reading.limits.expression_tokens })
    else
        try tooLarge(problems, name, file_bytes);
    try problems.flush();
}

/// The canonical path of one the command line gives; one that is not there is named.
fn canonicalOf(a: std.mem.Allocator, io: std.Io, path: []const u8, problems: *std.Io.Writer) (std.Io.Dir.RealPathFileAllocError || std.Io.Writer.Error)![:0]const u8 {
    return std.Io.Dir.cwd().realPathFileAlloc(io, path, a) catch |err| return unopened(problems, path, err, file_bytes);
}

/// Names the file at `path`, which the run could not read, with why, then fails with `err`. A
/// cancel and the run's own memory are no file's, and one over the `limit` it is read to is named
/// with what to do about it (`tooLarge`).
fn unopened(problems: *std.Io.Writer, path: []const u8, err: anytype, limit: usize) (@TypeOf(err) || std.Io.Writer.Error) {
    switch (@as(anyerror, err)) {
        error.Canceled, error.OutOfMemory, error.WriteFailed => {},
        error.StreamTooLong => try tooLarge(problems, path, limit),
        else => try problems.print("glint: {s}: {t}\n", .{ path, err }),
    }
    try problems.flush();
    return err;
}

/// How help and messages are laid out: wrapped, and with no colours.
const style: ensign.Style = .{ .width = 100 };

/// The completion script or the manual page `arguments` asks for, both made of the options help gives.
fn documentation(arguments: Arguments, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    if (arguments.completions) |shell| return ensign.writeCompletion(Arguments, shell, writer, "glint") catch |err| switch (err) {
        error.InvalidName => unreachable, // unreachable: `glint` is a name every script carries
        error.WriteFailed => |e| e,
    };
    return ensign.writeManPage(Arguments, writer, .{ .source = "glint " ++ release.version, .manual = "User Commands", .date = release.date }) catch |err| switch (err) {
        error.UnknownCommand => unreachable, // unreachable: the page asked is the root's
        error.WriteFailed => |e| e,
    };
}

/// Help, the version, the manual page or a completion script, written: the run answered and checked nothing.
fn told(writer: *std.Io.Writer, record: *Result.Record) !u8 {
    try writer.flush();
    record.outcome = .help;
    return 0;
}

/// A line ensign refuses: its message written to `problems`, and `error.InvalidArguments`.
fn refused(err: ensign.Error, diagnostic: ensign.Diagnostic, problems: *std.Io.Writer) !u8 {
    if (err == error.OutOfMemory) return error.OutOfMemory;
    if (err == error.Canceled) return error.Canceled;
    try diagnostic.write(problems, style);
    try problems.flush();
    return error.InvalidArguments;
}

/// `options` in a test, its problems written nowhere.
fn testOptions(a: std.mem.Allocator, arguments: Arguments) !Parsed {
    var buffer: [256]u8 = undefined;
    var problems: std.Io.Writer = .fixed(&buffer);
    return options(a, std.testing.io, arguments, null, &problems);
}

test "a path is within a directory by whole parts, and within a root of the file system" {
    const sep = std.Io.Dir.path.sep_str;
    const top = if (std.Io.Dir.path.sep == '\\') "D:\\" else "/";
    const part = top ++ "src" ++ sep ++ "part";
    for ([_][]const u8{ top, top ++ "src", part }) |root| for ([_][]const u8{ part, part ++ sep ++ "b.zig" }) |path| try std.testing.expect(within(root, path));
    for ([_][]const u8{ top, top ++ "src", part ++ "s", part ++ "s" ++ sep ++ "d.zig" }) |path| try std.testing.expect(!within(part, path));
}

test "CLI invalid selections and unknown formats fail" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // A name of glint's own form is known or not before the project is read; any other waits
    // for the packages' rules.
    const own = try testOptions(arena.allocator(), .{ .only = &.{"Z008"} });
    try std.testing.expectEqualStrings("Z008", unknownRule(&own, &.{}, true).?);
    const asked = try testOptions(arena.allocator(), .{ .only = &.{"X008"} });
    try std.testing.expectEqual(@as(?[]const u8, null), unknownRule(&asked, &.{}, true));
    try std.testing.expectEqualStrings("X008", unknownRule(&asked, &.{}, false).?);
    try std.testing.expectError(error.UnknownRule, held(arena.allocator(), &asked, &.{}, null));
    try std.testing.expectError(error.InvalidValue, ensign.parse(Arguments, arena.allocator(), &.{ "--format", "other" }, .{}));
    try std.testing.expect(within("/root", "/root/src/x.zig"));
    try std.testing.expect(!within("/root", "/root-copy/x.zig"));
}

fn select(a: std.mem.Allocator, config: *Rule.Config, id: Rule.Rule, level: Rule.Config.Level) !void {
    const selections = try a.alloc(Rule.Config.Selection, config.selections.len + 1);
    @memcpy(selections[0..config.selections.len], config.selections);
    for (selections[0..config.selections.len], 0..) |selection, i| if (selection.rule == id) {
        selections[i].level = level;
        config.selections = selections[0..config.selections.len];
        return;
    };
    selections[config.selections.len] = .{ .rule = id, .level = level };
    config.selections = selections;
}

test "the rules the command line names hold in every file, over what the policy gives the file" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const declared = [_]Rule.Definition{
        .{ .id = @fromBackingInt(2000), .name = "X001", .group = .family_policy, .purpose = "p", .declared = .{ .package = "pkg", .kind = .ban, .reads = .governed, .default = true, .root = 0 } },
        .{ .id = @fromBackingInt(2001), .name = "X002", .group = .family_policy, .purpose = "q", .declared = .{ .package = "pkg", .kind = .ban, .reads = .replaces, .default = false, .root = 0 } },
    };
    const x001, const x002 = .{ declared[0].id, declared[1].id };
    // A package that configures nothing: `src` ships, `bench` does not.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "glint.json", .data = "{}" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "build.zig.zon", .data = ".{ .name = .p, .version = \"0.0.0\", .fingerprint = 0x1, .paths = .{\"src\"} }\n" });
    const config = try tmp.dir.realPathFileAlloc(std.testing.io, "glint.json", a);
    var plain = try testOptions(a, .{ .config = config });
    try plain.policy.resolve(&declared, &.{}, .{});
    const shipped = try held(a, &plain, &declared, "src/a.zig");
    try std.testing.expectEqual(.gate, shipped.level(x001));
    try std.testing.expectEqual(.report, shipped.level(.P007));
    try std.testing.expectEqual(.off, shipped.level(x002));
    try std.testing.expectEqual(.off, (try held(a, &plain, &declared, "bench/b.zig")).level(x001));
    // A file outside the package is held to what ships.
    try std.testing.expectEqual(.gate, (try held(a, &plain, &declared, null)).level(x001));
    var asked = try testOptions(a, .{ .config = config, .gate = &.{"P007"}, .report = &.{"X002"}, .disable = &.{"Z003"}, .max_function_lines = 9 });
    try asked.policy.resolve(&declared, &.{}, .{});
    const bench = try held(a, &asked, &declared, "bench/b.zig");
    try std.testing.expectEqual(.gate, bench.level(.P007));
    try std.testing.expectEqual(.report, bench.level(x002));
    try std.testing.expectEqual(.off, bench.level(.Z003));
    try std.testing.expectEqual(@as(u32, 9), bench.max_function_lines);
    // `--only` gates on what it names, and nothing else runs.
    var only = try testOptions(a, .{ .config = config, .only = &.{ "X002", "P003" } });
    try only.policy.resolve(&declared, &.{}, .{});
    const alone = try held(a, &only, &declared, "bench/b.zig");
    try std.testing.expectEqual(@as(usize, 2), alone.selections.len);
    try std.testing.expect(alone.level(x002) == .gate and alone.level(.P003) == .gate and !alone.package_defaults);
    // A vendored copy keeps what is found, and gates nothing.
    const copy = try reported(a, shipped);
    try std.testing.expectEqual(.report, copy.level(x001));
    try std.testing.expectEqual(.off, copy.level(x002));
}
