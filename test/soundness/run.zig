//! glint's soundness suite: each case in `<rule>/<row>/<case>/` run under its rule, std and
//! aegis real, every case its own program. The cases are judged on a pool of workers, each with
//! its own store that reads each file once, and their verdicts read in case order, so a run's
//! output is the same at any number of workers. A
//! `hole.zig` must flag or be refused; a `twin.zig` must be clean. Refused is a run error glint
//! writes of the case (a file it cannot parse, an import no mapping names, a budget run out), a
//! malformed suppression, or a run glint says is incomplete for nothing it wrote: never a pass. The row is a
//! `Constructs.Row`: how the case moves the value its rule judges. A case's `glint.json` is the
//! policy its rule reads (P006's disallowed declarations, A018's peer writers): its options
//! alone, since the case's rule is the one that runs. A case's `before.zig` is a file the run
//! selects ahead of the case's, as a program's other file: what the case's file reads after it
//! (a run-wide answer, the budget left) is the case. What glint says of `before.zig` itself is
//! not read. A case of a rule that reads build scripts names its files as one,
//! `hole.build.zig` and `twin.build.zig`. A case's `fixed.zig` is the file `--fix` must make of its hole, with the hole's
//! compiled facts: a hole whose fixes make anything else fails, as a missed one does.
//!
//! Each rule's directory is a column of the matrix, and its `expected.zon` the rule's own: the
//! cases glint does not pass yet (`open`, each a path under the rule's directory), the holes a
//! hygiene rule's stated scope leaves out (`outside`, each a path, which must stay clean: the
//! design table says why the rule is silent there), the cases whose site the rule counts apart, as
//! one outside its language (`counted`) or in code no compiled root holds (`not_reached`), the rows with
//! no hole or no twin yet (`no_hole`, `no_twin`), and the rows through which the rule's value
//! cannot move (`na`, each with its reason), which hold no case. Each list is exact: a case that
//! starts passing, or a cell that gains its hole or twin, fails the run until the list says so,
//! as a new failure does.
//!
//! Every case is a program Zig compiles: the Zig that runs the suite compiles each selected
//! case's files (`hole.zig`, `twin.zig`, `before.zig`) first, each its own module with aegis and
//! every public declaration referenced, and a case it refuses fails the run at its path, or is
//! open where its rule's `open` list names it (a refused case never passes). A case's
//! `stubs/<name>.zig` is a module named `<name>` the compiler is given and glint is not: a module
//! a program has that glint is not handed. A case's `external/<name>.zig` is a module named
//! `<name>` the compiler is given and glint is told is external (`--external <name>`): bytes a
//! build step makes, translate-c's output among them. A case's `module/module.zig` is a module named
//! `module` both are given, the files of `module/` selected: a package's published code, the case
//! a package of its own where a `build.zig.zon` stands beside it. A case's files share what is beside them (a `dep.zig` its hole and twin import), which a file
//! of one compilation may belong to one module alone, so each kind of file is a compilation of
//! its own; Zig's cache (`.zig-cache` in the run's directory, the package root) keeps what has
//! not changed.
//!
//! Each case is judged as glint reads a package whose build compiled it (`glint --compiled`):
//! its file, and its `before.zig`, compiled apart with Zig's self-hosted x86_64 backend first,
//! and their DWARF handed to glint, so a type is what the compiler gave it. A file Zig refuses
//! for x86_64 fails the run at its path. It is Linux's, or macOS's, and named so to glint, for a
//! file on its rule's `macos` list: a rule that asks which system it judges is held there too.
//!
//! A run judges its shard of the cases (`PREFLIGHT_SHARD`, `i/n`; none, all), split as preflight
//! splits a test binary's tests, by a hash of each case's name
//! (`soundness/<rule>/<row>/<case>/<file>`): a job runs the cases of its shard whatever else the
//! suite holds, in the jobs `ci/workflow.json`'s `shards` gives each host.
//!
//! With `--smoke` it judges a few cases spread over the rules end to end on its workers
//! (`smoke_stride`): the runner's own code (paths, spawning, the pool), which `test` proves on
//! every host. Every case compiles to an x86_64 object of its own system whatever the host, so the
//! whole suite proves the same on any of them: the nightly tier judges it on Linux (`soundness`).
//! Rules named run whole either way.
//!
//! Usage: soundness SUITE ZIG ZIG_LIB AEGIS_ROOT JOBS [RULES] [--smoke]: ZIG the compiler;
//! JOBS the workers (0, one per CPU); RULES the rules whose cases alone run, by comma (none,
//! every rule's).
const std = @import("std");
const builtin = @import("builtin");
const glint = @import("glint");
// preflight's runner module: the suite is compiled by the development build alone, whose
// preflight gives it to the test module it shares with the suite's tests (`soundness_tests`).
const order = @import("preflight_order");

/// A smoke judges every `smoke_stride`th case: a few of every kind of rule, compiled and judged.
const smoke_stride = 120;
const Row = glint.Constructs.Row;

/// A rule's `expected.zon`.
const Expected = struct {
    no_hole: []const Row = &.{},
    no_twin: []const Row = &.{},
    na: []const Row = &.{},
    open: []const []const u8 = &.{},
    outside: []const []const u8 = &.{},
    counted: []const []const u8 = &.{},
    not_reached: []const []const u8 = &.{},
    macos: []const []const u8 = &.{},
};

const Role = enum { hole, twin };
/// What glint says of a case: a finding of its rule, a run error, nothing; or, with compiled
/// roots, that its rule read a site in code no root compiles (`not_reached`), or one outside its
/// language, a type the compilation gives no site among them (`counted`): neither a finding nor
/// a pass, each counted apart, and only where the rule's list of the verdict's name holds the case.
const Verdict = enum { flagged, refused, clean, not_reached, counted };

/// How a case's verdict and the list that sets it apart (`held`, `Verdict.counted`'s or
/// `Verdict.not_reached`'s) differ: `unlisted`, set apart with no list saying so; `stale`, on the
/// list of a verdict it does not have.
const Apart = struct {
    unlisted: bool,
    stale: bool,

    fn of(verdict: Verdict, held: ?Verdict) Apart {
        return .{
            .unlisted = (verdict == .counted or verdict == .not_reached) and held != verdict,
            .stale = held != null and held != verdict,
        };
    }
};

/// A case's verdict, and whether glint's fixes of a hole make its `fixed.zig` (true where it
/// has none).
const Judged = struct { verdict: Verdict, fixed: bool = true };

/// A row's cases under one rule.
const Cell = struct { holes: usize = 0, twins: usize = 0 };

/// A rule's column: what its `expected.zon` says, what its cases hold, and how many fail.
const Column = struct {
    rule: []const u8,
    expected: Expected,
    cells: std.EnumArray(Row, Cell) = .initFill(.{}),
    failing: usize = 0,
    /// Its holes on the `outside` list.
    outside: usize = 0,
    /// Its cases whose sites no compiled root holds (`Verdict.not_reached`).
    not_reached: usize = 0,
    /// Its cases whose sites it counts outside its language (`Verdict.counted`).
    counted: usize = 0,
};

/// A case to judge, and what its verdict is read against.
const Job = struct {
    column: usize,
    path: []const u8,
    role: Role,
    listed: bool,
    /// On the rule's `outside` list: a hole its scope leaves out, which must stay clean.
    outside: bool,
    /// The verdict whose list, `counted` or `not_reached`, holds the case.
    apart: ?Verdict,
    /// Whether it is judged by an object compiled for macOS, not Linux.
    macos: bool,
    policy: ?[]const u8,
    before: ?[]const u8,
    /// A hole's `fixed.zig`: the file `--fix` must make of it.
    fixed: ?[]const u8 = null,
    absolute: []const u8,
};

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const gpa = judging(init.gpa);
    const io = init.io;
    const args = try init.minimal.args.toSlice(a);
    if (args.len < 6) return error.Usage;
    const suite_path, const lib, const aegis = .{ args[1], args[3], args[4] };
    const tools: Tools = .{ .zig = args[2], .lib = lib, .aegis = aegis, .cache = ".zig-cache" };
    const jobs_asked = try std.fmt.parseInt(usize, args[5], 10);
    var selected: std.ArrayList([]const u8) = .empty;
    var smoke = false;
    for (args[6..]) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) {
            smoke = true;
            continue;
        }
        if (selected.items.len != 0) return error.Usage;
        var each = std.mem.tokenizeScalar(u8, arg, ',');
        while (each.next()) |rule| try selected.append(a, rule);
    }
    var suite = try std.Io.Dir.cwd().openDir(io, suite_path, .{ .iterate = true });
    defer suite.close(io);

    var failures: std.Io.Writer.Allocating = .init(a);
    const w = &failures.writer;
    var columns: std.ArrayList(Column) = .empty;
    var jobs: std.ArrayList(Job) = .empty;

    const rules = try sortedEntries(a, io, suite, ".", .directory);
    for (selected.items) |rule| if (!contains(rules, rule)) try w.print("{s}: no such rule's cases\n", .{rule});
    for (rules) |rule| {
        if (selected.items.len != 0 and !contains(selected.items, rule)) continue;
        const column = try columns.addOne(a);
        column.* = .{ .rule = rule, .expected = try expectedOf(a, gpa, io, suite, rule) };
        var open: std.StringHashMapUnmanaged(void) = .empty;
        for (column.expected.open) |path| try open.put(a, path, {});
        var outside: std.StringHashMapUnmanaged(void) = .empty;
        for (column.expected.outside) |path| try outside.put(a, path, {});
        var apart: std.StringHashMapUnmanaged(Verdict) = .empty;
        for ([_]Verdict{ .counted, .not_reached }, [_][]const []const u8{ column.expected.counted, column.expected.not_reached }) |verdict, list| {
            for (list) |path| if (try apart.fetchPut(a, path, verdict)) |_| try w.print("{s}/{s}: twice on {s}/expected.zon's lists of cases set apart\n", .{ rule, path, rule });
        }
        var macos: std.StringHashMapUnmanaged(void) = .empty;
        for (column.expected.macos) |path| try macos.put(a, path, {});
        var rule_dir = try suite.openDir(io, rule, .{ .iterate = true });
        defer rule_dir.close(io);
        for (try sortedEntries(a, io, rule_dir, ".", .directory)) |row_name| {
            const row = std.meta.stringToEnum(Row, row_name) orelse {
                try w.print("{s}/{s}/: no row of Constructs\n", .{ rule, row_name });
                continue;
            };
            if (row == .none) try w.print("{s}/none/: a case that moves no value\n", .{rule});
            for (try sortedEntries(a, io, rule_dir, row_name, .directory)) |case| {
                // Joined with `/` on every OS: it is the key of expected.zon's open list, and
                // Windows opens a path written with `/`.
                const case_path = try std.fmt.allocPrint(a, "{s}/{s}", .{ row_name, case });
                const policy = try caseFile(a, io, rule_dir, suite_path, rule, case_path, "glint.json");
                const before = try caseFile(a, io, rule_dir, suite_path, rule, case_path, "before.zig");
                const fixed = try caseFile(a, io, rule_dir, suite_path, rule, case_path, "fixed.zig");
                var any = false;
                for ([_]Role{ .hole, .twin }) |role| {
                    const path = (try roleFile(a, io, rule_dir, case_path, role)) orelse continue;
                    any = true;
                    switch (role) {
                        .hole => column.cells.getPtr(row).holes += 1,
                        .twin => column.cells.getPtr(row).twins += 1,
                    }
                    try jobs.append(a, .{
                        .column = columns.items.len - 1,
                        .path = path,
                        .role = role,
                        .listed = open.remove(path),
                        .outside = outside.remove(path) and role == .hole,
                        .apart = if (apart.fetchRemove(path)) |entry| entry.value else null,
                        .macos = macos.remove(path),
                        .policy = policy,
                        .before = before,
                        .fixed = if (role == .hole) fixed else null,
                        .absolute = try std.Io.Dir.path.join(a, &.{ suite_path, rule, path }),
                    });
                }
                if (!any) try w.print("{s}/{s}/: no hole.zig or twin.zig\n", .{ rule, case_path });
            }
        }
        var left = open.keyIterator();
        while (left.next()) |path| try w.print("{s}/{s}: on {s}/expected.zon's open list, and no such case\n", .{ rule, path.*, rule });
        var beyond = outside.keyIterator();
        while (beyond.next()) |path| try w.print("{s}/{s}: on {s}/expected.zon's outside list, and no such hole\n", .{ rule, path.*, rule });
        var elsewhere = macos.keyIterator();
        while (elsewhere.next()) |path| try w.print("{s}/{s}: on {s}/expected.zon's macos list, and no such case\n", .{ rule, path.*, rule });
        var unheld = apart.iterator();
        while (unheld.next()) |entry| try w.print("{s}/{s}: on {s}/expected.zon's {t} list, and no such case\n", .{ rule, entry.key_ptr.*, rule, entry.value_ptr.* });
    }

    // The run's share of the cases: `PREFLIGHT_SHARD`'s (`i/n`; none, all of them), split as
    // preflight splits a test binary's tests, by a hash of each case's name, named apart from
    // every test.
    var environment = try init.minimal.environ.createMap(a);
    const shard = try order.Shard.parse(environment.get("PREFLIGHT_SHARD") orelse "");
    const all_names = try a.alloc([]const u8, jobs.items.len);
    for (jobs.items, all_names) |job, *name| name.* = try std.fmt.allocPrint(a, "soundness/{s}/{s}", .{ columns.items[job.column].rule, job.path });
    var assigned = try order.assign(a, all_names, shard);
    if (smoke and selected.items.len == 0) {
        var kept: usize = 0;
        for (assigned) |index| if (index % smoke_stride == 0) {
            assigned[kept] = index;
            kept += 1;
        };
        assigned = assigned[0..kept];
    }
    const share = try a.alloc(Job, assigned.len);
    for (assigned, share) |index, *job| job.* = jobs.items[index];

    // The case files Zig refuses, by their path.
    var refusals: std.StringHashMapUnmanaged(void) = .empty;
    try compiled(a, gpa, io, tools, suite_path, columns.items, share, &refusals, w);

    const verdicts = try a.alloc(anyerror!Judged, share.len);
    var pool: Pool = .{ .jobs = share, .columns = columns.items, .verdicts = verdicts, .lib = lib, .aegis = aegis, .tools = tools };
    const memory: ?u64 = std.process.totalSystemMemory() catch null;
    const workers = fitted(jobs_asked, std.Thread.getCpuCount() catch 1, share.len, memory, resident_eighths);
    var group: std.Io.Group = .init;
    defer group.cancel(io);
    for (0..workers) |_| try group.concurrent(io, Pool.work, .{ &pool, gpa, io });
    try group.await(io);
    const peak = peakResident();
    const ceiling = resident(held_ceiling + @as(u64, workers) * worker_ceiling, resident_eighths);
    if (peak) |held| {
        if (held > ceiling) try w.print("the suite's peak resident memory is {d} MiB at {d} workers, past its ceiling of {d} MiB: a run keeps memory it should give back\n", .{ held >> 20, workers, ceiling >> 20 });
    }
    // The cases not reached, and those counted outside, named under their counts.
    var unreached_cases: std.ArrayList([]const u8) = .empty;
    var counted_cases: std.ArrayList([]const u8) = .empty;
    for (share, verdicts) |job, result| {
        const column = &columns.items[job.column];
        // A file Zig refuses for x86_64 has no compiled facts to judge it by; it was named where
        // refused (`compiledCase`).
        const judged = result catch |err| switch (err) {
            error.CompiledRefused => {
                column.failing += 1;
                try w.print("{s}/{s}: not judged: no x86_64 compilation of it\n", .{ column.rule, job.path });
                continue;
            },
            else => |e| return e,
        };
        const verdict = judged.verdict;
        if (!judged.fixed) {
            column.failing += 1;
            try w.print("{s}/{s}: its fixes do not make fixed.zig\n", .{ column.rule, job.path });
        }
        // A case Zig refuses is no program, so it passes nothing; it was named where refused.
        const compiles = !refusals.contains(job.absolute) and !(if (job.before) |before| refusals.contains(before) else false);
        const apart: Apart = .of(verdict, job.apart);
        if (apart.unlisted) {
            column.failing += 1;
            try w.print("{s}/{s}: {t}, where a {t} must be {s}, or on {s}/expected.zon's {t} list\n", .{ column.rule, job.path, verdict, job.role, if (job.role == .hole) "flagged or refused" else "clean", column.rule, verdict });
        }
        if (apart.stale) try w.print("{s}/{s}: {t} now; take it off {s}/expected.zon's {t} list\n", .{ column.rule, job.path, verdict, column.rule, job.apart.? }); // safe: a stale case is on a list
        // A case in code no compiled root holds is not reached: the run reads nothing there, by
        // design, and says so.
        // A case whose site its rule counts outside its language: never missed, never passed.
        if (verdict == .counted) {
            column.counted += 1;
            try counted_cases.append(a, try std.fmt.allocPrint(a, "{s}/{s}", .{ column.rule, job.path }));
            continue;
        }
        if (verdict == .not_reached) {
            column.not_reached += 1;
            try unreached_cases.append(a, try std.fmt.allocPrint(a, "{s}/{s}", .{ column.rule, job.path }));
            continue;
        }
        // A hole outside its rule's scope is the one hole that must be clean: one flagged is in
        // the scope now, and the list says so no longer.
        if (job.outside) {
            column.outside += 1;
            if (compiles and verdict != .clean) try w.print("{s}/{s}: {t}, and on {s}/expected.zon's outside list: in the rule's scope now; take it off\n", .{ column.rule, job.path, verdict, column.rule });
            continue;
        }
        const passes = compiles and switch (job.role) {
            .hole => verdict != .clean,
            .twin => verdict == .clean,
        };
        if (!passes) column.failing += 1;
        if (passes and job.listed) try w.print("{s}/{s}: passes now; take it off {s}/expected.zon's open list\n", .{ column.rule, job.path, column.rule });
        if (!passes and !job.listed and compiles) try w.print("{s}/{s}: {t}, where a {t} must be {s}\n", .{ column.rule, job.path, verdict, job.role, if (job.role == .hole) "flagged or refused" else "clean" });
    }

    // The matrix: per cell its holes and twins, `.` where it has neither. Streaming, not
    // positional: a stdout that is a file the build's other output goes to (a gate's log) is
    // written on from where it stands, where a positional writer writes from offset 0, over
    // what is there, a failing step's message among it.
    var out_buffer: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(io, &out_buffer);
    const o = &out.interface;
    try o.print("{s:<13}", .{"row"});
    for (columns.items) |column| try o.print(" {s:<5}", .{column.rule});
    try o.writeByte('\n');
    var empty: usize = 0;
    for (std.enums.values(Row)) |row| {
        if (row == .none) continue;
        try o.print("{s:<13}", .{@tagName(row)});
        for (columns.items) |column| {
            const counts = column.cells.get(row);
            const expected = column.expected;
            const na = std.mem.findScalar(Row, expected.na, row) != null;
            if (!na and counts.holes + counts.twins == 0) empty += 1;
            if (na and counts.holes + counts.twins == 0) try o.print(" {s:<5}", .{"-"}) else if (counts.holes + counts.twins == 0) try o.print(" {s:<5}", .{"."}) else {
                var text: [16]u8 = undefined;
                try o.print(" {s:<5}", .{try std.fmt.bufPrint(&text, "{d}+{d}", .{ counts.holes, counts.twins })});
            }
            // Each list of missing rows is exact; a row the rule's value cannot move through
            // holds no case and misses none.
            if (na) {
                if (counts.holes + counts.twins != 0) try w.print("{s}/{t}: a case in a row {s}/expected.zon names na\n", .{ column.rule, row, column.rule });
                continue;
            }
            const declared_hole = std.mem.findScalar(Row, expected.no_hole, row) != null;
            const declared_twin = std.mem.findScalar(Row, expected.no_twin, row) != null;
            if ((counts.holes == 0) != declared_hole) try w.print("{s}/{t}: {s}\n", .{ column.rule, row, if (declared_hole) "has a hole now; take it off no_hole" else "has no hole; name it in no_hole" });
            if ((counts.twins == 0) != declared_twin) try w.print("{s}/{t}: {s}\n", .{ column.rule, row, if (declared_twin) "has a twin now; take it off no_twin" else "has no twin; name it in no_twin" });
        }
        try o.writeByte('\n');
    }
    var failing: usize = 0;
    var beyond: usize = 0;
    try o.writeAll("open:");
    for (columns.items) |column| {
        failing += column.failing;
        if (column.failing != 0) try o.print(" {s} {d}", .{ column.rule, column.failing });
    }
    try o.writeAll("\noutside:");
    for (columns.items) |column| {
        beyond += column.outside;
        if (column.outside != 0) try o.print(" {s} {d}", .{ column.rule, column.outside });
    }
    var unreached: usize = 0;
    for (columns.items) |column| unreached += column.not_reached;
    if (unreached != 0) {
        try o.writeAll("\nnot reached:");
        for (columns.items) |column| if (column.not_reached != 0) try o.print(" {s} {d}", .{ column.rule, column.not_reached });
        for (unreached_cases.items) |case| try o.print("\n  {s}", .{case});
    }
    var counted: usize = 0;
    for (columns.items) |column| counted += column.counted;
    if (counted != 0) {
        try o.writeAll("\ncounted:");
        for (columns.items) |column| if (column.counted != 0) try o.print(" {s} {d}", .{ column.rule, column.counted });
        for (counted_cases.items) |case| try o.print("\n  {s}", .{case});
    }
    try o.print("\n{d} cases, {d} open, {d} outside, {d} not reached, {d} counted, {d} cells empty; a cell is holes+twins, . none yet, - none possible\n", .{ share.len, failing, beyond, unreached, counted, empty });
    if (peak) |held| try o.print("peak resident memory {d} MiB at {d} workers, its ceiling {d} MiB\n", .{ held >> 20, workers, ceiling >> 20 });
    try o.flush();
    if (failures.written().len != 0) {
        std.debug.print("{s}", .{failures.written()});
        std.process.exit(1);
    }
}

/// The most memory one worker holds at its peak (its store, and the run of the case it judges),
/// and the most the suite holds beside its workers. A suite past them fails: a run that keeps
/// memory it should give back (each reading of a loop's scratch kept to the run's end, 11-03,
/// which took the suite past 32 GiB at one worker per CPU) fails here instead of exhausting the
/// machine that runs it. Measured on aarch64-macos, ReleaseSafe (11-03): 2970 MiB at 4 workers,
/// 11547 MiB at 16, so about 715 MiB a worker and 110 MiB beside them; the ceilings keep two
/// fifths more a worker.
/// Both are what the run holds; what is resident beside it is the build's (`resident`).
const worker_ceiling: u64 = 1024 << 20;
const held_ceiling: u64 = 512 << 20;
/// What one worker holds at its peak, its store holding std's models: about 460 MiB, near 610 at
/// its most (Zig 0.17, measured cold). The pool is fitted to it.
const worker_resident: u64 = 640 << 20;

/// What is resident for each byte the run holds, in eighths of a byte, by the build's
/// sanitizer: the byte alone without one. Under ThreadSanitizer, beside the byte its shadow
/// (four 4-byte cells for each 8 bytes: 2 bytes a byte) and its metadata (4 bytes for each 8:
/// half a byte), 3.5 times what is held. Measured 11-24 at one worker over 428 cases: 1508 MiB
/// sanitized, 485 plain.
const resident_eighths: u64 = if (builtin.sanitize_thread) 28 else 8;

/// What is resident for `held` bytes held, at `eighths` (`resident_eighths`).
fn resident(held: u64, eighths: u64) u64 {
    return held / 8 * eighths;
}

/// The allocator a run judges its cases with: the build's own (`init.gpa`), and under
/// ThreadSanitizer the C allocator, which the sanitizer's runtime provides. The build's own in a
/// safe mode is std's SafeAllocator over std's page allocator, which maps each allocation at an
/// address not mapped before (it hints past its last mapping on Linux and macOS), and the
/// sanitizer keeps the shadow of every address the run touched resident after the run unmaps
/// it: the suite's resident memory grew with all it ever allocated, where what it held stayed
/// flat (11-24, one worker: the plain build held 470 MiB over 428 cases, the sanitized one
/// grew 95 MiB a second to 12 GiB; release run 45306552339, 5594 MiB at 4 workers). The
/// sanitizer's allocator reuses its addresses and their shadow.
fn judging(own: std.mem.Allocator) std.mem.Allocator {
    return if (builtin.sanitize_thread) std.heap.c_allocator else own;
}

/// The workers a run judges its cases on: those asked, else one per CPU, never more than the
/// cases, and, unasked, no more than the machine's memory holds beside what the run keeps. A
/// machine of 2 GiB (preflight's riscv64 and FreeBSD guests) runs two, where four ran it out of
/// memory and its kernel killed the suite (release run 44562800622). Unasked on a machine whose
/// memory is not known (`memory` null: its system does not say, or the query failed), one: no
/// more than any machine holds, never none.
/// What each holds is resident at `eighths` (`resident_eighths`).
fn fitted(asked: usize, cpus: usize, cases: usize, memory: ?u64, eighths: u64) usize {
    var workers = @min(if (asked != 0) asked else cpus, @max(cases, 1));
    if (asked == 0) {
        const total = memory orelse return 1;
        const room = total -| resident(held_ceiling, eighths);
        workers = @min(workers, @max(1, std.math.cast(usize, room / resident(worker_resident, eighths)) orelse workers));
    }
    return @max(workers, 1);
}

test "the pool is fitted to the machine's memory unless the workers are asked" {
    try std.testing.expectEqual(@as(usize, 2), fitted(0, 4, 629, 2 << 30, 8));
    try std.testing.expectEqual(@as(usize, 4), fitted(0, 4, 629, 64 << 30, 8));
    try std.testing.expectEqual(@as(usize, 1), fitted(0, 4, 629, null, 8));
    try std.testing.expectEqual(@as(usize, 1), fitted(0, 64, 629, null, 8));
    try std.testing.expectEqual(@as(usize, 1), fitted(0, 4, 629, 0, 8));
    try std.testing.expectEqual(@as(usize, 3), fitted(3, 4, 629, null, 8));
    try std.testing.expectEqual(@as(usize, 1), fitted(0, 4, 629, 600 << 20, 8));
    try std.testing.expectEqual(@as(usize, 4), fitted(4, 8, 629, 2 << 30, 8));
    try std.testing.expectEqual(@as(usize, 3), fitted(0, 8, 3, 64 << 30, 8));
    // Under ThreadSanitizer each worker's 640 MiB is 2240 resident, and the 512 beside them 1792.
    try std.testing.expectEqual(@as(usize, 6), fitted(0, 16, 629, 16 << 30, 28));
    try std.testing.expectEqual(@as(usize, 4), fitted(0, 4, 629, 16 << 30, 28));
    try std.testing.expectEqual(@as(usize, 1), fitted(0, 4, 629, 2 << 30, 28));
}

/// This process's peak resident memory in bytes, null where its system does not say.
fn peakResident() ?usize {
    const usage = switch (builtin.os.tag) {
        .linux, .dragonfly, .freebsd, .netbsd, .openbsd, .illumos, .serenity, .driverkit, .ios, .maccatalyst, .macos, .tvos, .visionos, .watchos => std.posix.getrusage(std.posix.rusage.SELF),
        else => return null,
    };
    const peak: usize = @intCast(usage.maxrss);
    // Darwin's is in bytes, the others' in KiB.
    return if (builtin.os.tag.isDarwin()) peak else peak * 1024;
}

/// The Zig that compiles the cases, what it compiles them with, and the cache its compilations
/// keep (and their scratch in).
const Tools = struct { zig: []const u8, lib: []const u8, aegis: []const u8, cache: []const u8 };

/// A file of a case, as the run names it (`<rule>/<row>/<case>/<file>`) and opens it, and
/// whether its rule's `open` list names it.
const CaseFile = struct { name: []const u8, absolute: []const u8, listed: bool = false };

/// The kinds of a case's files, each compiled apart.
const kinds = [_][]const u8{ "hole.zig", "twin.zig", "before.zig" };

/// One kind's compilation, run beside the others on its own arena.
const Compilation = struct {
    kind: []const u8,
    files: std.ArrayList(CaseFile) = .empty,
    arena: std.heap.ArenaAllocator,
    result: anyerror!std.process.RunResult = error.NotRun,

    fn run(c: *Compilation, io: std.Io, tools: Tools) void {
        c.result = compile(c.arena.allocator(), io, tools, c.kind, c.files.items);
    }
};

/// Whether every selected case's files compile: a case one does not fails the run, named with
/// the compiler's first error about it.
fn compiled(a: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io, tools: Tools, suite_path: []const u8, columns: []const Column, jobs: []const Job, refusals: *std.StringHashMapUnmanaged(void), w: *std.Io.Writer) !void {
    var compilations: [kinds.len]Compilation = undefined;
    for (&compilations, kinds) |*c, kind| c.* = .{ .kind = kind, .arena = .init(gpa) };
    defer for (&compilations) |*c| c.arena.deinit();
    var befores: std.StringHashMapUnmanaged(void) = .empty;
    for (jobs) |job| {
        const rule = columns[job.column].rule;
        try compilations[@backingInt(job.role)].files.append(a, .{ .name = try std.fmt.allocPrint(a, "{s}/{s}", .{ rule, job.path }), .absolute = job.absolute, .listed = job.listed });
        const before = job.before orelse continue;
        if ((try befores.getOrPut(a, before)).found_existing) continue;
        const case = std.Io.Dir.path.dirname(job.path) orelse ".";
        try compilations[2].files.append(a, .{ .name = try std.fmt.allocPrint(a, "{s}/{s}/before.zig", .{ rule, case }), .absolute = before });
    }
    var group: std.Io.Group = .init;
    defer group.cancel(io);
    for (&compilations) |*c| if (c.files.items.len != 0) try group.concurrent(io, Compilation.run, .{ c, io, tools });
    try group.await(io);
    for (&compilations) |*c| {
        if (c.files.items.len == 0) continue;
        const result = try c.result;
        const failed = switch (result.term) {
            .exited => |code| code != 0,
            else => true,
        };
        if (failed) try refused(a, w, std.Io.Dir.path.basename(suite_path), c.kind, c.files.items, result.stderr, refusals);
    }
}

/// One compilation of `files`, every one of them `kind`: a root whose comptime blocks reference
/// each file's public declarations, each file its own module with aegis, libc linked for the
/// cases that call it. It compiles for the target the cases are written for (macOS on arm64,
/// whose libc some of them call), whatever runner the suite runs on, so every runner reads the
/// same cases the same way. Nothing is emitted; the arguments go in a response file, as they
/// are many.
fn compile(a: std.mem.Allocator, io: std.Io, tools: Tools, kind: []const u8, files: []const CaseFile) !std.process.RunResult {
    const scratch = try scratchDir(a, io, tools, std.Io.Dir.path.stem(kind));
    defer std.Io.Dir.cwd().deleteTree(io, scratch) catch {}; // The scratch is the run's own; one left behind is litter, not a verdict.
    return program(a, io, tools, scratch, std.Io.Dir.path.stem(kind), &.{ "-fno-emit-bin", "-target", "aarch64-macos", "-lc" }, files, .declarations);
}

/// `files` compiled as one program in `scratch` with `target`'s arguments (the target, what is
/// emitted): each file its own module with aegis and its case's stubs and module, under a root
/// whose comptime blocks reference each file's public declarations, and with `.members` the
/// public declarations of the containers they are, a few deep: a public type's methods are
/// compiled so, as a program calling them compiles them, where a reference to the type alone
/// compiles none of them (a compiled run reads a site only in code the compiler holds). The
/// arguments go in a response file, as they are many.
fn program(a: std.mem.Allocator, io: std.Io, tools: Tools, scratch: []const u8, name: []const u8, target: []const []const u8, files: []const CaseFile, reach: enum { declarations, members }) !std.process.RunResult {
    const cwd = std.Io.Dir.cwd();
    var root: std.Io.Writer.Allocating = .init(a);
    try root.writer.writeAll("const std = @import(\"std\");\n");
    if (reach == .members) try root.writer.writeAll(
        \\fn reach(comptime T: type, comptime depth: u8) void {
        \\    inline for (comptime std.meta.declarations(T)) |name| {
        \\        if (@TypeOf(@field(T, name)) != type) {
        \\            _ = &@field(T, name);
        \\        } else if (depth > 0) switch (@typeInfo(@field(T, name))) {
        \\            .@"struct", .@"union", .@"enum", .@"opaque" => reach(@field(T, name), depth - 1),
        \\            else => {},
        \\        };
        \\    }
        \\}
        \\
    );
    var arguments: std.ArrayList([]const u8) = .empty;
    try arguments.appendSlice(a, target);
    try arguments.appendSlice(a, &.{ "--name", try std.fmt.allocPrint(a, "soundness-{s}", .{name}), "--zig-lib-dir", tools.lib, "--cache-dir", tools.cache });
    for (files, 0..) |_, index| try arguments.appendSlice(a, &.{ "--dep", try std.fmt.allocPrint(a, "case{d}", .{index}) });
    const root_path = try std.Io.Dir.path.join(a, &.{ scratch, "cases.zig" });
    try arguments.append(a, try std.fmt.allocPrint(a, "-Mroot={s}", .{root_path}));
    var stubs: std.ArrayList([]const u8) = .empty;
    for (files, 0..) |file, index| {
        // The case's stubs: each a module of its own, named for the case's import.
        const case = std.Io.Dir.path.dirname(file.absolute) orelse ".";
        for (try stubsOf(a, io, case)) |stub| {
            try arguments.appendSlice(a, &.{ "--dep", try std.fmt.allocPrint(a, "{s}=stub{d}", .{ std.Io.Dir.path.stem(stub), stubs.items.len }) });
            try stubs.append(a, stub);
        }
        // Each file's references in a comptime block of its own, with the quota a file of many
        // declarations takes.
        switch (reach) {
            .declarations => try root.writer.print("comptime {{\n    @setEvalBranchQuota(100_000);\n    for (std.meta.declarations(@import(\"case{d}\"))) |name| _ = &@field(@import(\"case{d}\"), name);\n}}\n", .{ index, index }),
            .members => try root.writer.print("comptime {{\n    @setEvalBranchQuota(1_000_000);\n    reach(@import(\"case{d}\"), 3);\n}}\n", .{index}),
        }
        try arguments.appendSlice(a, &.{ "--dep", "aegis", try std.fmt.allocPrint(a, "-Mcase{d}={s}", .{ index, file.absolute }) });
    }
    for (stubs.items, 0..) |stub, index| try arguments.appendSlice(a, &.{ "--dep", "aegis", try std.fmt.allocPrint(a, "-Mstub{d}={s}", .{ index, stub }) });
    try arguments.append(a, try std.fmt.allocPrint(a, "-Maegis={s}", .{tools.aegis}));
    try cwd.writeFile(io, .{ .sub_path = root_path, .data = root.written() });
    var response: std.Io.Writer.Allocating = .init(a);
    for (arguments.items, 0..) |argument, index| {
        if (index != 0) try response.writer.writeByte(' ');
        try response.writer.writeByte('"');
        for (argument) |byte| {
            if (byte == '\\' or byte == '"') try response.writer.writeByte('\\');
            try response.writer.writeByte(byte);
        }
        try response.writer.writeByte('"');
    }
    const response_path = try std.Io.Dir.path.join(a, &.{ scratch, "args" });
    try cwd.writeFile(io, .{ .sub_path = response_path, .data = response.written() });
    return std.process.run(a, io, .{
        .argv = &.{ tools.zig, "build-obj", try std.fmt.allocPrint(a, "@{s}", .{response_path}) },
        .stdout_limit = .limited(64 * 1024 * 1024),
        .stderr_limit = .limited(64 * 1024 * 1024),
    });
}

/// The `.zig` files of `case`'s `stubs` and `external` directories, sorted, and its module's root;
/// none where it has none.
fn stubsOf(a: std.mem.Allocator, io: std.Io, case: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    try out.appendSlice(a, try zigFiles(a, io, try std.Io.Dir.path.join(a, &.{ case, "stubs" })));
    try out.appendSlice(a, try zigFiles(a, io, try std.Io.Dir.path.join(a, &.{ case, "external" })));
    for (try moduleFiles(a, io, case)) |file| if (std.mem.eql(u8, std.Io.Dir.path.basename(file), "module.zig")) try out.append(a, file);
    return out.items;
}

/// The files of a case's own module, `module/`: none where it has none.
fn moduleFiles(a: std.mem.Allocator, io: std.Io, case: []const u8) ![]const []const u8 {
    return zigFiles(a, io, try std.Io.Dir.path.join(a, &.{ case, "module" }));
}

/// The `.zig` files directly in `path`, sorted: none where there is no such directory.
fn zigFiles(a: std.mem.Allocator, io: std.Io, path: []const u8) ![]const []const u8 {
    var dir = std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return &.{},
        else => return err,
    };
    defer dir.close(io);
    var out: std.ArrayList([]const u8) = .empty;
    var each = dir.iterate();
    while (try each.next(io)) |entry| {
        if (entry.kind == .file and std.mem.endsWith(u8, entry.name, ".zig")) try out.append(a, try std.Io.Dir.path.join(a, &.{ path, entry.name }));
    }
    std.mem.sort([]const u8, out.items, {}, lessThan);
    return out.items;
}

/// The cases a failed compilation refused, into `refusals`: each error's case is the first case
/// file its lines name (its own place, or where an error in std or aegis is called from), named
/// once with its first error unless its rule's `open` list names it. An error that names no case
/// is written as the compiler gave it.
fn refused(a: std.mem.Allocator, w: *std.Io.Writer, suite_name: []const u8, kind: []const u8, files: []const CaseFile, stderr: []const u8, refusals: *std.StringHashMapUnmanaged(void)) !void {
    // A case's directory under the suite (`<rule>/<row>/<case>`), to the file of this kind.
    var by_case: std.StringHashMapUnmanaged(usize) = .empty;
    for (files, 0..) |file, index| try by_case.put(a, std.Io.Dir.path.dirname(file.name) orelse file.name, index);
    const named = try a.alloc(bool, files.len);
    @memset(named, false);
    var any = false;
    var blocks = Blocks{ .lines = std.mem.splitScalar(u8, stderr, '\n') };
    while (blocks.next()) |block| {
        any = true;
        const message = block.first;
        var case: ?usize = null;
        for (block.lines) |line| {
            case = caseIn(line, suite_name, &by_case) orelse continue;
            break;
        }
        if (case) |index| {
            if (named[index]) continue;
            named[index] = true;
            try refusals.put(a, files[index].absolute, {});
            if (!files[index].listed) try w.print("{s}: does not compile on the pinned Zig: {s}\n", .{ files[index].name, message });
        } else try w.print("soundness: compiling the cases' {s}: {s}\n", .{ kind, message });
    }
    if (!any) try w.print("soundness: compiling the cases' {s} failed: {s}\n", .{ kind, stderr });
}

/// The compiler's errors, each its first line and every line up to the next.
const Blocks = struct {
    lines: std.mem.SplitIterator(u8, .scalar),
    held: ?[]const u8 = null,
    buffer: [256][]const u8 = undefined,

    const Block = struct { first: []const u8, lines: []const []const u8 };

    fn next(blocks: *Blocks) ?Block {
        const first = blocks.held orelse while (blocks.lines.next()) |line| {
            if (isError(line)) break line;
        } else return null;
        blocks.held = null;
        var count: usize = 0;
        blocks.buffer[count] = first;
        count += 1;
        while (blocks.lines.next()) |line| {
            if (isError(line)) {
                blocks.held = line;
                break;
            }
            if (count < blocks.buffer.len) {
                blocks.buffer[count] = line;
                count += 1;
            }
        }
        return .{ .first = first, .lines = blocks.buffer[0..count] };
    }
};

/// Whether `line` opens an error at a place (`<path>:<line>:<column>: error: ...`); the count
/// of errors the compiler ends with names none.
fn isError(line: []const u8) bool {
    return !std.mem.startsWith(u8, line, "error: ") and std.mem.find(u8, line, ": error: ") != null;
}

/// The case a line names, by the first path in it under the suite (`<suite>/<rule>/<row>/<case>/`).
/// The compiler writes a path with the OS's separator (`\` on Windows), read here as the `/` of
/// the cases' keys.
fn caseIn(line: []const u8, suite_name: []const u8, by_case: *const std.StringHashMapUnmanaged(usize)) ?usize {
    var rest = line;
    var key: [std.fs.max_path_bytes]u8 = undefined;
    while (std.mem.find(u8, rest, suite_name)) |at| {
        const after = rest[at + suite_name.len ..];
        rest = after;
        if (after.len == 0 or !separator(after[0])) continue;
        var length: usize = 0;
        var parts: usize = 0;
        for (after[1..]) |c| {
            if (separator(c)) {
                parts += 1;
                if (parts == 3) break;
            }
            if (length == key.len) break;
            key[length] = if (separator(c)) '/' else c;
            length += 1;
        } else continue;
        if (parts == 3) if (by_case.get(key[0..length])) |index| return index;
    }
    return null;
}

fn separator(c: u8) bool {
    return c == '/' or (builtin.os.tag == .windows and c == '\\');
}

/// The cases a run judges, shared by its workers: each takes the next case not yet taken and
/// judges it over its own store, the verdict going to the case's slot.
const Pool = struct {
    jobs: []const Job,
    columns: []const Column,
    verdicts: []anyerror!Judged,
    lib: []const u8,
    aegis: []const u8,
    /// What compiles each case's program first (`compiledCase`), whose DWARF glint judges it
    /// by (`--compiled`).
    tools: Tools,
    next: std.atomic.Value(usize) = .init(0),

    fn work(pool: *Pool, gpa: std.mem.Allocator, io: std.Io) void {
        var store: glint.Project.Store = .init(gpa);
        defer store.deinit();
        while (true) {
            const index = pool.next.fetchAdd(1, .monotonic);
            if (index >= pool.jobs.len) return;
            const job = pool.jobs[index];
            pool.verdicts[index] = pool.judgeOne(gpa, io, &store, job);
        }
    }

    fn judgeOne(pool: *Pool, gpa: std.mem.Allocator, io: std.Io, store: *glint.Project.Store, job: Job) !Judged {
        const rule = pool.columns[job.column].rule;
        const tools = pool.tools;
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const a = arena.allocator();
        const scratch = try scratchDir(a, io, tools, "case");
        defer std.Io.Dir.cwd().deleteTree(io, scratch) catch {}; // The scratch is the case's own; one left behind is litter, not a verdict.
        var objects: std.ArrayList([]const u8) = .empty;
        const target: []const []const u8 = if (job.macos) &.{ "x86_64-macos", "-ofmt=elf" } else &.{"x86_64-linux"};
        try objects.append(a, try compiledCase(a, io, tools, scratch, target, job.path, job.absolute));
        try objects.append(a, try compiledTests(a, io, tools, scratch, target, job.path, job.absolute));
        if (job.before) |before| try objects.append(a, try compiledCase(a, io, tools, scratch, target, job.path, before));
        return judge(gpa, io, store, rule, pool.lib, pool.aegis, job, objects.items);
    }
};

/// A new directory of the run's own under the cache's `tmp`, named for `what`.
fn scratchDir(a: std.mem.Allocator, io: std.Io, tools: Tools, what: []const u8) ![]const u8 {
    var random: [8]u8 = undefined;
    io.random(&random);
    const scratch = try std.Io.Dir.path.join(a, &.{ tools.cache, "tmp", try std.fmt.allocPrint(a, "soundness-{s}-{s}", .{ what, &std.fmt.bytesToHex(&random, .lower) }) });
    try std.Io.Dir.cwd().createDirPath(io, scratch);
    return scratch;
}

/// The path under its rule of a case's hole or twin, a build script's (`hole.build.zig`) where it
/// has one; null where it has neither.
fn roleFile(a: std.mem.Allocator, io: std.Io, rule_dir: std.Io.Dir, case_path: []const u8, role: Role) !?[]const u8 {
    for ([_][]const u8{ ".zig", ".build.zig" }) |extension| {
        const path = try a.print("{s}/{t}{s}", .{ case_path, role, extension });
        rule_dir.access(io, path, .{}) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        return path;
    }
    return null;
}

/// A case's file (`hole.zig`, `twin.zig`, or its `before.zig`, each compiled apart as the
/// suite's compile check compiles them, since a file beside them both import may belong to one
/// module of a compilation alone) compiled with Zig's self-hosted x86_64 backend, its DWARF
/// what glint reads (`--compiled`): the file a module with aegis and its case's stubs and
/// module, under a root that references its public declarations. The object's path; a file
/// Zig refuses for x86_64 is `error.CompiledRefused`, written with Zig's first error.
fn compiledCase(a: std.mem.Allocator, io: std.Io, tools: Tools, scratch: []const u8, target: []const []const u8, case: []const u8, absolute: []const u8) ![]const u8 {
    const stem = std.Io.Dir.path.stem(absolute);
    const object = try std.Io.Dir.path.join(a, &.{ scratch, try std.fmt.allocPrint(a, "{s}.o", .{stem}) });
    const arguments = try std.mem.concat(a, []const u8, &.{ &.{"-target"}, target, &.{ "-fno-llvm", "-fno-lld", "-lc", try std.fmt.allocPrint(a, "-femit-bin={s}", .{object}) } });
    const sub = try std.Io.Dir.path.join(a, &.{ scratch, stem });
    try std.Io.Dir.cwd().createDirPath(io, sub);
    const result = try program(a, io, tools, sub, stem, arguments, &.{.{ .name = case, .absolute = absolute }}, .members);
    const failed = switch (result.term) {
        .exited => |code| code != 0,
        else => true,
    };
    if (failed) {
        var blocks = Blocks{ .lines = std.mem.splitScalar(u8, result.stderr, '\n') };
        const first = if (blocks.next()) |block| block.first else result.stderr;
        std.debug.print("{s}: {s} does not compile for x86_64 with the self-hosted backend: {s}\n", .{ case, std.Io.Dir.path.basename(absolute), first });
        return error.CompiledRefused;
    }
    return object;
}

/// A case's file compiled as its tests are, the file the root module of a test object, so its
/// `test` blocks are compiled as a test root's are where glint lints one (`--compiled`): its
/// DWARF beside the file's own object's (`compiledCase`). The object's path; a file Zig refuses
/// so is `error.CompiledRefused`, written with Zig's first error.
fn compiledTests(a: std.mem.Allocator, io: std.Io, tools: Tools, scratch: []const u8, target: []const []const u8, case: []const u8, absolute: []const u8) ![]const u8 {
    const stem = std.Io.Dir.path.stem(absolute);
    const object = try std.Io.Dir.path.join(a, &.{ scratch, try std.fmt.allocPrint(a, "{s}-tests.o", .{stem}) });
    var arguments: std.ArrayList([]const u8) = .empty;
    try arguments.appendSlice(a, &.{ tools.zig, "test-obj", "--test-no-exec", "-fno-llvm", "-fno-lld", "-lc", try std.fmt.allocPrint(a, "-femit-bin={s}", .{object}), "--name", try std.fmt.allocPrint(a, "soundness-{s}-tests", .{stem}), "--zig-lib-dir", tools.lib, "--cache-dir", tools.cache });
    try arguments.append(a, "-target");
    try arguments.appendSlice(a, target);
    const stubs = try stubsOf(a, io, std.Io.Dir.path.dirname(absolute) orelse ".");
    for (stubs, 0..) |stub, index| try arguments.appendSlice(a, &.{ "--dep", try std.fmt.allocPrint(a, "{s}=stub{d}", .{ std.Io.Dir.path.stem(stub), index }) });
    try arguments.appendSlice(a, &.{ "--dep", "aegis", try std.fmt.allocPrint(a, "-Mroot={s}", .{absolute}) });
    for (stubs, 0..) |stub, index| try arguments.appendSlice(a, &.{ "--dep", "aegis", try std.fmt.allocPrint(a, "-Mstub{d}={s}", .{ index, stub }) });
    try arguments.append(a, try std.fmt.allocPrint(a, "-Maegis={s}", .{tools.aegis}));
    const result = try std.process.run(a, io, .{ .argv = arguments.items, .stdout_limit = .limited(64 * 1024 * 1024), .stderr_limit = .limited(64 * 1024 * 1024) });
    const failed = switch (result.term) {
        .exited => |code| code != 0,
        else => true,
    };
    if (failed) {
        var blocks = Blocks{ .lines = std.mem.splitScalar(u8, result.stderr, '\n') };
        const first = if (blocks.next()) |block| block.first else result.stderr;
        std.debug.print("{s}: {s} does not compile as tests for x86_64 with the self-hosted backend: {s}\n", .{ case, std.Io.Dir.path.basename(absolute), first });
        return error.CompiledRefused;
    }
    return object;
}

/// The `expected.zon` of `rule`'s directory.
fn expectedOf(a: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io, suite: std.Io.Dir, rule: []const u8) !Expected {
    const path = try std.Io.Dir.path.join(a, &.{ rule, "expected.zon" });
    const source = try suite.readFileAllocOptions(io, path, a, .limited(1024 * 1024), .of(u8), 0);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    return std.zon.parse.fromSlice(Expected, .{ .gpa = gpa, .arena = a, .source = source, .diagnostics = &diagnostics }) catch |err| {
        std.debug.print("{f}\n", .{diagnostics.fmt(path)});
        return err;
    };
}
/// The path of the case's file `name`, as the run opens it; null where the case has none.
fn caseFile(a: std.mem.Allocator, io: std.Io, rule_dir: std.Io.Dir, suite_path: []const u8, rule: []const u8, case_path: []const u8, name: []const u8) !?[]const u8 {
    const path = try std.Io.Dir.path.join(a, &.{ case_path, name });
    rule_dir.access(io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    return try std.Io.Dir.path.join(a, &.{ suite_path, rule, path });
}

/// What glint says of the case's file under `rule` alone, with the case's policy if it has one,
/// after its `before.zig` if it has one, whose own findings and coverage are not read; with its
/// `fixed.zig`, whether the run's fixes make that of it.
fn judge(gpa: std.mem.Allocator, io: std.Io, store: *glint.Project.Store, rule: []const u8, lib: []const u8, aegis: []const u8, job: Job, compiled_objects: []const []const u8) !Judged {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const module = try std.fmt.allocPrint(a, "aegis={s}", .{aegis});
    var output: std.Io.Writer.Allocating = .init(a);
    var problems: std.Io.Writer.Allocating = .init(a);
    var args: std.ArrayList([]const u8) = .empty;
    try args.appendSlice(a, &.{ "glint", "--only", rule, "--zig-lib-path", lib, "--module", module });
    if (job.policy) |config| try args.appendSlice(a, &.{ "--config", config });
    if (job.fixed != null) try args.append(a, "--fix");
    for (compiled_objects) |object| try args.appendSlice(a, &.{ "--compiled", if (job.macos) try std.fmt.allocPrint(a, "macos={s}", .{object}) else object });
    if (job.before) |before| try args.append(a, before);
    const own = try moduleFiles(a, io, std.Io.Dir.path.dirname(job.absolute) orelse ".");
    // A module a build step makes: its name glint is told, its bytes never.
    for (try zigFiles(a, io, try std.Io.Dir.path.join(a, &.{ std.Io.Dir.path.dirname(job.absolute) orelse ".", "external" }))) |file| try args.appendSlice(a, &.{ "--external", std.Io.Dir.path.stem(file) });
    for (own) |file| if (std.mem.eql(u8, std.Io.Dir.path.basename(file), "module.zig")) try args.appendSlice(a, &.{ "--module", try std.fmt.allocPrint(a, "module={s}", .{file}), "--exported", file });
    // A case's file is its own package's root, and a module's root its published one: the
    // public surface a rule reading it (Z012) reads is what these reach.
    try args.appendSlice(a, &.{ "--exported", job.absolute });
    try args.appendSlice(a, own);
    try args.append(a, job.absolute);
    // A suppression that would cover two findings stops the run, which glint's command line
    // ends as an incomplete one (status 2, `main`): the case is read as that run is.
    var fixes: glint.cli.Fixed = .{ .gpa = a };
    const status = glint.cli.execute(gpa, io, args.items, &output.writer, &problems.writer, .{ .store = store, .fixed = &fixes }) catch |err| switch (err) {
        error.AmbiguousSuppression => 2,
        else => |e| return e,
    };
    const verdict = verdictOf(output.written(), status, rule, job.before);
    const expected = job.fixed orelse return .{ .verdict = verdict };
    const want = try std.Io.Dir.cwd().readFileAlloc(io, expected, a, .limited(1024 * 1024));
    for (fixes.files.items) |file| if (std.mem.eql(u8, file.name, job.absolute))
        return .{ .verdict = verdict, .fixed = std.mem.eql(u8, file.bytes, want) };
    return .{ .verdict = verdict, .fixed = false };
}

/// What a run's text output and exit status say of the case: flagged where `rule` finds
/// anything outside `before`; else refused where glint writes a run error of any file but
/// `before`, a malformed suppression, or, without `before`, says the run is incomplete (status
/// 2); else not reached where the report counts `rule`'s sites not reached; else counted where
/// it counts them outside the rule's language; else clean.
fn verdictOf(output: []const u8, status: u8, rule: []const u8, before: ?[]const u8) Verdict {
    var verdict: Verdict = .clean;
    var unreached = false;
    var counted = false;
    var lines = std.mem.splitScalar(u8, output, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "outside: ")) {
            const list = line[(std.mem.findLast(u8, line, ": ") orelse continue) + 2 ..];
            var counts = std.mem.splitSequence(u8, list, ", ");
            while (counts.next()) |count| if (std.mem.startsWith(u8, count, rule) and std.mem.startsWith(u8, count[rule.len..], " ")) {
                counted = true;
            };
            continue;
        }
        const not_reached = "not reached: sites in code no compiled root holds: ";
        if (std.mem.startsWith(u8, line, not_reached)) {
            var counts = std.mem.splitSequence(u8, line[not_reached.len..], ", ");
            while (counts.next()) |count| if (std.mem.startsWith(u8, count, rule) and std.mem.startsWith(u8, count[rule.len..], " ")) {
                unreached = true;
            };
            continue;
        }
        if (before) |path| if (about(line, rule, path) or about(line, "error", path) or about(line, "suppression", path)) continue;
        if (std.mem.startsWith(u8, line, rule) and std.mem.startsWith(u8, line[rule.len..], ": ")) return .flagged;
        if (std.mem.startsWith(u8, line, "error: ")) verdict = .refused;
        if (std.mem.startsWith(u8, line, "suppression: ") and !std.mem.endsWith(u8, line, " suppresses nothing")) verdict = .refused;
    }
    // An incomplete run no line explains is the case's, where no `before` is there to be it.
    if (verdict == .clean and status == 2 and before == null) return .refused;
    if (verdict == .clean and unreached) return .not_reached;
    if (verdict == .clean and counted) return .counted;
    return verdict;
}

test "a case whose rule's sites no compiled root holds is not reached, unless a finding or a run error says more" {
    const line = "not reached: sites in code no compiled root holds: A004 1, P009 2\n";
    try std.testing.expectEqual(Verdict.not_reached, verdictOf(line, 0, "P009", null));
    try std.testing.expectEqual(Verdict.clean, verdictOf(line, 0, "P00", null));
    try std.testing.expectEqual(Verdict.clean, verdictOf(line, 0, "A001", null));
    try std.testing.expectEqual(Verdict.flagged, verdictOf("P009: /s/case.zig:3:5: a slice of the frame\n" ++ line, 1, "P009", null));
    try std.testing.expectEqual(Verdict.refused, verdictOf("error: /s/case.zig: x\n" ++ line, 2, "P009", null));
    const outside = "outside: sites only an instantiation, the build or the compilation decides: A001 1\n";
    try std.testing.expectEqual(Verdict.counted, verdictOf(outside, 0, "A001", null));
    try std.testing.expectEqual(Verdict.clean, verdictOf(outside, 0, "A00", null));
    try std.testing.expectEqual(Verdict.flagged, verdictOf("A001: /s/case.zig:3:5: x\n" ++ outside, 1, "A001", null));
}

test "a case counted or not reached is so only where that list holds it, and a list holds no other case" {
    for ([_]Verdict{ .counted, .not_reached }, [_]Verdict{ .not_reached, .counted }) |verdict, other| {
        try std.testing.expectEqual(Apart{ .unlisted = true, .stale = false }, Apart.of(verdict, null));
        try std.testing.expectEqual(Apart{ .unlisted = false, .stale = false }, Apart.of(verdict, verdict));
        try std.testing.expectEqual(Apart{ .unlisted = true, .stale = true }, Apart.of(verdict, other));
        for ([_]Verdict{ .flagged, .refused, .clean }) |judged| {
            try std.testing.expectEqual(Apart{ .unlisted = false, .stale = false }, Apart.of(judged, null));
            try std.testing.expectEqual(Apart{ .unlisted = false, .stale = true }, Apart.of(judged, verdict));
        }
    }
}

test "a case's verdict: a run error of its files refuses it" {
    try std.testing.expectEqual(Verdict.clean, verdictOf("", 0, "A009", null));
    try std.testing.expectEqual(Verdict.refused, verdictOf("error: /s/case.zig: its analysis ran out of the fact budget\n", 2, "A009", null));
    try std.testing.expectEqual(Verdict.refused, verdictOf("suppression: /s/case.zig:1:1: malformed: a suppression needs its written reason\n", 2, "A009", null));
    try std.testing.expectEqual(Verdict.clean, verdictOf("suppression: /s/case.zig:1:1: A009 suppresses nothing\n", 0, "A009", null));
    try std.testing.expectEqual(Verdict.refused, verdictOf("", 2, "A009", null));
    try std.testing.expectEqual(Verdict.flagged, verdictOf("A009: /s/case.zig:3:5: input used\nerror: /s/case.zig: x\n", 2, "A009", null));
}
test "what a run says of before.zig alone is not the case's" {
    const before = "/s/before.zig";
    try std.testing.expectEqual(Verdict.clean, verdictOf("A009: /s/before.zig:1:1: input used\nerror: /s/before.zig: its analysis ran out of the fact budget\n", 2, "A009", before));
    try std.testing.expectEqual(Verdict.refused, verdictOf("error: /s/before.zig: x\nerror: /s/case.zig: its analysis ran out of the fact budget\n", 2, "A009", before));
    try std.testing.expectEqual(Verdict.flagged, verdictOf("A009: /s/before.zig:1:1: input used\nA009: /s/case.zig:2:1: input used\n", 1, "A009", before));
}

test "a compile error is the case's whose file it names first, at it or calling into std or aegis; an open case's is not written" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const files = [_]CaseFile{
        .{ .name = "A007/assignment/held/twin.zig", .absolute = "/s/soundness/A007/assignment/held/twin.zig", .listed = true },
        .{ .name = "A009/call/shadow/twin.zig", .absolute = "/s/soundness/A009/call/shadow/twin.zig" },
        .{ .name = "A010/call/fine/twin.zig", .absolute = "/s/soundness/A010/call/fine/twin.zig" },
    };
    const stderr =
        \\/s/soundness/A009/call/shadow/twin.zig:3:8: error: function parameter shadows declaration of 'f'
        \\pub fn f(f: u8) void {
        \\aegis/src/Atomic.zig:9:17: error: an atomic cell holds an enum
        \\aegis/src/Atomic.zig:44:25: note: called at comptime here
        \\test/soundness/A007/assignment/held/twin.zig:3:23: note: called at comptime here
        \\aegis/src/Atomic.zig:9:17: error: an atomic cell holds an enum
        \\test/soundness/A007/assignment/held/twin.zig:7:23: note: called at comptime here
        \\lib/std/meta.zig:248:20: error: deprecated in favor of @typeInfo
        \\error: 4 compilation errors
        \\
    ;
    var out: std.Io.Writer.Allocating = .init(a);
    var refusals: std.StringHashMapUnmanaged(void) = .empty;
    try refused(a, &out.writer, "soundness", "twin.zig", &files, stderr, &refusals);
    try std.testing.expectEqualStrings(
        \\A009/call/shadow/twin.zig: does not compile on the pinned Zig: /s/soundness/A009/call/shadow/twin.zig:3:8: error: function parameter shadows declaration of 'f'
        \\soundness: compiling the cases' twin.zig: lib/std/meta.zig:248:20: error: deprecated in favor of @typeInfo
        \\
    , out.written());
    // Both refused cases are refused, the open one too; the one the errors do not name is not.
    try std.testing.expect(refusals.contains(files[0].absolute) and refusals.contains(files[1].absolute) and !refusals.contains(files[2].absolute));
    // Output that names no error is the compilation's failure as a whole.
    out.clearRetainingCapacity();
    try refused(a, &out.writer, "soundness", "twin.zig", &files, "killed\n", &refusals);
    try std.testing.expectEqualStrings("soundness: compiling the cases' twin.zig failed: killed\n\n", out.written());
}

/// The names of `sub`'s entries of `kind`, sorted.
fn sortedEntries(a: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, sub: []const u8, kind: std.Io.File.Kind) ![]const []const u8 {
    var opened = try dir.openDir(io, sub, .{ .iterate = true });
    defer opened.close(io);
    var names: std.ArrayList([]const u8) = .empty;
    var each = opened.iterate();
    while (try each.next(io)) |entry| {
        if (entry.kind == kind) try names.append(a, try a.dupe(u8, entry.name));
    }
    std.mem.sort([]const u8, names.items, {}, lessThan);
    return names.items;
}

/// Whether `line` is `<kind>: <path>:...`, a finding or run error of the file at `path`.
fn about(line: []const u8, kind: []const u8, path: []const u8) bool {
    if (!std.mem.startsWith(u8, line, kind) or !std.mem.startsWith(u8, line[kind.len..], ": ")) return false;
    const rest = line[kind.len + 2 ..];
    return std.mem.startsWith(u8, rest, path) and std.mem.startsWith(u8, rest[path.len..], ":");
}

fn contains(names: []const []const u8, name: []const u8) bool {
    for (names) |each| if (std.mem.eql(u8, each, name)) return true;
    return false;
}

fn lessThan(_: void, x: []const u8, y: []const u8) bool {
    return std.mem.order(u8, x, y) == .lt;
}
