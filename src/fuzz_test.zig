//! Fuzz targets for what glint parses from outside: a file's suppression and escape comments,
//! a package's `lint_rules` table read from its root (PackageRules, version 1 and 2), a whole
//! file linted by the built-in rules, the configuration JSON, a policy's document and manifest,
//! and a binary's DWARF parsed and indexed. Each is a shakedown `check`
//! property: the input never panics, never leaks (the testing allocator checks) and never hangs,
//! and some input is accepted, so the property is not checking refusals alone; what it reports
//! is the unit tests'. A plain test run reads each example and then seeded cases, the examples
//! changed and any bytes; `zig build fuzz` searches from them.
const std = @import("std");
const shakedown = @import("shakedown");
const Suppression = @import("Suppression.zig");
const Project = @import("Project.zig");
const PackageRules = @import("PackageRules.zig");
const Runner = @import("Runner.zig");
const Rule = @import("Rule.zig");
const configure = @import("cli.zig").configure;
const Compiled = @import("Compiled.zig");
const Package = @import("Package.zig");
const Policy = @import("Policy.zig");
const Dwarf = Compiled.Dwarf;

/// `run` over shakedown's cases (`body`, which each test hands `shakedown.check` with its examples
/// in its own body, where a fuzzing build's first pass finds it): an example with a few bytes
/// changed, cut or added, or any bytes, up to `size`; and over each example (`examples`). `run`
/// says whether it accepted the input, and some case must be accepted (`reach`).
fn Mutated(comptime size: usize, comptime run: fn ([]const u8) anyerror!bool) type {
    return struct {
        const reach: shakedown.CheckOptions = .{ .reach = &.{"accepted"} };

        fn body(given: []const []const u8, c: *shakedown.Case) anyerror!void {
            var buffer: [size]u8 = undefined;
            if (try run(shakedown.gen.mutated(c.source, &buffer, given))) c.reached("accepted");
        }

        fn examples(list: []const []const u8) !void {
            for (list) |text| _ = try run(text);
        }
    };
}

fn suppressions(bytes: []const u8) anyerror!bool {
    const gpa = std.testing.allocator;
    var project = Project.init(gpa, &.{.{ .name = "fuzzed.zig", .bytes = bytes }}, &.{}, .{}) catch |err| switch (err) {
        error.OutOfMemory => return err,
        // A file past the limits is refused before any comment is read.
        else => return false,
    };
    defer project.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var malformed: std.ArrayList(Suppression.Malformed) = .empty;
    _ = try Suppression.parseConfigured(arena.allocator(), project.sources[0].file, &.{}, &malformed);
    return malformed.items.len == 0;
}

test "fuzz: suppression and escape comments" {
    const examples: []const []const u8 = &.{
        Suppression.opening ++ "Z026 -- the reason\nfn f() void {}\n",
        "pub fn f() void {} " ++ Suppression.opening ++ "Z026, P006 -- two rules\n",
        "// " ++ Suppression.keyword ++ "\n" ++ Suppression.opening ++ "-- \n",
    };
    try Mutated(2048, suppressions).examples(examples);
    try shakedown.check(std.testing.allocator, examples, Mutated(2048, suppressions).body, Mutated(2048, suppressions).reach);
}

fn lintRules(bytes: []const u8) anyerror!bool {
    const gpa = std.testing.allocator;
    var project = Project.init(gpa, &.{.{ .name = "root.zig", .bytes = bytes }}, &.{}, .{}) catch |err| switch (err) {
        error.OutOfMemory => return err,
        // A project glint refuses whole has no table to read.
        else => return false,
    };
    defer project.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var memo: PackageRules.Memo = .{};
    _ = try PackageRules.of(arena.allocator(), &project, &memo, project.sources[0].id);
    return true;
}

test "fuzz: a package's lint_rules table" {
    const examples: []const []const u8 = &.{
        "pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = \"X001\", .name = \"x\", .kind = .ban, .reads = .syntax, .default = .off, .purpose = \"p\" }} };",
        "pub const lint_rules = .{ .version = 1 };",
        "pub const lint_rules = .{ .version = 2, .replaces = .{.{ .decl = @This(), .why = \"w\" }} };",
        "pub const lint_rules = 3;",
    };
    try Mutated(4096, lintRules).examples(examples);
    try shakedown.check(std.testing.allocator, examples, Mutated(4096, lintRules).body, Mutated(4096, lintRules).reach);
}

fn linted(bytes: []const u8) anyerror!bool {
    const gpa = std.testing.allocator;
    var project = Project.init(gpa, &.{.{ .name = "fuzzed.zig", .bytes = bytes }}, &.{}, .{}) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return false,
    };
    defer project.deinit();
    var report = Runner.run(gpa, &project, .{ .config = Rule.Config.reviewed() }) catch |err| switch (err) {
        error.OutOfMemory => return err,
        // A file whose comments read as a suppression of two findings stops the run, as
        // the CLI ends it.
        error.AmbiguousSuppression => return false,
        else => return err,
    };
    defer report.deinit();
    return report.complete;
}

test "fuzz: a file linted by the built-in rules" {
    const examples: []const []const u8 = &.{
        "const std = @import(\"std\");\npub fn main() void { std.debug.print(\"x\", .{}); }\n",
        "pub fn f(a: ?u8) u8 { return a orelse 0; }\n",
        "fn g() !void {} pub fn f() void { g() catch {}; }\n",
        "pub fn f( { ",
    };
    try Mutated(2048, linted).examples(examples);
    try shakedown.check(std.testing.allocator, examples, Mutated(2048, linted).body, Mutated(2048, linted).reach);
}

fn configured(bytes: []const u8) anyerror!bool {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // A document refused for its JSON is the answer: the CLI says so. Its rule names are
    // resolved later, against the run's rules (`cli.resolve`).
    _ = configure(arena.allocator(), bytes) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return false,
    };
    return true;
}

test "fuzz: the configuration JSON" {
    const examples: []const []const u8 = &.{
        "{\"profile\": \"reviewed\", \"rules\": [{\"id\": \"Z026\", \"level\": \"gate\"}]}",
        "{\"profile\": \"reviewed\", \"max_line_length\": 120, \"disallowed\": [{\"source\": \"std\", \"declaration\": \"debug.print\", \"reason\": \"r\", \"replacement\": \"x\"}]}",
        "{\"function_exceptions\": [{\"function\": \"f\", \"lines\": 200, \"reason\": \"r\"}]}",
        "{\"profile\": \"reviewed\", \"max_parameters\": 4, \"max_nesting\": 3, \"max_stack_array\": 4096, \"rules\": [{\"id\": \"P013\", \"level\": \"report\"}]}",
        "{",
    };
    try Mutated(4096, configured).examples(examples);
    try shakedown.check(std.testing.allocator, examples, Mutated(4096, configured).body, Mutated(4096, configured).reach);
}

/// Reads a policy, which says why whenever it refuses, and asks it what a run does.
fn policied(document: ?[]const u8, manifest: ?[]const u8) anyerror!bool {
    const gpa = std.testing.allocator;
    var diagnostics: Policy.Diagnostics = .init(gpa);
    defer diagnostics.deinit();
    var policy = Policy.read(gpa, document, manifest, .{ .diagnostics = &diagnostics }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidConfiguration => {
            for (diagnostics.items()) |problem| if (problem.kind == .refusal) return false;
            return error.RefusedWithoutAReason;
        },
    };
    defer policy.deinit();
    // What read takes, a run takes.
    try policy.config().validate();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for ([_][]const u8{ "src/a.zig", "build.zig", "" }) |path| {
        try (try policy.forFile(arena.allocator(), path)).validate();
        _ = policy.kind(path);
        _ = policy.ships(path);
    }
    return true;
}
fn documented(bytes: []const u8) anyerror!bool {
    return policied(bytes, null);
}
fn manifested(bytes: []const u8) anyerror!bool {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const package = Package.read(arena.allocator(), bytes) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidManifest => null,
    };
    const accepted = try policied(null, bytes);
    // A manifest a policy reads is one `Package.read` reads.
    if (accepted and package == null) return error.ReadersDisagree;
    return accepted;
}

test "fuzz: a policy's document" {
    const examples: []const []const u8 = &.{
        "{\"profile\": \"strict\", \"rules\": [{\"id\": \"Z026\", \"level\": \"gate\"}, {\"id\": \"A004\", \"level\": \"off\"}], \"paths\": [\"tools\"]}",
        "{\"seams\": [{\"file\": \"src/{a,b}/*.zig\", \"rules\": [\"P007\"], \"reason\": \"r\"}], \"test_inputs\": [{\"path\": \"test/**\"}], \"test_support\": [\"src/[a-z]/**\"]}",
        "{\"function_exceptions\": [{\"path\": \"src/a.zig\", \"function\": \"f\", \"lines\": 200, \"reason\": \"r\"}], \"max_function_lines\": 80}",
        "{\"vendored\": [{\"path\": \"src/a.zig\", \"upstream\": \"u\", \"verification\": \"v\", \"sha256\": \"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad\"}]}",
        "{",
    };
    try Mutated(4096, documented).examples(examples);
    try shakedown.check(std.testing.allocator, examples, Mutated(4096, documented).body, Mutated(4096, documented).reach);
}

test "fuzz: a package's manifest" {
    const examples: []const []const u8 = &.{
        ".{ .name = .glint, .version = \"0.1.0\", .fingerprint = 0x77d01758a12937de, .paths = .{ \"build.zig\", \"./src/\" } }",
        ".{ .name = \"old\", .paths = .{\"\"} }",
        ".{ .name = ",
    };
    try Mutated(2048, manifested).examples(examples);
    try shakedown.check(std.testing.allocator, examples, Mutated(2048, manifested).body, Mutated(2048, manifested).reach);
}

fn indexed(bytes: []const u8) anyerror!bool {
    const dwarf = Dwarf.parse(std.testing.allocator, bytes) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidDebugInfo, error.NotElf64, error.CompressedSection, error.MissingSection => return false,
    };
    // A DWARF kept is indexed whole, as a run indexes it.
    var index = try Compiled.init(std.testing.allocator, dwarf, "/pkg");
    index.deinit();
    return true;
}

// The sample is an ELF whose DWARF the reader keeps (Dwarf.zig's tests): most changes to it land
// past the header, where random bytes never reach.
test "fuzz: a binary's DWARF, parsed and indexed" {
    const gpa = std.testing.allocator;
    const example = try Dwarf.sampleForTests(gpa);
    defer gpa.free(example);
    try std.testing.expect(try indexed(example));
    const examples: []const []const u8 = &.{example};
    try Mutated(16384, indexed).examples(examples);
    try shakedown.check(std.testing.allocator, examples, Mutated(16384, indexed).body, Mutated(16384, indexed).reach);
}
