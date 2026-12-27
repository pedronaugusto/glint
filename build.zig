const std = @import("std");
const zon = @import("build.zig.zon");
const roots = @import("src/compiled/roots.zig");

/// What a project that depends on glint builds: the `glint` module, the `glint`
/// program, `addLinter` and `addLint` for a project's own linter, and `addCompiledRoots` for the
/// types a run reads.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const aegis_dependency = b.dependency("aegis", .{ .target = target, .optimize = optimize });
    const aegis = aegis_dependency.module("aegis");
    const module = b.addModule("glint", .{ .root_source_file = b.path("src/glint.zig"), .target = target, .optimize = optimize });
    module.addImport("aegis", aegis);
    module.addImport("ensign", b.dependency("ensign", .{ .target = target, .optimize = optimize }).module("ensign"));
    module.addImport("airlock", b.dependency("airlock", .{ .target = target, .optimize = optimize }).module("airlock"));
    module.addImport("sweep", b.dependency("sweep", .{ .target = target, .optimize = optimize }).module("sweep"));
    module.addImport("release", release(b));

    const executable = b.addExecutable(.{ .name = "glint", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "glint", .module = module }},
    }) });
    executable.root_module.addImport("aegis", aegis);
    b.installArtifact(executable);
}

/// glint's development: its tests, checks, linter examples and benchmarks under
/// preflight's gate. Run through bay.
pub fn dev(b: *std.Build, tools: type) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const filter = b.option([]const u8, "test-filter", "Select tests by name");
    const soundness_jobs = b.option(usize, "soundness-jobs", "The workers the soundness suite judges its cases on (default: one per CPU)") orelse 0;
    const soundness_rules = b.option([]const u8, "soundness-rules", "The rules whose soundness cases alone run, by comma (default: every rule's)");
    const package = b.dependency("glint", .{ .target = target, .optimize = optimize });
    const p = package.builder;
    const module = package.module("glint");
    const executable = package.artifact("glint");
    const aegis_dependency = p.dependency("aegis", .{ .target = target, .optimize = optimize });
    const test_step = b.step("test", "Run selected contract tests and benchmark smoke");
    const check = b.step("check", "Compile CLI and tests");
    // The soundness suite's glint is ReleaseSafe whatever `-Doptimize` says: the suite runs
    // glint over every case, which costs about 8 times the CPU in Debug, and ReleaseSafe keeps
    // every safety check.
    const soundness_optimize = b.option(std.lang.Optimize, "soundness-optimize", "The mode the soundness suite's glint is built in (default: ReleaseSafe)") orelse .safe;
    const soundness_package = b.dependency("glint", .{ .target = target, .optimize = soundness_optimize });
    const shakedown = b.dependency("shakedown", .{ .target = target, .optimize = optimize }).module("shakedown");
    // The contract tests, in a few roots that compile and run as parallel steps. The two whose
    // every test runs the whole analysis many times (the danger rules' and the pack's) run on
    // the soundness suite's glint, and are built in its mode, where `-Doptimize` is Debug:
    // Debug costs them about 10 times the time, and ReleaseSafe keeps every safety check,
    // assertion and the testing allocator's leak check. The light roots stay on `-Doptimize`'s,
    // where they compile in a fraction of the time. A mode asked of `-Doptimize` other than
    // Debug is kept, and `-Dunit-safe` chooses for the heavy two.
    const unit_safe = b.option(bool, "unit-safe", "Build the danger rules' and the pack's unit tests on the soundness suite's glint, in -Dsoundness-optimize (default: where -Doptimize is Debug), else on -Doptimize's") orelse (optimize == .debug);
    const unit_module = if (unit_safe) soundness_package.module("glint") else module;
    const unit_optimize = if (unit_safe) soundness_optimize else optimize;
    // Each test binary reads aegis's files once, into a store frozen read-only that every
    // project it makes reads first (ci/aegis_sources.zig).
    const harness: Harness = .{
        .shared = b.option(bool, "unit-shared", "The contract tests read aegis's files once per binary, into a frozen read-only store (default: true)") orelse true,
        .proof = b.option(bool, "unit-proof", "Check the shared store's fingerprint before every project made over it, not once per binary") orelse false,
    };
    const light_imports = [_]std.Build.Module.Import{
        .{ .name = "aegis", .module = aegis_dependency.module("aegis") },
        .{ .name = "glint", .module = module },
        .{ .name = "aegis_sources", .module = aegisSources(b, p, module, aegis_dependency, target, harness) },
        .{ .name = "shakedown", .module = shakedown },
    };
    // The heavy roots' aegis is the one their glint imports, so that a value of one is a value
    // of the other; aegis's source tree they read as data is the same files whatever the mode.
    // Their shakedown is built in their mode too: shakedown imports aegis, and one built in
    // `-Doptimize`'s mode brings that mode's aegis, a second module of aegis's root file, which
    // a root that reaches shakedown (the hardened runner's quarantine) refuses (release run
    // 45273561514).
    const heavy_imports = [_]std.Build.Module.Import{
        .{ .name = "aegis", .module = unit_module.import_table.get("aegis") orelse @panic("glint's module imports aegis") },
        .{ .name = "glint", .module = unit_module },
        .{ .name = "aegis_sources", .module = aegisSources(b, p, unit_module, aegis_dependency, target, harness) },
        .{ .name = "shakedown", .module = b.dependency("shakedown", .{ .target = target, .optimize = unit_optimize }).module("shakedown") },
    };
    // The first root is light, the others heavy.
    for ([_][]const u8{ "src/tests.zig", "src/test_danger.zig", "src/test_pack.zig" }, 0..) |root, index| {
        const heavy = index > 0;
        const tests = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = p.path(root), .target = target, .optimize = if (heavy) unit_optimize else optimize, .imports = if (heavy) &heavy_imports else &light_imports }), .filters = if (filter) |f| &.{f} else &.{} });
        test_step.dependOn(&b.addRunArtifact(tests).step);
        check.dependOn(&tests.step);
    }
    // The library's own tests: glint's module with shakedown beside its imports, so the fuzz
    // properties sit next to the private parsers they drive. A test's import is never reached by
    // a build of the module, so a project that depends on glint needs no shakedown.
    const library_root = b.createModule(.{ .root_source_file = p.path("src/glint.zig"), .target = target, .optimize = optimize });
    var library_imports = module.import_table.iterator();
    while (library_imports.next()) |entry| library_root.addImport(entry.key_ptr.*, entry.value_ptr.*);
    library_root.addImport("shakedown", shakedown);
    const library_tests = b.addTest(.{ .root_module = library_root, .filters = if (filter) |f| &.{f} else &.{} });
    test_step.dependOn(&b.addRunArtifact(library_tests).step);
    // The soundness suite: every case under test/soundness/ on the glint just built, std from
    // this Zig and aegis as glint pins it, each case compiled by this Zig first.
    const soundness = b.addExecutable(.{ .name = "glint-soundness", .root_module = b.createModule(.{
        .root_source_file = p.path("test/soundness/run.zig"),
        .target = target,
        .optimize = soundness_optimize,
        .imports = &.{.{ .name = "glint", .module = soundness_package.module("glint") }},
    }) });
    // `test` runs a smoke of the runner's own code (a few cases spread over the rules, end to end
    // on its workers: paths, spawning, the pool) on every host; `soundness` judges every case,
    // the nightly tier's job on Linux in fixed shards (ci/workflow.json). Every case compiles to
    // an x86_64-linux object whatever the host, so the verdicts are the same on any of them.
    // Rules named (`-Dsoundness-rules`) run whole in either.
    // Each run reads its share of the cases from `PREFLIGHT_SHARD` when it runs, never from the
    // build's configuration, which Zig 0.17 caches with what it read then (preflight's
    // record.zig). Neither step is cached: it captures no output and writes no output file, so
    // Zig runs it every time (Maker/Step/Run.zig, `.infer_from_args`).
    for ([_]bool{ true, false }) |smoke| {
        const soundness_run = b.addRunArtifact(soundness);
        soundness_run.addDirectoryArg2(p.path("test/soundness"), .{});
        soundness_run.addFileArg2(.zig_exe, .{});
        soundness_run.addDirectoryArg2(.zig_lib, .{});
        soundness_run.addFileArg2(aegis_dependency.path("src/root.zig"), .{});
        soundness_run.addArg(b.fmt("{d}", .{soundness_jobs}));
        if (soundness_rules) |list| soundness_run.addArg(list);
        if (smoke) {
            soundness_run.addArg("--smoke");
            test_step.dependOn(&soundness_run.step);
        } else b.step("soundness", "Judge every soundness case (the nightly tier's job; `test` runs a smoke of it)").dependOn(&soundness_run.step);
    }
    const soundness_tests = b.addTest(.{ .root_module = soundness.root_module });
    test_step.dependOn(&b.addRunArtifact(soundness_tests).step);
    check.dependOn(&soundness_tests.step);
    const project_linter = b.addExecutable(.{ .name = "glint-project-example", .root_module = b.createModule(.{
        .root_source_file = p.path("examples/project.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "glint", .module = module }},
    }) });
    const project_check = b.step("check-project", "Compile a standalone linter with project-owned rules");
    project_check.dependOn(&project_linter.step);
    const project_smoke = addLint(b, project_linter, .{ .sources = &.{p.path("examples/report.zig")}, .directories = &.{p.path("examples")}, .args = &.{ "--only", "LOCAL_EXPORT", "--report", "LOCAL_EXPORT" } });
    // glint's rules read values, writes, calls and types only through the shared queries: the
    // rule side of glint's sources (`ruleSources`, read from the tree), with std, aegis and the
    // shared queries' files resolved and not checked.
    // Its tests compile each fixture as glint's own checks are compiled (x86_64-linux, Zig's
    // own backend) and judge it with that DWARF: the toolchain they compile with.
    const reader_tools = b.addOptions();
    reader_tools.addOption([]const u8, "zig", b.graph.zig_exe);
    const rule_readers = b.addExecutable(.{ .name = "glint-rule-readers", .root_module = b.createModule(.{
        .root_source_file = p.path("ci/rule_readers.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "glint", .module = module }, .{ .name = "tools", .module = reader_tools.createModule() } },
    }) });
    // The types those checks read are the compiler's: glint compiled for x86_64-linux by Zig's
    // own backend, every public declaration analyzed (`ci/glint_reach.zig`), its DWARF handed to
    // each run as `--compiled`.
    const linux = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .linux });
    const glint_object = compiledObject(b, .{ .name = "glint-reach", .module = b.createModule(.{
        .root_source_file = p.path("ci/glint_reach.zig"),
        .target = linux,
        .optimize = .debug,
        .imports = &.{.{ .name = "glint", .module = b.dependency("glint", .{ .target = linux, .optimize = .debug }).module("glint") }},
    }), .tests = false });
    const rule_files = ruleSources(b, p) catch |err| std.debug.panic("glint's src/ could not be listed for RULE_READERS: {t}", .{err});
    const rule_lint = addLint(b, rule_readers, .{ .sources = rule_files, .directories = &.{p.path("src")}, .args = &.{ "--only", "RULE_READERS", "--report", "RULE_READERS" } });
    rule_lint.addArg("--compiled");
    rule_lint.addFileArg(glint_object.getEmittedBin());
    mapOwnModules(p, rule_lint, aegis_dependency, target, optimize);
    // NAME_TABLES over every source of glint's own, the shared queries' files included: a table
    // of declarations by their text is the class wherever it is made. VALUE_SWITCHES in the same
    // run: a resolved value's choice is read part by part wherever glint switches on one.
    const table_lint = addLint(b, rule_readers, .{ .sources = ownSources(b, p) catch |err| std.debug.panic("glint's src/ could not be listed for NAME_TABLES: {t}", .{err}), .directories = &.{p.path("src")}, .args = &.{ "--only", "NAME_TABLES", "--report", "NAME_TABLES", "--only", "VALUE_SWITCHES", "--report", "VALUE_SWITCHES" } });
    table_lint.addArg("--compiled");
    table_lint.addFileArg(glint_object.getEmittedBin());
    mapOwnModules(p, table_lint, aegis_dependency, target, optimize);
    const rule_readers_step = b.step("check-rule-readers", "Report where a rule reads a value, a write, a call or a type around the shared queries, where glint keys a table by text, and where it switches on a resolved value without reading its choice part by part: each report whole under zig-out/rule-readers/, their totals per rule, class and file printed");
    // Each report whole in a file, never read off the build runner's output, which it cuts.
    const reports = [_]struct { std.Build.LazyPath, []const u8 }{ .{ rule_lint.captureStdOut(.{}), "rule-readers.json" }, .{ table_lint.captureStdOut(.{}), "name-tables.json" } };
    // Built for the host, but for x86_64 Linux where the lint reads the types, so it is linted on every machine.
    const host = tools.preflight.toolTarget(b);
    const totals = b.addRunArtifact(b.addExecutable(.{ .name = "glint-rule-readers-totals", .root_module = b.createModule(.{
        .root_source_file = p.path("ci/rule_readers_totals.zig"),
        .target = host,
        .imports = &.{.{ .name = "aegis", .module = p.dependency("aegis", .{ .target = host, .optimize = .fast }).module("aegis") }},
    }) }));
    for (reports) |report| {
        rule_readers_step.dependOn(&b.addInstallFile(report[0], b.fmt("rule-readers/{s}", .{report[1]})).step);
        totals.addFileArg(report[0]);
    }
    rule_readers_step.dependOn(&totals.step);
    // Its tests run the build's own compiler (`tools.zig`) on Zig's lib sources; a machine
    // without them skips them, saying which it lacks.
    const rule_readers_tests = b.addTest(.{ .root_module = rule_readers.root_module, .filters = if (filter) |f| &.{f} else &.{} });
    test_step.dependOn(&b.addRunArtifact(rule_readers_tests).step);
    check.dependOn(&rule_readers.step);
    const helper_check = b.step("check-helper", "Verify the public helper's exact source and directory inputs");
    helper_check.dependOn(&project_smoke.step);
    // `addCompiledRoots`, over a test root and a plain one, both of the target glint reads.
    const plain = b.createModule(.{ .root_source_file = p.path("examples/plain.zig"), .target = linux, .optimize = .debug });
    // The roots it added, not the step they join: preflight's own are in it too, which compile
    // only in a build configured for a target glint reads.
    for (addCompiledRoots(b, &.{ .{ .name = "plain-tests", .module = plain }, .{ .name = "plain", .module = plain, .tests = false } }).dependencies.items) |added| helper_check.dependOn(added);
    // The same root for the other systems a package has code for, as ELF: glint reads the three
    // systems' objects in one run.
    const systems = b.addRunArtifact(executable);
    systems.addArgs(&.{ "--only", "P007" });
    for ([_]std.Target.Os.Tag{ .linux, .windows, .macos }) |os| {
        const built: CompiledRoot = .{ .name = b.fmt("plain-{t}", .{os}), .module = b.createModule(.{
            .root_source_file = p.path("examples/plain.zig"),
            .target = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = os, .ofmt = .elf }),
            .optimize = .debug,
        }) };
        // C beside the Zig, whose object no system but Linux makes an ELF.
        built.module.addCSourceFile(.{ .file = b.addWriteFiles().add("beside.c", "int glint_beside(void) { return 0; }\n") });
        if (unreadable(b, built)) |why| helper_check.dependOn(&b.addFail(b.fmt("{s} {s}", .{ built.name, why })).step);
        systems.addArg("--compiled");
        systems.addPrefixedFileArg(b.fmt("{t}=", .{os}), compiledObject(b, built).getEmittedBin());
        // An `extern` of a library that is nowhere, in a module that does not say it links it: its
        // importer does, with a framework that is nowhere either.
        const links = b.addWriteFiles();
        const caller = b.createModule(.{ .root_source_file = links.add("caller.zig", "export fn caller() void {\n    @import(\"callee\").call();\n}\n"), .target = built.module.resolved_target, .optimize = .debug });
        caller.addImport("callee", b.createModule(.{ .root_source_file = links.add("callee.zig", "extern \"nowhere\" fn absent() callconv(.c) void;\npub fn call() void {\n    absent();\n}\n") }));
        caller.linkSystemLibrary("nowhere", .{});
        caller.linkFramework("Nowhere", .{});
        helper_check.dependOn(&compiledObject(b, .{ .name = b.fmt("caller-{t}", .{os}), .module = caller, .tests = false }).step);
    }
    systems.addFileArg(p.path("examples/plain.zig"));
    helper_check.dependOn(&systems.step);
    helper_check.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = p.path("examples/plain.zig"), .target = tools.preflight.toolTarget(b) }) })).step);
    // The project linter on each test platform, over a file its rule passes, which imports
    // nothing a run would have to map.
    const portable_smoke = b.addRunArtifact(project_linter);
    portable_smoke.addArgs(&.{ "--only", "LOCAL_EXPORT", "examples/plain.zig" });
    portable_smoke.addFileInput(p.path("examples/plain.zig"));
    test_step.dependOn(&portable_smoke.step);
    // glint's output on a file opened for append, and on one it shares with writes around it:
    // each run lands at the file's offset, after what is there.
    const streams_programs = b.addOptions();
    streams_programs.addOptionPath("glint", executable.getEmittedBin());
    const streams = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = p.path("ci/process_streams.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "programs", .module = streams_programs.createModule() }, .{ .name = "aegis", .module = aegis_dependency.module("aegis") } },
    }), .filters = if (filter) |f| &.{f} else &.{} });
    const streams_run = b.addRunArtifact(streams);
    test_step.dependOn(&streams_run.step);
    check.dependOn(&streams.step);
    b.step("check-process-streams", "Run glint with its stdout on a file opened for append and on one shared in order").dependOn(&streams_run.step);
    check.dependOn(&executable.step);
    check.dependOn(&project_linter.step);
    tools.preflight.addConsumerCheck(b, p, .{ .package = "glint", .program = p.path("ci/consumer.zig"), .modules = &.{"glint"} });
    tools.preflight.addCi(b, p, .{
        .tests = test_step,
        .bench = .{
            .programs = &.{ .{ .name = "glint-scan", .source = "bench/scan.zig" }, .{ .name = "glint-aegis", .source = "bench/aegis.zig" } },
            .imports = &tools.preflight.Bench.Imports{
                .make = struct {
                    // preflight's hook hands itself back; glint's imports need no state of their own.
                    fn make(_: *const tools.preflight.Bench.Imports, owner: *std.Build, wanted: std.Build.ResolvedTarget, mode: std.lang.Optimize) []const std.Build.Module.Import {
                        return benchImports(owner, wanted, mode);
                    }
                }.make,
            },
            .target = target,
            .optimize = optimize,
        },
    });
}

/// glint's version, as its manifest names it, the day it was released, and what docs/design.md says
/// of each rule, for what glint says of itself (SARIF's `tool.driver.version`, the manual page's
/// footer, `--explain`): made once, in `b`, the build of the package whose module imports it.
/// The options carry the package's hash too, so two glint packages of one version in one
/// compilation (a consumer's two pins, each its own commit) make options files of different
/// contents: identical ones would be one cached file in two modules, which Zig refuses.
fn release(b: *std.Build) *std.Build.Module {
    const options = b.addOptions();
    options.addOption([]const u8, "version", zon.version);
    options.addOption([]const u8, "date", released(zon.version));
    options.addOption([]const u8, "rules", ruleTable());
    options.addOption([]const u8, "package", b.pkg_hash);
    return options.createModule();
}

/// The rows of docs/design.md's table of glint's own rules, a line each (src/RuleTexts.zig reads them).
fn ruleTable() []const u8 {
    const heading = "\n| ID | Kind | Claim and construct list |\n|---|---|---|\n";
    const design = @embedFile("docs/design.md");
    const at = std.mem.find(u8, design, heading) orelse @panic("docs/design.md has no table of glint's own rules");
    const rows = design[at + heading.len ..];
    return rows[0 .. std.mem.find(u8, rows, "\n\n") orelse rows.len];
}

/// The day `version` was released, as its CHANGELOG heading gives it (`## [0.10.1] - 2026-12-21`);
/// empty for a version not yet released. The manual page carries it.
fn released(comptime version: []const u8) []const u8 {
    const heading = "\n## [" ++ version ++ "] - ";
    const changelog = @embedFile("CHANGELOG.md");
    const at = std.mem.find(u8, changelog, heading) orelse return "";
    const rest = changelog[at + heading.len ..];
    return std.mem.trimEnd(u8, rest[0 .. std.mem.findScalar(u8, rest, '\n') orelse rest.len], "\r");
}

/// `b` is the development build.
fn benchImports(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize) []const std.Build.Module.Import {
    // The package's own `glint` module, its one `release` among it, never a copy beside it.
    const package = b.dependency("glint", .{ .target = target, .optimize = optimize });
    const p = package.builder;
    const module = package.module("glint");
    const aegis_dependency = p.dependency("aegis", .{ .target = target, .optimize = optimize });
    return b.allocator.dupe(std.Build.Module.Import, &.{ .{ .name = "glint", .module = module }, .{ .name = "aegis_sources", .module = aegisSources(b, p, module, aegis_dependency, target, .{}) } }) catch @panic("OOM");
}

/// How `ci/aegis_sources.zig` makes its projects: `shared`, over one store per binary that holds
/// aegis's files, frozen read-only; `proof`, checking that store before every project. The
/// benchmark reads every file each time, as a program's run does.
const Harness = struct { shared: bool = false, proof: bool = false };

/// The pinned aegis revision's whole `src/` tree, embedded as sources to analyze: a generated
/// `aegis_tree` module lists each file by its path in aegis's package, read from the tree, so a
/// file aegis adds is embedded too and `ci/aegis_sources.zig` derives each import from it.
fn aegisSources(b: *std.Build, p: *std.Build, glint: *std.Build.Module, aegis_dependency: *std.Build.Dependency, target: std.Build.ResolvedTarget, harness: Harness) *std.Build.Module {
    const sources = b.createModule(.{ .root_source_file = p.path("ci/aegis_sources.zig"), .target = target });
    sources.addImport("glint", glint);
    const paths = treeSources(b, aegis_dependency.builder) catch |err| std.debug.panic("aegis src/: {t}", .{err});
    var listing: std.Io.Writer.Allocating = .init(b.allocator);
    const out = &listing.writer;
    out.writeAll("//! Generated by glint's build.zig (aegisSources): aegis's src/ tree, by path.\n") catch @panic("OOM");
    out.writeAll("pub const files = [_]struct { name: []const u8, bytes: [:0]const u8 }{\n") catch @panic("OOM");
    // Each name written through Zig's string escaping, so no path a host spells reaches the
    // generated source unescaped.
    for (paths) |path| out.print("    .{{ .name = \"{f}\", .bytes = @embedFile(\"{f}\") }},\n", .{ std.zig.fmtString(b.fmt("src/{s}", .{path})), std.zig.fmtString(b.fmt("aegis/{s}", .{path})) }) catch @panic("OOM");
    out.writeAll("};\n") catch @panic("OOM");
    out.print("pub const shared = {};\npub const proof = {};\n", .{ harness.shared, harness.proof }) catch @panic("OOM");
    const tree = b.createModule(.{ .root_source_file = b.addWriteFiles().add("aegis_tree.zig", listing.written()), .target = target });
    for (paths) |path| tree.addAnonymousImport(b.fmt("aegis/{s}", .{path}), .{ .root_source_file = aegis_dependency.path(b.fmt("src/{s}", .{path})), .target = target });
    sources.addImport("aegis_tree", tree);
    return sources;
}

/// Declares the directory `path` of `package` to Zig's configuration cache, by its path from the
/// working directory: Zig 0.17 looks for `package.path(path)` of a fetched package below the build
/// file's own directory, which bay keeps in the cache, and fails as `FileSystemFailure`.
fn watch(b: *std.Build, package: *std.Build, path: []const u8) void {
    const directory = package.root.join(b.allocator, path) catch @panic("OOM");
    b.dependOnDirectoryContents(b.graph.cwdRelativePath(directory.toString(b.allocator) catch @panic("OOM")));
}

/// Every Zig source under a package's `src/`, by its path there with `/` between components
/// on every host (a Windows walk spells them with `\`), in order. Each directory read is declared to
/// Zig's configuration cache, so a file added or removed configures the build again.
fn treeSources(b: *std.Build, package: *std.Build) ![]const []const u8 {
    const io = b.graph.io;
    watch(b, package, "src");
    var dir = try package.root.openDir(io, "src", .{ .iterate = true });
    defer dir.close(io);
    var walker = try dir.walk(b.allocator);
    defer walker.deinit();
    var paths: std.ArrayList([]const u8) = .empty;
    while (try walker.next(io)) |entry| {
        if (entry.kind == .directory) watch(b, package, b.fmt("src/{s}", .{entry.path}));
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.path, ".zig")) continue;
        const path = try b.allocator.dupe(u8, entry.path);
        std.mem.replaceScalar(u8, path, std.Io.Dir.path.sep, '/');
        try paths.append(b.allocator, path);
    }
    std.mem.sort([]const u8, paths.items, {}, struct {
        fn less(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.order(u8, x, y) == .lt;
        }
    }.less);
    return paths.items;
}

/// Builds a project's linter with statically compiled Zig rules and the standalone CLI.
/// Every Zig source of glint's own under `src/`, test files aside, in order: read from the tree,
/// so a file added later is read too.
fn ownSources(b: *std.Build, p: *std.Build) ![]const std.Build.LazyPath {
    var found: std.ArrayList(std.Build.LazyPath) = .empty;
    for (try ownSourcePaths(b, p)) |path| try found.append(b.allocator, p.path(path));
    return found.items;
}
/// The named modules glint's own sources import, for a lint of them: aegis, glint itself (main and the
/// build gate import it), airlock, ensign, sweep, the xenoglyph the last two import and
/// airlock's seam. An import no mapping names is a run error.
fn mapOwnModules(p: *std.Build, run: *std.Build.Step.Run, aegis_dependency: *std.Build.Dependency, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize) void {
    const ensign_dependency = p.dependency("ensign", .{ .target = target, .optimize = optimize });
    const xenoglyph_dependency = ensign_dependency.builder.dependency("xenoglyph", .{ .target = target, .optimize = optimize });
    for ([_]struct { []const u8, std.Build.LazyPath }{
        .{ "aegis=", aegis_dependency.path("src/root.zig") },
        .{ "glint=", p.path("src/glint.zig") },
        .{ "ensign=", ensign_dependency.path("src/ensign.zig") },
        .{ "airlock=", p.dependency("airlock", .{ .target = target, .optimize = optimize }).path("src/airlock.zig") },
        .{ "seam=", p.dependency("airlock", .{ .target = target, .optimize = optimize }).path("src/seam.zig") },
        .{ "sweep=", p.dependency("sweep", .{ .target = target, .optimize = optimize }).path("src/sweep.zig") },
        .{ "xenoglyph=", xenoglyph_dependency.path("src/xenoglyph.zig") },
        // The package's version options, the one its `glint` module imports.
        .{ "release=", (p.modules.get("glint").?.import_table.get("release") orelse @panic("glint's module imports release")).root_source_file.? },
    }) |mapping| {
        run.addArg("--module");
        run.addPrefixedFileArg(mapping[0], mapping[1]);
    }
}
/// The paths of `ownSources`, from the package root (`src/Typed.zig`).
fn ownSourcePaths(b: *std.Build, p: *std.Build) ![]const []const u8 {
    const io = b.graph.io;
    watch(b, p, "src");
    var dir = try p.root.openDir(io, "src", .{ .iterate = true });
    defer dir.close(io);
    var walker = try dir.walk(b.allocator);
    defer walker.deinit();
    var paths: std.ArrayList([]const u8) = .empty;
    while (try walker.next(io)) |entry| {
        if (entry.kind == .directory) watch(b, p, b.fmt("src/{s}", .{entry.path}));
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.path, ".zig") or std.mem.endsWith(u8, entry.path, "_test.zig")) continue;
        // The test root and the test helpers import the test build's own modules (aegis_sources,
        // made from a generated tree), which no lint can map.
        if (std.mem.eql(u8, entry.path, "tests.zig") or std.mem.startsWith(u8, std.Io.Dir.path.basename(entry.path), "test_")) continue;
        try paths.append(b.allocator, b.fmt("src/{s}", .{entry.path}));
    }
    std.mem.sort([]const u8, paths.items, {}, struct {
        fn less(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.order(u8, x, y) == .lt;
        }
    }.less);
    return paths.items;
}
/// The rule side of glint's sources, for the rule readers' guard: every one of `ownSources` but the
/// test roots, the files of the layers that hold no rules and the shared queries (ci/layer_files.zig),
/// so a file added later is read unless it is placed in one of those.
fn ruleSources(b: *std.Build, p: *std.Build) ![]const std.Build.LazyPath {
    const layer_files = @import("ci/layer_files.zig");
    var found: std.ArrayList(std.Build.LazyPath) = .empty;
    each: for (try ownSourcePaths(b, p)) |path| {
        if (std.mem.startsWith(u8, std.Io.Dir.path.basename(path), "test_")) continue;
        for (layer_files.shared_queries) |query| if (std.mem.eql(u8, path, query)) continue :each;
        for (layer_files.layers) |layer| {
            if (std.mem.eql(u8, layer.name, layer_files.rules_layer)) continue;
            for (layer.patterns) |pattern| if (layerHolds(pattern, path)) continue :each;
        }
        try found.append(b.allocator, p.path(path));
    }
    return found.items;
}
/// Whether a layer's pattern names `path`: the file itself, or a directory's files (`src/compiled/zig-0.17/**`).
fn layerHolds(pattern: []const u8, path: []const u8) bool {
    if (std.mem.endsWith(u8, pattern, "/**")) return std.mem.startsWith(u8, path, pattern[0 .. pattern.len - 2]);
    return std.mem.eql(u8, pattern, path);
}

pub fn addLinter(b: *std.Build, dependency: *std.Build.Dependency, options: LinterOptions) *std.Build.Step.Compile {
    return b.addExecutable(.{ .name = options.name, .root_module = b.createModule(.{
        .root_source_file = options.source,
        .target = options.target,
        .optimize = options.optimize,
        .imports = &.{.{ .name = "glint", .module = dependency.module("glint") }},
    }) });
}
/// One root `addCompiledRoots` compiles.
pub const CompiledRoot = struct {
    /// What its file is named by, after its number.
    name: []const u8,
    /// Made for x86_64, on any system, as an ELF, with its debug information.
    module: *std.Build.Module,
    /// Whether its `test` blocks are compiled, as a test's root is; else the module as an object.
    tests: bool = true,
    /// The test's own, where it has them.
    filters: []const []const u8 = &.{},
    test_runner: ?std.Build.Step.Compile.TestRunner = null,
};
/// Declares the step `compiled-roots`, or adds to it: each root compiled as an object by Zig's own
/// backend, whose DWARF glint reads types from (`--compiled`), never linked or run, and installed as
/// `compiled-roots/<n>-<name>.o`. Run it with `-Dtarget=x86_64-linux`, and once more for each other
/// system the package has code for, into a prefix of its own (`-Dtarget=x86_64-windows -Dofmt=elf
/// --prefix DIR`): only a system's own compilation types its code, and glint reads them together.
/// Configured for another machine or object format, or stripped, a root fails the step by its name,
/// and no other step.
pub fn addCompiledRoots(b: *std.Build, given: []const CompiledRoot) *std.Build.Step {
    // One step for every caller: a package's own roots and those a tool of its build adds.
    const step = if (b.top_level_steps.get(roots.step_name)) |top| &top.step else b.step(roots.step_name, "Compile the roots glint reads types from (run with -Dtarget=x86_64-linux, or another system's and -Dofmt=elf)");
    for (given) |root| {
        const n = step.dependencies.items.len;
        if (unreadable(b, root)) |why| {
            step.dependOn(&b.addFail(b.fmt("{s}: the root {s} {s}", .{ roots.step_name, root.name, why })).step);
            continue;
        }
        const object = compiledObject(b, root);
        step.dependOn(&b.addInstallFileWithDir(object.getEmittedBin(), .{ .custom = roots.directory }, b.fmt("{d}-{s}.o", .{ n, fileName(b, root.name) })).step);
    }
    return step;
}
/// Why glint could read nothing of `root`'s object; null where it can.
fn unreadable(b: *std.Build, root: CompiledRoot) ?[]const u8 {
    const resolved = root.module.resolved_target orelse return "names no target: give its module one, x86_64-linux in this step";
    const target = resolved.result;
    if (target.cpu.arch != .x86_64) return b.fmt("is built for {t}-{t}: configure with -Dtarget=x86_64-linux", .{ target.cpu.arch, target.os.tag });
    if (target.ofmt != .elf) return b.fmt("is built for x86_64-{t} as {t}: add -Dofmt=elf, the one format glint reads", .{ target.os.tag, target.ofmt });
    if (root.module.strip orelse false) return "is stripped: its debug information is what glint reads";
    return null;
}
/// `root` as the object glint reads: Zig's own backend, unlinked, and Zig's code alone.
fn compiledObject(b: *std.Build, root: CompiledRoot) *std.Build.Step.Compile {
    var copies: std.AutoHashMapUnmanaged(*std.Build.Module, *std.Build.Module) = .empty;
    return .create(b, .{
        .name = fileName(b, root.name),
        .root_module = zigAlone(b, root.module, &copies),
        .kind = if (root.tests) .test_obj else .obj,
        .filters = b.graph.dupeStrings(root.filters),
        .test_runner = root.test_runner,
        .use_llvm = false,
        .use_lld = false,
    });
}
/// A copy of `module`, and of each it imports at any depth, once (`copies`), with nothing to link
/// or include: a root holds a module's Zig alone. No Zig is chosen by what a module links (but
/// libc, which `link_libc` still says), and what Zig makes of C, or of a library for Windows, is
/// of the system's own object format, which an ELF root cannot take. Position independent, as Zig
/// refuses an `extern "name"` whose library no one names in code that is not.
fn zigAlone(b: *std.Build, module: *std.Build.Module, copies: *std.AutoHashMapUnmanaged(*std.Build.Module, *std.Build.Module)) *std.Build.Module {
    if (copies.get(module)) |known| return known;
    const copy = b.allocator.create(std.Build.Module) catch @panic("OOM");
    copy.init(module.owner, .{ .existing = module });
    copy.cached_graph = .{ .modules = &.{}, .names = &.{} };
    // Before its imports: a cycle of imports comes back to it.
    copies.put(b.allocator, module, copy) catch @panic("OOM");
    copy.link_objects = .empty;
    copy.frameworks = .empty;
    copy.include_dirs = .empty;
    copy.lib_paths = .empty;
    copy.rpaths = .empty;
    copy.pic = true;
    var table: std.array_hash_map.String(*std.Build.Module) = .empty;
    for (module.import_table.keys(), module.import_table.values()) |name, imported| table.put(b.allocator, name, zigAlone(b, imported, copies)) catch @panic("OOM");
    copy.import_table = table;
    return copy;
}
/// `name` with no path separator, which a compile step's name and a file's cannot hold.
fn fileName(b: *std.Build, name: []const u8) []const u8 {
    const flat = b.allocator.dupe(u8, name) catch @panic("OOM");
    std.mem.replaceScalar(u8, flat, '/', '-');
    std.mem.replaceScalar(u8, flat, '\\', '-');
    return flat;
}
pub const LinterOptions = struct { name: []const u8 = "project-lint", source: std.Build.LazyPath, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize = .debug };
/// Declares exact source/config and caller-selected directory-content inputs.
/// The directory inputs only invalidate the build; they never select files for glint.
pub fn addLint(b: *std.Build, executable: *std.Build.Step.Compile, options: LintOptions) *std.Build.Step.Run {
    const module = executable.root_module.import_table.get("glint") orelse @panic("linter must import glint");
    const gate = b.addExecutable(.{ .name = "glint-build-gate", .root_module = b.createModule(.{
        .root_source_file = module.root_source_file.?.dirname().path(b, "BuildGate.zig"),
        .target = b.graph.host,
        .optimize = .fast,
        .imports = &.{
            .{ .name = "glint", .module = module },
            .{ .name = "ensign", .module = module.import_table.get("ensign") orelse @panic("glint must import ensign") },
            .{ .name = "aegis", .module = module.import_table.get("aegis") orelse @panic("glint must import aegis") },
        },
    }) });
    const run = b.addRunArtifact(gate);
    run.addArtifactArg2(executable, .{});
    run.addDirectoryArg2(b.tmpPath(), .{});
    if (options.config) |config| {
        run.addArg("--config");
        run.addFileArg(config);
    }
    for (options.sources) |source| run.addFileArg(source);
    for (options.directories) |directory| {
        run.addArg("--input-directory");
        run.addDirectoryArg2(directory, .{});
    }
    for (options.inputs) |input| run.addFileInput(input);
    // std, which every Zig file reaches: an import no run maps is a run error, never a pass.
    run.addArg("--zig-lib-path");
    run.addDirectoryArg2(.zig_lib, .{});
    run.addArgs(options.args);
    run.has_side_effects = true; // Completion receipts belong to each invocation, never a cached process outcome.
    return run;
}
pub const LintOptions = struct { sources: []const std.Build.LazyPath, config: ?std.Build.LazyPath = null, directories: []const std.Build.LazyPath = &.{}, inputs: []const std.Build.LazyPath = &.{}, args: []const []const u8 = &.{} };
