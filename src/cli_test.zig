//! Completed-run evidence is separate from analysis coverage and process status.
const std = @import("std");
const glint = @import("glint");
/// What a suppression's comment opens with, the rules it names following it.
const ignore = "// " ++ glint.suppression_keyword ++ ": ";
const cli = glint.cli;
const aegis_sources = @import("aegis_sources");

/// Where a refused line's message goes in tests that only read the error.
var quiet_buffer: [256]u8 = undefined;
var quiet: std.Io.Writer.Discarding = .init(&quiet_buffer);

fn resultPath(a: std.mem.Allocator, tmp: *std.testing.TmpDir, name: []const u8) ![]const u8 {
    const path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", a);
    defer a.free(path);
    return std.Io.Dir.path.join(a, &.{ path, name });
}

fn completionCase(findings: bool) !void {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    // An import of a file of the run that nothing uses: Z013's finding (one no mapping names would stop the run).
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "other.zig", .data = "" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "input.zig", .data = if (findings) "const unused = @import(\"other.zig\");" else "pub const value = 1;" });
    const input = try resultPath(a, &tmp, "input.zig");
    defer a.free(input);
    const result = try resultPath(a, &tmp, "result.json");
    defer a.free(result);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    const status = try cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "test-run", input }, &output.writer, &quiet.writer, .{});
    try std.testing.expectEqual(@as(u8, if (findings) 1 else 0), status); // safe: explicit compile-time type selection; the value is representable in that type.
    const bytes = try tmp.dir.readFileAlloc(std.testing.io, "result.json", a, .limited(65536));
    defer a.free(bytes);
    const json = try std.json.parseFromSlice(std.json.Value, a, bytes, .{});
    defer json.deinit();
    try std.testing.expect(json.value.object.get("completed").?.bool);
    try std.testing.expectEqualStrings(if (findings) "findings" else "clean", json.value.object.get("outcome").?.string);
    try std.testing.expectEqualStrings("test-run", json.value.object.get("run_id").?.string);
    try std.testing.expectEqual(@as(i64, @intCast(output.written().len)), json.value.object.get("output_bytes").?.integer); // safe: fixture constants and bounded output lengths fit the asserted integer widths.
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(output.written(), &digest, .{});
    try std.testing.expectEqualStrings(&std.fmt.bytesToHex(&digest, .lower), json.value.object.get("output_sha256").?.string);
}

test "completion clean analysis has a nonce and complete output digest" {
    try completionCase(false);
}
test "completion findings remain a genuinely completed run" {
    try completionCase(true);
}

test "completion output failure cannot publish success" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "input.zig", .data = "const unused = @import(\"dep\");" });
    const input = try resultPath(a, &tmp, "input.zig");
    defer a.free(input);
    const result = try resultPath(a, &tmp, "result.json");
    defer a.free(result);
    var failed: std.Io.Writer = .failing;
    try std.testing.expectError(error.WriteFailed, cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "failed-run", input }, &failed, &quiet.writer, .{}));
    const bytes = try tmp.dir.readFileAlloc(std.testing.io, "result.json", a, .limited(65536));
    defer a.free(bytes);
    const json = try std.json.parseFromSlice(std.json.Value, a, bytes, .{});
    defer json.deinit();
    try std.testing.expect(!json.value.object.get("completed").?.bool);
    try std.testing.expectEqualStrings("output_failure", json.value.object.get("outcome").?.string);
}

fn expectOutcome(tmp: *std.testing.TmpDir, outcome: []const u8) !void {
    const a = std.testing.allocator;
    const bytes = try tmp.dir.readFileAlloc(std.testing.io, "result.json", a, .limited(65536));
    defer a.free(bytes);
    const json = try std.json.parseFromSlice(std.json.Value, a, bytes, .{});
    defer json.deinit();
    try std.testing.expect(!json.value.object.get("completed").?.bool);
    try std.testing.expectEqualStrings(outcome, json.value.object.get("outcome").?.string);
}

/// What is said of files that are in no package, or in one without a manifest.
const no_manifest = "glint: build.zig.zon: none here: every file linted is held to what a package ships\n";

test "completion missing input and bad arguments never certify clean" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const missing = try resultPath(a, &tmp, "missing.zig");
    defer a.free(missing);
    const result = try resultPath(a, &tmp, "result.json");
    defer a.free(result);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    var problems: std.Io.Writer.Allocating = .init(a);
    defer problems.deinit();
    const named = try a.print("glint: {s}: FileNotFound\n", .{missing});
    defer a.free(named);
    try std.testing.expectError(error.FileNotFound, cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "missing", missing }, &output.writer, &problems.writer, .{}));
    try expectOutcome(&tmp, "input_failure");
    try std.testing.expectEqualStrings(named, problems.written());
    // So is a module's root, a list of files and a configuration.
    const module = try a.print("dep={s}", .{missing});
    defer a.free(module);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "input.zig", .data = "pub const x = 1;\n" });
    const input = try resultPath(a, &tmp, "input.zig");
    defer a.free(input);
    const alone = try std.mem.concat(a, u8, &.{ no_manifest, named });
    defer a.free(alone);
    for ([_][3][]const u8{ .{ "--module", module, alone }, .{ "--files-from", missing, alone }, .{ "--config", missing, named } }) |given| {
        problems.clearRetainingCapacity();
        try std.testing.expectError(error.FileNotFound, cli.execute(a, std.testing.io, &.{ "glint", given[0], given[1], input }, &output.writer, &problems.writer, .{}));
        try std.testing.expectEqualStrings(given[2], problems.written());
    }
    try std.testing.expectError(error.InvalidArguments, cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "bad-args", "--invalid" }, &output.writer, &quiet.writer, .{}));
    try expectOutcome(&tmp, "argument_failure");
}

test "an import whose string does not decode is its file's error, told with the report" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "input.zig", .data = "pub const dep = @import(\"a\\qb.zig\");\n" });
    const input = try resultPath(a, &tmp, "input.zig");
    defer a.free(input);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    try std.testing.expectEqual(@as(u8, 2), try cli.execute(a, std.testing.io, &.{ "glint", input }, &output.writer, &quiet.writer, .{}));
    try std.testing.expect(std.mem.find(u8, output.written(), "input.zig") != null);
}

test "--reviewed beside --config is refused: a document says its own profile" {
    const a = std.testing.allocator;
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    var problems: std.Io.Writer.Allocating = .init(a);
    defer problems.deinit();
    try std.testing.expectError(error.InvalidArguments, cli.execute(a, std.testing.io, &.{ "glint", "--config", "glint.json", "--reviewed", "input.zig" }, &output.writer, &problems.writer, .{}));
    try std.testing.expect(std.mem.find(u8, problems.written(), "--reviewed") != null);
}

test "completion unread required import is a traversal failure" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "input.zig", .data = "pub const dep = @import(\"missing.zig\");" });
    const input = try resultPath(a, &tmp, "input.zig");
    defer a.free(input);
    const result = try resultPath(a, &tmp, "result.json");
    defer a.free(result);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    try std.testing.expectError(error.FileNotFound, cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "traversal", input }, &output.writer, &quiet.writer, .{}));
    try expectOutcome(&tmp, "traversal_failure");
}

test "a module named like a file that no --module maps is named where it is imported, with how to map it" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "input.zig", .data = "pub const x = 1;\npub const gantry = @import(\"gantry.zig\");" });
    const input = try resultPath(a, &tmp, "input.zig");
    defer a.free(input);
    const result = try resultPath(a, &tmp, "result.json");
    defer a.free(result);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    var problems: std.Io.Writer.Allocating = .init(a);
    defer problems.deinit();
    try std.testing.expectError(error.FileNotFound, cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "unmapped", input }, &output.writer, &problems.writer, .{}));
    try expectOutcome(&tmp, "traversal_failure");
    const said = try a.print(no_manifest ++ "{s}:2:20: `@import(\"gantry.zig\")` names no module this run maps and no file: map the module (`--module gantry.zig=FILE`), or give the file\n", .{input});
    defer a.free(said);
    try std.testing.expectEqualStrings(said, problems.written());
}

test "a --files-from list names files under the directory glint runs in: an absolute path or a `..` part is refused before anything opens" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    for ([_][]const u8{ "/etc/hosts\n", "src/../../outside.zig\n", "ok.zig\n..\\up.zig\n" }) |listed| {
        try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "list.txt", .data = listed });
        const list = try resultPath(a, &tmp, "list.txt");
        defer a.free(list);
        try std.testing.expectError(error.FileListPathOutside, cli.execute(a, std.testing.io, &.{ "glint", "--files-from", list }, &output.writer, &quiet.writer, .{}));
    }
}

test "completion canceled input publishes failure and cannot inherit old success" {
    const shakedown = @import("shakedown");
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "input.zig", .data = "pub const value = 1;" });
    const input = try resultPath(a, &tmp, "input.zig");
    defer a.free(input);
    const result = try resultPath(a, &tmp, "result.json");
    defer a.free(result);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    _ = try cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "old-success", input }, &output.writer, &quiet.writer, .{});
    const fault = try shakedown.FaultIo.init(a, std.testing.io, .{ .plan = &.{.{ .at = .{ .nth = .{ .call = .dirRealPathFile, .n = 1 } }, .fault = .{ .fail = error.Canceled } }} });
    defer fault.deinit();
    try std.testing.expectError(error.Canceled, cli.execute(a, fault.io(), &.{ "glint", "--result", result, "--run-id", "canceled", input }, &output.writer, &quiet.writer, .{}));
    try expectOutcome(&tmp, "canceled");
}

test "completion flush failure after buffering every byte cannot certify success" {
    const Failing = struct {
        buffer: [4096]u8 = undefined,
        writer: std.Io.Writer,
        fn drain(_: *std.Io.Writer, _: []const []const u8, _: usize) std.Io.Writer.Error!usize {
            return error.WriteFailed;
        }
    };
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "input.zig", .data = "const d = @import(\"dep\");" });
    const input = try resultPath(a, &tmp, "input.zig");
    defer a.free(input);
    const result = try resultPath(a, &tmp, "result.json");
    defer a.free(result);
    var failing: Failing = .{ .writer = undefined };
    failing.writer = .{ .vtable = &.{ .drain = Failing.drain }, .buffer = &failing.buffer };
    try std.testing.expectError(error.WriteFailed, cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "flush", input }, &failing.writer, &quiet.writer, .{}));
    try std.testing.expect(failing.writer.end > 0);
    try expectOutcome(&tmp, "output_failure");
}

test "completion lexical resource budget refuses a completed run" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var text: std.Io.Writer.Allocating = .init(a);
    defer text.deinit();
    try text.writer.writeAll("const x = ");
    try text.writer.splatByteAll('(', 300);
    try text.writer.writeByte('1');
    try text.writer.splatByteAll(')', 300);
    try text.writer.writeByte(';');
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "input.zig", .data = text.written() });
    const input = try resultPath(a, &tmp, "input.zig");
    defer a.free(input);
    const result = try resultPath(a, &tmp, "result.json");
    defer a.free(result);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    var problems: std.Io.Writer.Allocating = .init(a);
    defer problems.deinit();
    try std.testing.expectError(error.SourceTooComplex, cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "budget", input }, &output.writer, &problems.writer, .{}));
    try expectOutcome(&tmp, "analysis_incomplete");
    // The file is named, with what to do.
    const said = try a.print(no_manifest ++ "{s}: brackets nested over 256 deep, or a statement of over 1024 tokens, which glint does not read: split it\n", .{input});
    defer a.free(said);
    try std.testing.expectEqualStrings(said, problems.written());
}

test "the deepest files glint reads are judged by every rule" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const input = try resultPath(a, &tmp, "input.zig");
    defer a.free(input);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "glint.json", .data = "{\"profile\": \"strict\"}" });
    const config = try resultPath(a, &tmp, "glint.json");
    defer a.free(config);
    // Each just below what `File.Limits` refuses: its parts, how many, and what is around them.
    const Shape = struct { before: []const u8, part: []const u8, count: usize, middle: []const u8 = "", additions: usize = 0, closer: []const u8 = "", after: []const u8 };
    for ([_]Shape{
        .{ .before = "pub const x = ", .part = "(", .count = 255, .middle = "1", .additions = 500, .closer = ")", .after = ";\n" },
        .{ .before = "pub const x = ", .part = "-%", .count = 1000, .after = "@as(u8, 1);\n" },
        .{ .before = "pub const x = 1", .part = " + 1", .count = 500, .after = ";\n" },
        .{ .before = "pub const T = ", .part = "[]", .count = 1000, .after = "u8;\n" },
        .{ .before = "pub const T = ", .part = "fn () ", .count = 500, .after = "void;\n" },
        .{ .before = "extern fn g() fn () void;\npub fn f() void { g()", .part = "()", .count = 1000, .after = "; }\n" },
        .{ .before = "pub fn f(a: bool) u8 { return ", .part = "if (a) ", .count = 500, .middle = "1", .after = " else 2; }\n" },
        .{ .before = "pub fn f(a: bool) void { ", .part = "if (a) ", .count = 500, .after = "{}; }\n" },
        .{ .before = "pub fn f(a: bool) void { ", .part = "while (a) ", .count = 500, .after = "{}; }\n" },
        .{ .before = "pub fn f(a: u32) void { if (a == 0) {}", .part = " else if (a == 1) {}", .count = 250, .after = " }\n" },
        .{ .before = "pub fn f(a: bool) void { ", .part = "if (a) { ", .count = 250, .closer = "}", .after = " }\n" },
        .{ .before = "", .part = "pub const S = struct { ", .count = 200, .closer = "};", .after = "\n" },
    }) |shape| {
        errdefer std.debug.print("the shape: {s}{s}\n", .{ shape.before, shape.part });
        var text: std.Io.Writer.Allocating = .init(a);
        defer text.deinit();
        try text.writer.writeAll(shape.before);
        try text.writer.splatBytesAll(shape.part, shape.count);
        try text.writer.writeAll(shape.middle);
        try text.writer.splatBytesAll(" + 1", shape.additions);
        try text.writer.splatBytesAll(shape.closer, shape.count);
        try text.writer.writeAll(shape.after);
        try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "input.zig", .data = text.written() });
        var output: std.Io.Writer.Allocating = .init(a);
        defer output.deinit();
        // What it finds is no matter here, nor whether each lowers: it ends, and says so.
        _ = try cli.execute(a, std.testing.io, &.{ "glint", "--config", config, input }, &output.writer, &quiet.writer, .{});
        try std.testing.expect(output.written().len != 0);
    }
}

test "completion help write failure is an output failure" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const result = try resultPath(a, &tmp, "result.json");
    defer a.free(result);
    var failed: std.Io.Writer = .failing;
    try std.testing.expectError(error.WriteFailed, cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "help-fails", "--help" }, &failed, &quiet.writer, .{}));
    try expectOutcome(&tmp, "output_failure");
}

test "--man writes the manual page and --completions a shell's script, each naming every option help does, and check nothing" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const result = try resultPath(a, &tmp, "result.json");
    defer a.free(result);
    const Case = struct { arguments: []const []const u8, holds: []const []const u8 };
    for ([_]Case{
        .{ .arguments = &.{"--man"}, .holds = &.{ ".TH", "User Commands", "glint " ++ glint.version, ".SH SYNOPSIS" } },
        .{ .arguments = &.{ "--completions", "bash" }, .holds = &.{"complete "} },
        .{ .arguments = &.{ "--completions", "zsh" }, .holds = &.{"#compdef glint"} },
        .{ .arguments = &.{ "--completions", "fish" }, .holds = &.{"complete -c glint"} },
        .{ .arguments = &.{ "--completions", "powershell" }, .holds = &.{"Register-ArgumentCompleter"} },
    }) |case| {
        errdefer std.debug.print("glint {s} {s}\n", .{ case.arguments[0], case.arguments[case.arguments.len - 1] });
        var output: std.Io.Writer.Allocating = .init(a);
        defer output.deinit();
        const line = try std.mem.concat(a, []const u8, &.{ &.{ "glint", "--result", result, "--run-id", "documentation" }, case.arguments });
        defer a.free(line);
        try std.testing.expectEqual(0, try cli.execute(a, std.testing.io, line, &output.writer, &quiet.writer, .{}));
        try expectOutcome(&tmp, "help");
        for (case.holds) |text| try std.testing.expect(std.mem.find(u8, output.written(), text) != null);
        // roff writes a dash as `\-`, and fish an option without its dashes.
        const plain = try std.mem.replaceOwned(u8, a, output.written(), "\\-", "-");
        defer a.free(plain);
        for ([_][]const u8{ "reviewed", "max-function-lines", "zig-lib-path", "files-from", "completions" }) |option| try std.testing.expect(std.mem.find(u8, plain, option) != null);
        // A script knows what a hidden option takes once one is typed; the page says nothing of it.
        if (case.arguments.len == 1) try std.testing.expectEqual(null, std.mem.find(u8, plain, "input-directory"));
        var failed: std.Io.Writer = .failing;
        try std.testing.expectError(error.WriteFailed, cli.execute(a, std.testing.io, line, &failed, &quiet.writer, .{}));
        try expectOutcome(&tmp, "output_failure");
    }
}

/// A run over `args`, after the program's name: its status, and what it wrote on each writer.
/// A run of `args` in a package that configures nothing: glint's own is where the tests run.
fn runLine(a: std.mem.Allocator, args: []const []const u8) !PackageRun {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "glint.json", .data = "{}" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "build.zig.zon", .data = src_manifest });
    const config = try resultPath(a, &tmp, "glint.json");
    defer a.free(config);
    const line = try std.mem.concat(a, []const u8, &.{ &.{ "glint", "--config", config }, args });
    defer a.free(line);
    return runArguments(a, line);
}

/// A package's `build.zig.zon` that ships `src`.
const src_manifest = ".{ .name = .p, .version = \"0.0.0\", .fingerprint = 0x1, .paths = .{\"src\"} }\n";

fn runArguments(a: std.mem.Allocator, line: []const []const u8) !PackageRun {
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    var problems: std.Io.Writer.Allocating = .init(a);
    defer problems.deinit();
    const status = cli.execute(a, std.testing.io, line, &output.writer, &problems.writer, .{});
    const said = try output.toOwnedSlice();
    errdefer a.free(said);
    return .{ .status = status, .output = said, .problems = try problems.toOwnedSlice() };
}

/// The line of `text` that starts with `start`.
fn lineOf(text: []const u8, start: []const u8) ![]const u8 {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| if (std.mem.startsWith(u8, line, start)) return line;
    std.debug.print("no line starts {s} in:\n{s}\n", .{ start, text });
    return error.TestUnexpectedResult;
}

test "glint's rules: --rules lists each once at the level the options give it, and checks nothing" {
    const a = std.testing.allocator;
    const plain = try runLine(a, &.{"--rules"});
    defer plain.deinit(a);
    try std.testing.expectEqual(0, try plain.status);
    try std.testing.expectEqual(std.meta.tags(glint.Rule).len, std.mem.countScalar(u8, plain.output, '\n'));
    try std.testing.expectEqualStrings("Z026  gate    ban      discarded error needs a site-written reason", try lineOf(plain.output, "Z026"));
    try std.testing.expectEqualStrings("P007  report  ban      operation Zig leaves unchecked, outside a seam", try lineOf(plain.output, "P007"));
    try std.testing.expectEqualStrings("Z043  off     hygiene  loop that leaves on its first pass", try lineOf(plain.output, "Z043"));
    try std.testing.expect(std.mem.endsWith(u8, plain.problems, "; the rules a package declares are listed with a file that imports it\n"));
    // The options beside it are the run's: a level set, a rule alone.
    const set = try runLine(a, &.{ "--rules", "--gate", "Z043", "--disable", "Z026" });
    defer set.deinit(a);
    try std.testing.expect(std.mem.startsWith(u8, try lineOf(set.output, "Z043"), "Z043  gate "));
    try std.testing.expect(std.mem.startsWith(u8, try lineOf(set.output, "Z026"), "Z026  off "));
    const alone = try runLine(a, &.{ "--rules", "--only", "D001" });
    defer alone.deinit(a);
    try std.testing.expect(std.mem.startsWith(u8, alone.problems, "glint: 1 rules at gate, 0 only reported, "));
}

test "glint's rules: a package's is listed and explained with a file that imports the package, and named as one without" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "door.zig", .data = "pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .X001, .name = \"doors\", .kind = .ban, .reads = .replaces, .default = true, .purpose = \"a door left open\" }} };\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "a.zig", .data = "pub const door = @import(\"door\");\n" });
    // A name the configuration sets is a package's as long as none was read.
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "glint.json", .data = "{\"rules\": [{\"id\": \"X001\", \"level\": \"report\"}], \"seams\": [{\"file\": \"a.zig\", \"rules\": [\"X001\"], \"reason\": \"r\"}]}" });
    const door = try resultPath(a, &tmp, "door.zig");
    defer a.free(door);
    const directory = std.Io.Dir.path.dirname(door).?; // unreachable: a file's path has a directory
    const module = try a.print("door={s}", .{door});
    defer a.free(module);
    const package = try a.print("doors={s}", .{directory});
    defer a.free(package);
    const mapped = [_][]const u8{ "--module", module, "--package", package };
    const listed = try runPackage(a, &tmp, &(mapped ++ .{"--rules"}), &.{"a.zig"});
    defer listed.deinit(a);
    try std.testing.expectEqual(0, try listed.status);
    try std.testing.expectEqualStrings("X001  report  ban      a door left open (doors)", try lineOf(listed.output, "X001"));
    const explained = try runPackage(a, &tmp, &(mapped ++ .{ "--explain", "X001" }), &.{"a.zig"});
    defer explained.deinit(a);
    try std.testing.expectEqual(0, try explained.status);
    try std.testing.expectEqualStrings(
        \\X001: a door left open
        \\
        \\Kind      ban: every site is a finding, outside a seam and without a written reason
        \\Package   doors, whose lint_rules declare it
        \\Level     report: a finding is printed and fails nothing
        \\Profiles  core report, standard report, strict gate, reviewed report
        \\
    , explained.output);
    // With no file the list is glint's own rules, and the package's is said to need one.
    const without = try runPackage(a, &tmp, &.{"--rules"}, &.{});
    defer without.deinit(a);
    try std.testing.expectEqual(0, try without.status);
    try std.testing.expectEqual(std.meta.tags(glint.Rule).len, std.mem.countScalar(u8, without.output, '\n'));
    const unread = try runPackage(a, &tmp, &.{ "--explain", "X001" }, &.{});
    defer unread.deinit(a);
    try std.testing.expectError(error.UnknownRule, unread.status);
    try std.testing.expect(std.mem.find(u8, unread.problems, "glint: `X001` is not a rule glint has of its own: one a package declares is read with a file that imports the package\n") != null);
}

test "glint's rules: --explain says a rule's row of docs/design.md, and a rule glint does not have is refused" {
    const a = std.testing.allocator;
    const explained = try runLine(a, &.{ "--explain", "Z043" });
    defer explained.deinit(a);
    try std.testing.expectEqual(0, try explained.status);
    try std.testing.expect(std.mem.startsWith(u8, explained.output,
        \\Z043: loop that leaves on its first pass
        \\
        \\Kind      hygiene: a finding only where glint is certain, and nothing said where it is not
        \\Level     off: not checked
        \\Profiles  core off, standard off, strict off, reviewed report
        \\
        \\A loop whose body ends, at its own level, in a `break` or a `return`,
    ));
    for ([_][]const []const u8{ &.{ "--explain", "Z999" }, &.{ "--rules", "--gate", "Z999" } }) |args| {
        const refused = try runLine(a, args);
        defer refused.deinit(a);
        try std.testing.expectError(error.UnknownRule, refused.status);
        try std.testing.expectEqualStrings("glint: `Z999` is not a rule glint has\n", refused.problems);
    }
    // They answer in text and change no file.
    for ([_][]const u8{ "--fix", "--format=json", "--man" }) |other| {
        const refused = try runLine(a, &.{ "--rules", other });
        defer refused.deinit(a);
        try std.testing.expectError(error.InvalidArguments, refused.status);
    }
}

test "--man beside --completions is refused, and so is a shell no script is for" {
    for ([_][]const []const u8{ &.{ "glint", "--man", "--completions", "zsh" }, &.{ "glint", "--completions", "tcsh" } }) |line| {
        var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
        defer output.deinit();
        try std.testing.expectError(error.InvalidArguments, cli.execute(std.testing.allocator, std.testing.io, line, &output.writer, &quiet.writer, .{}));
        try std.testing.expectEqual(0, output.written().len);
    }
}

test "completion retired rule selections are argument failures" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const result = try resultPath(a, &tmp, "result.json");
    defer a.free(result);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    try std.testing.expectError(error.UnknownRule, cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "removed", "--only", "Z033" }, &output.writer, &quiet.writer, .{}));
    try expectOutcome(&tmp, "argument_failure");
    try std.testing.expectError(error.InvalidArguments, cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "retired", "--compatibility" }, &output.writer, &quiet.writer, .{}));
    try expectOutcome(&tmp, "argument_failure");
}

test "a rule 0.8 removed is refused as any id glint does not have, once the packages' rules are read" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "input.zig", .data = "pub const value = 1;" });
    const input = try resultPath(a, &tmp, "input.zig");
    defer a.free(input);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    var problems: std.Io.Writer.Allocating = .init(a);
    defer problems.deinit();
    try std.testing.expectError(error.UnknownRule, cli.execute(a, std.testing.io, &.{ "glint", "--only", "A002", input }, &output.writer, &problems.writer, .{}));
    try std.testing.expectEqualStrings("glint: `A002` is not a rule glint has\n", problems.written());
    problems.clearRetainingCapacity();
    try std.testing.expectError(error.UnknownRule, cli.execute(a, std.testing.io, &.{ "glint", "--only", "Z033", input }, &output.writer, &problems.writer, .{}));
    try std.testing.expectEqualStrings("glint: `Z033` is not a rule glint has\n", problems.written());
}

test "a rule id two packages declare is refused, named with the files that declare it, and one two revisions of a package declare is one rule" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const rules = "pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .X001, .name = \"n\", .kind = .ban, .reads = .replaces, .default = true, .purpose = \"p\" }} };\n";
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "input.zig", .data = "const one = @import(\"one\");\nconst two = @import(\"two\");\npub const rules = .{ one, two };\n" });
    try tmp.dir.createDirPath(std.testing.io, "one");
    try tmp.dir.createDirPath(std.testing.io, "two");
    const manifest = ".{ .name = .pack, .version = \"0.1.0\", .fingerprint = 0x2a2a2a2a2a2a2a2a, .paths = .{\"\"} }\n";
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "one/build.zig.zon", .data = manifest });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "one/root.zig", .data = rules });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "two/build.zig.zon", .data = manifest });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "two/root.zig", .data = rules });
    const input = try resultPath(a, &tmp, "input.zig");
    defer a.free(input);
    const one = try resultPath(a, &tmp, "one/root.zig");
    defer a.free(one);
    const two = try resultPath(a, &tmp, "two/root.zig");
    defer a.free(two);
    const first = try std.mem.concat(a, u8, &.{ "one=", one });
    defer a.free(first);
    const second = try std.mem.concat(a, u8, &.{ "two=", two });
    defer a.free(second);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    var problems: std.Io.Writer.Allocating = .init(a);
    defer problems.deinit();
    const line: []const []const u8 = &.{ "glint", "--module", first, "--module", second, input };
    // Two revisions of one package, then two packages.
    try std.testing.expectEqual(@as(u8, 0), try cli.execute(a, std.testing.io, line, &output.writer, &problems.writer, .{}));
    problems.clearRetainingCapacity();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "two/build.zig.zon", .data = ".{ .name = .other, .version = \"0.1.0\", .fingerprint = 0x3b3b3b3b3b3b3b3b, .paths = .{\"\"} }\n" });
    try std.testing.expectError(error.InvalidSelection, cli.execute(a, std.testing.io, line, &output.writer, &problems.writer, .{}));
    try std.testing.expect(std.mem.startsWith(u8, problems.written(), no_manifest ++ "glint: `X001` is declared by two packages, in "));
    for ([_][]const u8{ one, two }) |path| try std.testing.expect(std.mem.find(u8, problems.written(), path) != null);
}

test "G2 completion rejects incomplete analysis despite every finding being allowed" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const a = std.testing.allocator;
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "input.zig", .data = ignore ++ "Z012 -- intentionally inference-only factory\npub fn make() Unknown { return .{}; }" });
    const input = try tmp.dir.realPathFileAlloc(std.testing.io, "input.zig", a);
    defer a.free(input);
    const result = try std.Io.Dir.path.join(a, &.{ input[0 .. input.len - 9], "result.json" });
    defer a.free(result);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    const status = try cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "incomplete-allowed", "--only", "Z012", "--gate", "Z012", input }, &output.writer, &quiet.writer, .{});
    try std.testing.expectEqual(@as(u8, 2), status); // safe: incomplete analysis uses the failure exit class.
    const receipt = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, result, a, .limited(4096));
    defer a.free(receipt);
    try std.testing.expect(!try glint.Completion.verify(a, receipt, "incomplete-allowed", status, output.written()));
    try std.testing.expect(std.mem.find(u8, receipt, "analysis_incomplete") != null);
}

test "a package directory names its files' package, the innermost one winning" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const source = "extern \"c\" fn fsync(fd: c_int) c_int;\npub fn f() void { _ = fsync(0); }\n";
    try tmp.dir.createDirPath(std.testing.io, "owner/inner");
    try tmp.dir.createDirPath(std.testing.io, "other");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "owner/a.zig", .data = source });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "owner/inner/b.zig", .data = source });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "other/c.zig", .data = source });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "config.json", .data =
        \\{"profile": "none", "rules": [{"id": "P006", "level": "gate"}],
        \\ "disallowed": [{"declaration": "fsync", "reason": "durability belongs to airlock", "replacement": "airlock.syncFile", "owners": ["airlock"]}]}
    });
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", a);
    defer a.free(root);
    const paths = [_][]const u8{ "config.json", "owner", "owner/inner", "owner/a.zig", "owner/inner/b.zig", "other/c.zig" };
    var joined: [paths.len][]const u8 = undefined;
    for (paths, &joined) |path, *out| out.* = try std.Io.Dir.path.join(a, &.{ root, path });
    defer for (joined) |path| a.free(path);
    const owner = try std.mem.concat(a, u8, &.{ "airlock=", joined[1] });
    defer a.free(owner);
    const inner = try std.mem.concat(a, u8, &.{ "nested=", joined[2] });
    defer a.free(inner);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    const status = try cli.execute(a, std.testing.io, &.{ "glint", "--config", joined[0], "--package", owner, "--package", inner, joined[3], joined[4], joined[5] }, &output.writer, &quiet.writer, .{});
    try std.testing.expectEqual(@as(u8, 1), status); // safe: findings exit.
    try std.testing.expectEqual(null, std.mem.find(u8, output.written(), "a.zig:2"));
    try std.testing.expect(std.mem.find(u8, output.written(), "b.zig:2") != null);
    try std.testing.expect(std.mem.find(u8, output.written(), "c.zig:2") != null);
    try std.testing.expectError(error.InvalidPackage, cli.execute(a, std.testing.io, &.{ "glint", "--package", "=dir", joined[3] }, &output.writer, &quiet.writer, .{}));
}

test "a build script reads a module's name as the build runner binds it: a dependency no mapping gives, never the program's module" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const call = "const lib = @import(\"lib\");\npub fn f() void { _ = lib.fsync(0); }\n";
    try tmp.dir.createDirPath(std.testing.io, "app/src");
    try tmp.dir.createDirPath(std.testing.io, "app/build");
    try tmp.dir.createDirPath(std.testing.io, "lib");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "app/build.zig.zon", .data = ".{ .name = .app, .version = \"0.0.0\" }\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "app/build.zig", .data = "const helper = @import(\"build/helper.zig\");\nconst lib = @import(\"lib\");\npub fn build() void { _ = lib.fsync(0); helper.f(); }\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "app/build/helper.zig", .data = call });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "app/src/main.zig", .data = call });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "lib/root.zig", .data = "pub extern \"c\" fn fsync(fd: c_int) c_int;\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "lib/build.zig", .data = "pub fn fsync(fd: c_int) c_int {\n    return fd;\n}\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "config.json", .data =
        \\{"profile": "none", "rules": [{"id": "P006", "level": "gate"}],
        \\ "disallowed": [{"declaration": "fsync", "reason": "durability belongs to airlock", "replacement": "airlock.syncFile", "owners": ["airlock"]}]}
    });
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", a);
    defer a.free(root);
    const paths = [_][]const u8{ "config.json", "lib/root.zig", "app/build.zig", "app/build/helper.zig", "app/src/main.zig", "lib/build.zig" };
    var joined: [paths.len][]const u8 = undefined;
    for (paths, &joined) |path, *out| out.* = try std.Io.Dir.path.join(a, &.{ root, path });
    defer for (joined) |path| a.free(path);
    const module = try std.mem.concat(a, u8, &.{ "lib=", joined[1] });
    defer a.free(module);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    const status = try cli.execute(a, std.testing.io, &.{ "glint", "--config", joined[0], "--module", module, joined[2], joined[3], joined[4] }, &output.writer, &quiet.writer, .{});
    // The program's call reaches the library's `fsync`; the build runner's `lib` is the
    // dependency's build script, which no mapping gives: glint reads nothing there and says so.
    try std.testing.expectEqual(@as(u8, 2), status); // safe: an incomplete run exits 2.
    try std.testing.expect(std.mem.find(u8, output.written(), "main.zig:2") != null);
    try std.testing.expectEqual(null, std.mem.find(u8, output.written(), "build.zig:3:24: P006: disallowed"));
    try std.testing.expectEqual(null, std.mem.find(u8, output.written(), "helper.zig:2:24: P006: disallowed"));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, output.written(), "(missing_mapping)"));
    // With the dependency's build script named, the build runner's `lib.fsync` is its own: no
    // ban's, and read.
    const script = try std.mem.concat(a, u8, &.{ "lib=", joined[5] });
    defer a.free(script);
    var mapped: std.Io.Writer.Allocating = .init(a);
    defer mapped.deinit();
    const complete = try cli.execute(a, std.testing.io, &.{ "glint", "--config", joined[0], "--module", module, "--build-module", script, joined[2], joined[3], joined[4] }, &mapped.writer, &quiet.writer, .{});
    try std.testing.expectEqual(@as(u8, 1), complete); // safe: findings exit.
    try std.testing.expect(std.mem.find(u8, mapped.written(), "main.zig:2") != null);
    try std.testing.expectEqual(null, std.mem.find(u8, mapped.written(), "build.zig:3"));
    try std.testing.expectEqual(null, std.mem.find(u8, mapped.written(), "helper.zig:2"));
    try std.testing.expectEqual(null, std.mem.find(u8, mapped.written(), "missing_mapping"));
}

test "a module name given several roots reaches each, as modules that bind it apart do" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(std.testing.io, "lib");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "lib/root.zig", .data = "pub const other = 1;\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "lib/bench.zig", .data = "pub extern \"c\" fn fsync(fd: c_int) c_int;\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "main.zig", .data = "const lib = @import(\"lib\");\npub fn f() void { _ = lib.fsync(0); }\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "config.json", .data =
        \\{"profile": "none", "rules": [{"id": "P006", "level": "gate"}],
        \\ "disallowed": [{"declaration": "fsync", "reason": "durability belongs to airlock", "replacement": "airlock.syncFile", "owners": ["airlock"]}]}
    });
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", a);
    defer a.free(root);
    const paths = [_][]const u8{ "config.json", "lib/root.zig", "lib/bench.zig", "main.zig" };
    var joined: [paths.len][]const u8 = undefined;
    for (paths, &joined) |path, *out| out.* = try std.Io.Dir.path.join(a, &.{ root, path });
    defer for (joined) |path| a.free(path);
    const library = try std.mem.concat(a, u8, &.{ "lib=", joined[1] });
    defer a.free(library);
    const bench = try std.mem.concat(a, u8, &.{ "lib=", joined[2] });
    defer a.free(bench);
    // The library's root alone declares no `fsync`: a call Zig refuses there reaches nothing.
    var alone: std.Io.Writer.Allocating = .init(a);
    defer alone.deinit();
    try std.testing.expectEqual(@as(u8, 0), try cli.execute(a, std.testing.io, &.{ "glint", "--config", joined[0], "--module", library, joined[3] }, &alone.writer, &quiet.writer, .{}));
    // With the module that binds the name apart, the call reaches its `fsync`.
    var both: std.Io.Writer.Allocating = .init(a);
    defer both.deinit();
    try std.testing.expectEqual(@as(u8, 1), try cli.execute(a, std.testing.io, &.{ "glint", "--config", joined[0], "--module", library, "--module", bench, joined[3] }, &both.writer, &quiet.writer, .{})); // safe: findings exit.
    try std.testing.expect(std.mem.find(u8, both.written(), "main.zig:2") != null);
}

test "--only beside --config runs only its rules, under the configuration's options and never its rules" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "b.zig", .data = "" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "a.zig", .data = "const unused = @import(\"b.zig\");\nextern \"c\" fn fsync(fd: c_int) c_int;\npub fn f() void {\n    _ = fsync(0);\n}\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "config.json", .data =
        \\{"profile": "reviewed", "rules": [{"id": "Z013", "level": "gate"}],
        \\ "disallowed": [{"declaration": "fsync", "reason": "durability belongs to airlock", "replacement": "airlock.syncFile", "owners": ["airlock"]}]}
    });
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", a);
    defer a.free(root);
    const file = try std.Io.Dir.path.join(a, &.{ root, "a.zig" });
    defer a.free(file);
    const config = try std.Io.Dir.path.join(a, &.{ root, "config.json" });
    defer a.free(config);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    const status = try cli.execute(a, std.testing.io, &.{ "glint", "--only", "P006", "--config", config, file }, &output.writer, &quiet.writer, .{});
    try std.testing.expectEqual(@as(u8, 1), status); // safe: findings exit.
    try std.testing.expect(std.mem.find(u8, output.written(), "P006: ") != null);
    try std.testing.expectEqual(null, std.mem.find(u8, output.written(), "Z013"));
    // Without the configuration P006 has no declaration to keep out.
    output.clearRetainingCapacity();
    try std.testing.expectEqual(@as(u8, 0), try cli.execute(a, std.testing.io, &.{ "glint", "--only", "P006", file }, &output.writer, &quiet.writer, .{}));
    try std.testing.expectEqual(null, std.mem.find(u8, output.written(), "P006: "));
}

/// A run over files of a package at `tmp`, by its `glint.json`: its status, and what it said on each
/// writer.
const PackageRun = struct {
    status: anyerror!u8,
    output: []u8,
    problems: []u8,

    fn deinit(self: PackageRun, a: std.mem.Allocator) void {
        a.free(self.output);
        a.free(self.problems);
    }
};
fn runPackage(a: std.mem.Allocator, tmp: *std.testing.TmpDir, options: []const []const u8, files: []const []const u8) !PackageRun {
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", a);
    defer a.free(root);
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    var args: std.ArrayList([]const u8) = .empty;
    try args.appendSlice(arena.allocator(), &.{ "glint", "--config", try std.Io.Dir.path.join(arena.allocator(), &.{ root, "glint.json" }) });
    try args.appendSlice(arena.allocator(), options);
    for (files) |file| try args.append(arena.allocator(), try std.Io.Dir.path.join(arena.allocator(), &.{ root, file }));
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    var problems: std.Io.Writer.Allocating = .init(a);
    defer problems.deinit();
    const status = cli.execute(a, std.testing.io, args.items, &output.writer, &problems.writer, .{});
    const said = try output.toOwnedSlice();
    errdefer a.free(said);
    return .{ .status = status, .output = said, .problems = try problems.toOwnedSlice() };
}

/// One P007 site, which no type decides.
const unchecked = "pub fn f() void {\n    asm volatile (\"nop\");\n}\n";
const strict = "{\"profile\": \"strict\"}";

test "a ban holds what the manifest ships; with no manifest it holds every file, said once; a manifest that cannot be read ends the run" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(std.testing.io, "src");
    try tmp.dir.createDirPath(std.testing.io, "bench");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "glint.json", .data = strict });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/a.zig", .data = unchecked });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "bench/b.zig", .data = unchecked });
    const files: []const []const u8 = &.{ "src/a.zig", "bench/b.zig" };
    const alone = try runPackage(a, &tmp, &.{}, files);
    defer alone.deinit(a);
    try std.testing.expectEqual(@as(u8, 1), try alone.status);
    try std.testing.expect(std.mem.find(u8, alone.output, "a.zig:2") != null);
    try std.testing.expect(std.mem.find(u8, alone.output, "b.zig:2") != null);
    try std.testing.expectEqualStrings(no_manifest, alone.problems);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "build.zig.zon", .data = ".{ .name = .p, .version = \"0.0.0\", .paths = .{\"src\"} }\n" });
    const shipped = try runPackage(a, &tmp, &.{}, files);
    defer shipped.deinit(a);
    try std.testing.expectEqual(@as(u8, 1), try shipped.status);
    try std.testing.expect(std.mem.find(u8, shipped.output, "a.zig:2") != null);
    try std.testing.expectEqual(null, std.mem.find(u8, shipped.output, "b.zig:2"));
    try std.testing.expectEqualStrings("", shipped.problems);
    // A rule the command line names holds in every file given.
    const named = try runPackage(a, &tmp, &.{ "--only", "P007" }, &.{"bench/b.zig"});
    defer named.deinit(a);
    try std.testing.expectEqual(@as(u8, 1), try named.status);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "build.zig.zon", .data = ".{ .name = .p, .paths = " });
    const broken = try runPackage(a, &tmp, &.{}, files);
    defer broken.deinit(a);
    try std.testing.expectError(error.InvalidConfiguration, broken.status);
    try std.testing.expect(std.mem.startsWith(u8, broken.problems, "glint: build.zig.zon: "));
}

/// A run of `options` on `path` of the package in `tmp`, with no `--config`.
fn runIn(a: std.mem.Allocator, tmp: *std.testing.TmpDir, path: []const u8, given: []const []const u8) !PackageRun {
    const at = try resultPath(a, tmp, path);
    defer a.free(at);
    const line = try std.mem.concat(a, []const u8, &.{ &.{"glint"}, given, &.{at} });
    defer a.free(line);
    return runArguments(a, line);
}

/// A package whose `src/b.zig` holds an unchecked operation and whose `src/a.zig` imports it.
fn writePackage(tmp: *std.testing.TmpDir, document: []const u8) !void {
    for ([_][]const u8{ "src/part", "loose" }) |directory| try tmp.dir.createDirPath(std.testing.io, directory);
    for ([_][2][]const u8{
        .{ "glint.json", document },
        .{ "build.zig.zon", src_manifest },
        .{ "src/a.zig", "pub const b = @import(\"part/b.zig\");\n" },
        .{ "src/part/b.zig", unchecked },
        .{ "loose/c.zig", unchecked },
    }) |file| try tmp.dir.writeFile(std.testing.io, .{ .sub_path = file[0], .data = file[1] });
}

test "package files: a package's directory is checked by its own glint.json, with nothing said where nothing was missed" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writePackage(&tmp, strict);
    const whole = try runIn(a, &tmp, ".", &.{});
    defer whole.deinit(a);
    try std.testing.expectEqual(1, try whole.status);
    try std.testing.expect(std.mem.find(u8, whole.output, "b.zig:2") != null);
    // `loose` is not of the package's lint.
    try std.testing.expectEqual(null, std.mem.find(u8, whole.output, "c.zig"));
    try std.testing.expectEqualStrings("", whole.problems);
    // `--config` still names another, and `--reviewed` reads none: the ban is then reported alone.
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "other.json", .data = "{\"profile\": \"none\"}" });
    const other = try resultPath(a, &tmp, "other.json");
    defer a.free(other);
    for ([_][]const []const u8{ &.{ "--config", other }, &.{"--reviewed"} }) |given| {
        const passed = try runIn(a, &tmp, ".", given);
        defer passed.deinit(a);
        try std.testing.expectEqual(0, try passed.status);
    }
    // A clean package leaves both outputs without a word on what was not seen.
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/part/b.zig", .data = "pub const x = 1;\n" });
    const clean = try runIn(a, &tmp, ".", &.{});
    defer clean.deinit(a);
    try std.testing.expectEqual(0, try clean.status);
    try std.testing.expectEqualStrings("", clean.problems);
}

test "package files: a file and a directory in a package are held to its glint.json, and its other files' seams are not called stale" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writePackage(&tmp, "{\"profile\": \"strict\", \"rules\": [{\"id\": \"X009\", \"level\": \"gate\"}], \"seams\": [{\"file\": \"src/a.zig\", \"rules\": [\"P007\"], \"reason\": \"r\"}]}");
    // P007 is at gate by the package's profile, and reported by `standard`. A file alone reads not every
    // package the lint reads, so the rule it does not know is let stand.
    const file = try runIn(a, &tmp, "src/part/b.zig", &.{});
    defer file.deinit(a);
    try std.testing.expectEqual(1, try file.status);
    try std.testing.expectEqual(null, std.mem.find(u8, file.output, "stale"));
    // A directory reads all of them: no package declares it.
    const refused = try runIn(a, &tmp, "src", &.{});
    defer refused.deinit(a);
    try std.testing.expectError(error.InvalidConfiguration, refused.status);
    try std.testing.expect(std.mem.find(u8, refused.problems, "X009") != null);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "glint.json", .data = "{\"profile\": \"strict\", \"seams\": [{\"file\": \"src/a.zig\", \"rules\": [\"P007\"], \"reason\": \"r\"}]}" });
    const part = try runIn(a, &tmp, "src/part", &.{});
    defer part.deinit(a);
    try std.testing.expectEqual(1, try part.status);
    try std.testing.expectEqual(null, std.mem.find(u8, part.output, "stale"));
    try std.testing.expectEqualStrings("", part.problems);
    const whole = try runIn(a, &tmp, ".", &.{});
    defer whole.deinit(a);
    try std.testing.expect(std.mem.find(u8, whole.output, "(stale: it holds no site)") != null);
    // What the lint does not check is refused by name, not passed.
    const loose = try runIn(a, &tmp, "loose", &.{});
    defer loose.deinit(a);
    try std.testing.expectError(error.InvalidArguments, loose.status);
    try std.testing.expect(std.mem.find(u8, loose.problems, "holds no Zig file the package's lint checks") != null);
}

test "package files: a directory is the files below it however its path is written, each named with / between its parts" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writePackage(&tmp, strict);
    // A directory whose name begins with the other's.
    try tmp.dir.createDirPath(std.testing.io, "src/parts/deep");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/parts/deep/d.zig", .data = unchecked });
    const cwd = try std.Io.Dir.cwd().realPathFileAlloc(std.testing.io, ".", a);
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", a);
    const below = try std.Io.Dir.path.relativeAlloc(a, cwd, null, cwd, root);
    // From the working directory and whole, with the separators a person writes: `/` on every system.
    var written: std.ArrayList([2][]const u8) = .empty;
    for ([_][]const u8{ below, try a.print("./{s}", .{below}), root }) |base| for ([_][2][]const u8{
        .{ "src/part", "src/part/b.zig" },
        .{ "src/part/", "src/part/b.zig" },
        .{ "./src/part", "src/part/b.zig" },
        .{ "src/parts/../part", "src/part/b.zig" },
        .{ "src/parts", "src/parts/deep/d.zig" },
        .{ "src/parts/deep/", "src/parts/deep/d.zig" },
    }) |each| {
        const path = try a.print("{s}/{s}", .{ base, each[0] });
        if (std.Io.Dir.path.sep == '\\') {
            const slashes = try a.dupe(u8, path);
            std.mem.replaceScalar(u8, slashes, '\\', '/');
            std.mem.replaceScalar(u8, path, '/', '\\');
            try written.append(a, .{ slashes, each[1] });
        }
        try written.append(a, .{ path, each[1] });
    };
    for (written.items) |each| {
        const path, const holds = each;
        errdefer std.debug.print("glint {s}\n", .{path});
        for ([_][2][]const u8{ .{ "text", ":2:" }, .{ "json", "\",\"span\"" }, .{ "sarif", "\"},\"region\"" } }) |form| {
            const run = try runArguments(a, &.{ "glint", "--format", form[0], path });
            errdefer std.debug.print("{s}\n{s}\n", .{ run.output, run.problems });
            try std.testing.expectEqual(1, try run.status);
            try std.testing.expectEqualStrings("", run.problems);
            try std.testing.expectEqual(1, std.mem.count(u8, run.output, try a.print("/{s}{s}", .{ holds, form[1] })));
            const other = if (std.mem.endsWith(u8, holds, "b.zig")) "d.zig" else "b.zig";
            try std.testing.expectEqual(null, std.mem.find(u8, run.output, other));
        }
    }
}

test "package files: what only the build maps is left out and named, in text, JSON and SARIF, and fails nothing" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writePackage(&tmp, "{\"profile\": \"strict\", \"rules\": [{\"id\": \"X001\", \"level\": \"gate\"}], \"disallowed\": [{\"source\": \"door\", \"declaration\": \"open\", \"reason\": \"r\", \"replacement\": \"shut\"}], \"seams\": [{\"file\": \"src/a.zig\", \"rules\": [\"P007\"], \"reason\": \"r\"}]}");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/part/b.zig", .data = "const door = @import(\"door\");\npub fn f() void {\n    door.open(); " ++ ignore ++ "X002 -- the package's rule\n}\n" });
    const text = try runIn(a, &tmp, ".", &.{});
    defer text.deinit(a);
    try std.testing.expectEqual(0, try text.status);
    try std.testing.expectEqualStrings(
        \\glint: this is not the package's whole lint, which its build's lint step runs. Not seen here:
        \\  modules the build maps (--module NAME=FILE gives one): door
        \\  rules named here that those modules may declare: X001, X002
        \\
    , text.problems);
    // The seam may hold what was not read.
    try std.testing.expectEqual(null, std.mem.find(u8, text.output, "stale"));
    const missed = "{\"modules\":[\"door\"],\"rules\":[\"X001\",\"X002\"]}";
    for ([_][2][]const u8{ .{ "json", "\"not_seen\":" ++ missed }, .{ "sarif", "\"notSeen\":" ++ missed } }) |form| {
        const run = try runIn(a, &tmp, ".", &.{ "--format", form[0] });
        defer run.deinit(a);
        try std.testing.expectEqual(0, try run.status);
        try std.testing.expect(std.mem.find(u8, run.output, form[1]) != null);
    }
    // Given the module, the run is refused what it was let pass: a name nobody declares.
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "door.zig", .data = "pub fn open() void {}\n" });
    const door = try resultPath(a, &tmp, "door.zig");
    defer a.free(door);
    const module = try a.print("door={s}", .{door});
    defer a.free(module);
    const mapped = try runIn(a, &tmp, ".", &.{ "--module", module });
    defer mapped.deinit(a);
    try std.testing.expectError(error.InvalidConfiguration, mapped.status);
}

test "package files: std with no library to read it from ends a run on a directory, saying what to give" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writePackage(&tmp, strict);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/part/b.zig", .data = "pub const std = @import(\"std\");\n" });
    const run = try runIn(a, &tmp, ".", &.{});
    defer run.deinit(a);
    try std.testing.expectError(error.FileNotFound, run.status);
    try std.testing.expect(std.mem.startsWith(u8, run.problems, "glint: Zig's library is not found"));
}

/// `strict`, with a file of known findings.
const knowing = "{\"profile\": \"strict\", \"known\": \"known.json\"}";

fn expectRun(run: PackageRun, status: u8, output_has: []const u8, problems_have: []const u8) !void {
    defer run.deinit(std.testing.allocator);
    errdefer std.debug.print("output:\n{s}\nproblems:\n{s}\n", .{ run.output, run.problems });
    try std.testing.expectEqual(status, try run.status);
    try std.testing.expect(std.mem.find(u8, run.output, output_has) != null);
    try std.testing.expect(std.mem.find(u8, run.problems, problems_have) != null);
}

test "known findings: --write-known makes the file once, what it holds fails nothing, and a line of it moves with its code" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writePackage(&tmp, knowing);
    // The configuration names the file, and there is none yet.
    const absent = try runIn(a, &tmp, ".", &.{});
    defer absent.deinit(a);
    try std.testing.expectError(error.InvalidConfiguration, absent.status);
    try std.testing.expect(std.mem.find(u8, absent.problems, "`--write-known` makes it") != null);
    try expectRun(try runIn(a, &tmp, ".", &.{"--write-known"}), 0, "P007: ", "these fail nothing from the next run on: P007 1\n");
    const made = try tmp.dir.readFileAlloc(io, "known.json", a, .limited(4096));
    defer a.free(made);
    try std.testing.expectEqualStrings(
        \\{
        \\  "findings": [
        \\    {"rule": "P007", "file": "src/part/b.zig", "code": "asm volatile (\"nop\");"}
        \\  ]
        \\}
        \\
    , made);
    const again = try runIn(a, &tmp, ".", &.{"--write-known"});
    defer again.deinit(a);
    try std.testing.expectError(error.InvalidConfiguration, again.status);
    const held = "known: findings held, which fail nothing: P007 1\n";
    const passed = try runIn(a, &tmp, ".", &.{});
    defer passed.deinit(a);
    try std.testing.expectEqual(0, try passed.status);
    try std.testing.expect(std.mem.endsWith(u8, passed.output, held));
    try std.testing.expectEqual(null, std.mem.find(u8, passed.output, "b.zig:"));
    try expectRun(try runIn(a, &tmp, ".", &.{ "--format", "json" }), 0, "\"known\":{\"held\":[{\"name\":\"P007\",\"sites\":1}],\"over\":[],\"gone\":[]}", "");
    try tmp.dir.writeFile(io, .{ .sub_path = "src/part/b.zig", .data = "/// Lines above.\npub const x = 1;\npub fn f() void {\n        asm volatile (\"nop\");\n}\n" });
    try expectRun(try runIn(a, &tmp, ".", &.{}), 0, held, "");
    // A rule asked for by name gives its every finding, and a file that holds none of them says nothing.
    try expectRun(try runIn(a, &tmp, ".", &.{ "--only", "P007" }), 1, "b.zig:4", "");
    const other = try runIn(a, &tmp, "src/a.zig", &.{});
    defer other.deinit(a);
    try std.testing.expectEqual(0, try other.status);
    try std.testing.expectEqual(null, std.mem.find(u8, other.output, "known:"));
}

test "known findings: one more on the same line of code fails with every place named, and one that is gone fails until --fix takes it out" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writePackage(&tmp, knowing);
    try tmp.dir.writeFile(io, .{ .sub_path = "known.json", .data = "{\"findings\": [{\"rule\": \"P007\", \"file\": \"src/part/b.zig\", \"code\": \"asm volatile (\\\"nop\\\");\"}]}" });
    try tmp.dir.writeFile(io, .{ .sub_path = "src/part/b.zig", .data = unchecked ++ "pub fn g() void {\n    asm volatile (\"nop\");\n}\n" });
    const more = try runIn(a, &tmp, ".", &.{});
    defer more.deinit(a);
    try std.testing.expectEqual(1, try more.status);
    for ([_][]const u8{ "b.zig:2:", "b.zig:5:", "known: src/part/b.zig: P007: 1 known of `asm volatile (\"nop\");`, and 2 are here, at lines 2, 5: which is new cannot be told, so none is held\n" }) |part| try std.testing.expect(std.mem.find(u8, more.output, part) != null);
    // Fewer than the entry counts.
    try tmp.dir.writeFile(io, .{ .sub_path = "known.json", .data = "{\"findings\": [{\"rule\": \"P007\", \"file\": \"src/part/b.zig\", \"code\": \"asm volatile (\\\"nop\\\");\", \"count\": 3}]}" });
    try expectRun(try runIn(a, &tmp, ".", &.{}), 2, "3 known of `asm volatile (\"nop\");`, and 2 are here: take the rest out", "");
    try expectRun(try runIn(a, &tmp, ".", &.{"--fix"}), 2, "known: ", "1 entries that hold no longer are out of it\n");
    try expectRun(try runIn(a, &tmp, ".", &.{}), 0, "known: findings held, which fail nothing: P007 2\n", "");
    // The whole file gone: a run on another of the package's files knows it too.
    try tmp.dir.writeFile(io, .{ .sub_path = "src/a.zig", .data = "pub const x = 1;\n" });
    try tmp.dir.deleteFile(io, "src/part/b.zig");
    try expectRun(try runIn(a, &tmp, "src/a.zig", &.{}), 2, "2 known of", "");
    try expectRun(try runIn(a, &tmp, ".", &.{"--fix"}), 2, "", "it holds none now, so remove it and `known`\n");
    try expectRun(try runIn(a, &tmp, ".", &.{}), 0, "", "");
}

test "known findings: an entry of a site the run leaves undecided is not called gone" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writePackage(&tmp, "{\"profile\": \"strict\", \"known\": \"known.json\", \"rules\": [{\"id\": \"Z039\", \"level\": \"gate\"}]}");
    // Whether `n` is unsigned is the compiler's to say, and nothing is compiled.
    try tmp.dir.writeFile(io, .{ .sub_path = "src/part/b.zig", .data = "const Count = usize;\npub fn f(n: Count) bool {\n    return n < 0;\n}\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "known.json", .data = "{\"findings\": [{\"rule\": \"Z039\", \"file\": \"src/part/b.zig\", \"code\": \"return n < 0;\"}]}" });
    const run = try runIn(a, &tmp, ".", &.{});
    defer run.deinit(a);
    try std.testing.expectEqual(0, try run.status);
    try std.testing.expect(std.mem.find(u8, run.output, "not reached: ") != null);
    try std.testing.expectEqual(null, std.mem.find(u8, run.output, "known:"));
}

/// How many lines of `output` begin with `id` and name a place in `file`.
fn countSites(output: []const u8, id: []const u8, file: []const u8) usize {
    var count: usize = 0;
    var lines = std.mem.splitScalar(u8, output, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, id) and std.mem.find(u8, line, file) != null) count += 1;
    }
    return count;
}

test "a program that uses one type of a package passes over what the package replaces, told of each ban in one line, until it asks to be held to it" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    for ([_][]const u8{ "lib/std", "guards" }) |directory| try tmp.dir.createDirPath(std.testing.io, directory);
    const program = "const std = @import(\"std\");\nconst guards = @import(\"guards\");\npub const Held = struct { a: std.Io.Mutex, b: std.Io.Mutex, lock: guards.Lock };\n";
    for ([_][2][]const u8{
        .{ "build.zig.zon", ".{ .name = .p, .version = \"0.0.0\", .paths = .{\"\"} }\n" },
        .{ "lib/std/std.zig", "pub const Io = struct { pub const Mutex = struct { state: u32 }; };\npub const debug = struct { pub fn print(comptime format: []const u8, args: anytype) void { _ = format; _ = args; } };\n" },
        .{
            "guards/root.zig",
            \\const std = @import("std");
            \\pub const Lock = struct { guards_n: u32, pub const init: Lock = .{ .guards_n = 0 }; };
            \\pub const lint_rules = .{
            \\    .version = 2,
            \\    .rules = .{
            \\        .{ .id = .X001, .name = "internals", .kind = .ban, .reads = .governed, .default = true, .purpose = "a lock's own state" },
            \\        .{ .id = .X002, .name = "locks", .kind = .ban, .reads = .replaces, .default = true, .purpose = "a lock of std's" },
            \\    },
            \\    .governed = .{.{ .type = Lock, .internal = .{.guards_n} }},
            \\    .replaces = .{.{ .rule = .X002, .decl = std.Io.Mutex, .with = .{Lock}, .why = "w" }},
            \\};
            \\
        },
        .{ "uses.zig", program },
        .{ "touches.zig", program ++ "pub const made = guards.Lock{ .guards_n = 1 };\n" },
    }) |file| try tmp.dir.writeFile(std.testing.io, .{ .sub_path = file[0], .data = file[1] });
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", arena.allocator());
    const mapped = [_][]const u8{
        try arena.allocator().print("--zig-lib-path={s}/lib", .{root}),
        "--module",
        try arena.allocator().print("guards={s}/guards/root.zig", .{root}),
        "--package",
        try arena.allocator().print("guards={s}/guards", .{root}),
    };
    const line = "X002: 2 sites, only reported: a lock of std's (`--only X002` shows each)\n";
    const asked = "{\"rules\": [{\"id\": \"guards\", \"level\": \"gate\"}]}";
    const apart = "{\"rules\": [{\"id\": \"X002\", \"level\": \"off\"}, {\"id\": \"guards\", \"level\": \"gate\"}]}";
    // The document, the options, the file, the exit code, whether the one line is there, and how many
    // findings of each ban are given one by one.
    for ([_]struct { []const u8, []const []const u8, []const u8, u8, bool, [2]usize }{
        .{ "{}", &.{}, "uses.zig", 0, true, .{ 0, 0 } },
        .{ "{\"profile\": \"core\"}", &.{}, "uses.zig", 0, true, .{ 0, 0 } },
        .{ "{}", &.{ "--format", "line" }, "uses.zig", 0, false, .{ 0, 2 } },
        .{ "{}", &.{ "--only", "X002" }, "uses.zig", 1, false, .{ 0, 2 } },
        .{ "{}", &.{ "--gate", "X002" }, "uses.zig", 1, false, .{ 0, 2 } },
        .{ "{}", &.{ "--report", "X002" }, "uses.zig", 0, false, .{ 0, 2 } },
        .{ "{}", &.{ "--report", "X001" }, "uses.zig", 0, true, .{ 0, 0 } },
        .{ strict, &.{}, "uses.zig", 1, false, .{ 0, 2 } },
        .{ asked, &.{}, "uses.zig", 1, false, .{ 0, 2 } },
        .{ apart, &.{}, "uses.zig", 0, false, .{ 0, 0 } },
        .{ "{}", &.{}, "touches.zig", 1, true, .{ 1, 0 } },
        .{ strict, &.{}, "touches.zig", 1, false, .{ 1, 2 } },
        .{ asked, &.{}, "touches.zig", 1, false, .{ 1, 2 } },
    }) |case| {
        try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "glint.json", .data = case[0] });
        const options = try std.mem.concat(arena.allocator(), []const u8, &.{ &mapped, case[1] });
        const run = try runPackage(a, &tmp, options, &.{case[2]});
        defer run.deinit(a);
        errdefer std.debug.print("{s} {s}\n{s}{s}", .{ case[0], case[2], run.output, run.problems });
        try std.testing.expectEqual(case[3], try run.status);
        try std.testing.expectEqual(case[4], std.mem.find(u8, run.output, line) != null);
        try std.testing.expectEqual(case[5], [2]usize{ countSites(run.output, "X001: ", case[2]), countSites(run.output, "X002: ", case[2]) });
    }
}

test "a finding only reported is printed as that and exits 0; one at gate exits 1" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "a.zig", .data = unchecked });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "build.zig.zon", .data = ".{ .name = .p, .version = \"0.0.0\", .paths = .{\"\"} }\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "glint.json", .data = "{}" });
    const reported = try runPackage(a, &tmp, &.{}, &.{"a.zig"});
    defer reported.deinit(a);
    try std.testing.expectEqual(@as(u8, 0), try reported.status);
    try std.testing.expect(std.mem.find(u8, reported.output, "P007: ") != null);
    try std.testing.expect(std.mem.find(u8, reported.output, " (report)\n") != null);
    const gated = try runPackage(a, &tmp, &.{ "--gate", "P007" }, &.{"a.zig"});
    defer gated.deinit(a);
    try std.testing.expectEqual(@as(u8, 1), try gated.status);
}

test "source line: text shows each finding's with its place marked, line is one line a finding, and colour comes only where asked, in text alone" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "b.zig", .data = "" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "a.zig", .data = "pub fn f() void {\n\tg() catch {};\n}\nfn g() !void {}\nconst unused = @import(\"b.zig\");\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "glint.json", .data = "{\"profile\": \"none\", \"rules\": [{\"id\": \"Z026\", \"level\": \"gate\"}, {\"id\": \"Z013\", \"level\": \"report\"}]}" });
    const directory = try tmp.dir.realPathFileAlloc(std.testing.io, ".", a);
    defer a.free(directory);
    const text = try runPackage(a, &tmp, &.{}, &.{"a.zig"});
    defer text.deinit(a);
    try std.testing.expectEqual(1, try text.status);
    const line = try runPackage(a, &tmp, &.{ "--format", "line" }, &.{"a.zig"});
    defer line.deinit(a);
    try std.testing.expectEqual(1, try line.status);
    // The one-line form is the other without its lines of source, which start with spaces.
    var bare: std.ArrayList(u8) = .empty;
    defer bare.deinit(a);
    var lines = std.mem.splitScalar(u8, std.mem.cutSuffix(u8, text.output, "\n").?, '\n'); // unreachable: the run has findings
    var shown: usize = 0;
    while (lines.next()) |each| if (std.mem.startsWith(u8, each, "    ")) {
        shown += 1;
    } else try bare.print(a, "{s}\n", .{each});
    try std.testing.expectEqual(4, shown);
    try std.testing.expectEqualStrings(line.output, bare.items);
    try std.testing.expect(std.mem.find(u8, text.output, "\n    g() catch {};\n        ^") != null);
    try std.testing.expect(std.mem.find(u8, text.output, " (report)\n    const unused = @import(\"b.zig\");\n          ^") != null);
    // Colour is the caller's to ask, for the text form alone.
    const file = try std.Io.Dir.path.join(a, &.{ directory, "a.zig" });
    defer a.free(file);
    const config = try std.Io.Dir.path.join(a, &.{ directory, "glint.json" });
    defer a.free(config);
    for ([_][]const u8{ "text", "line", "json", "sarif" }, [_]bool{ true, false, false, false }) |format, coloured| {
        var output: std.Io.Writer.Allocating = .init(a);
        defer output.deinit();
        try std.testing.expectEqual(1, try cli.execute(a, std.testing.io, &.{ "glint", "--config", config, "--format", format, file }, &output.writer, &quiet.writer, .{ .colour = true }));
        try std.testing.expectEqual(coloured, std.mem.findScalar(u8, output.written(), 0x1B) != null);
    }
    // A file is no terminal, whatever the environment says.
    var environ: std.process.Environ.Map = .init(a);
    defer environ.deinit();
    const plain = try tmp.dir.openFile(std.testing.io, "a.zig", .{});
    defer plain.close(std.testing.io);
    try std.testing.expect(!try cli.colours(std.testing.io, plain, &environ));
}

test "a seam and a test input hold a file named through a link to its package" {
    // On Windows making a link takes a privilege the test may not have.
    if (@import("builtin").target.os.tag == .windows) return error.SkipZigTest;
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "pkg/src");
    try tmp.dir.symLink(io, "pkg", "linked", .{ .is_directory = true });
    const config = try resultPath(a, &tmp, "linked/glint.json");
    defer a.free(config);
    const file = try resultPath(a, &tmp, "linked/src/a.zig");
    defer a.free(file);
    try tmp.dir.writeFile(io, .{ .sub_path = "pkg/src/a.zig", .data = unchecked });
    const documents = [_]struct { []const u8, u8 }{
        .{ "{\"seams\": [{\"file\": \"src/a.zig\", \"rules\": [\"P007\"], \"reason\": \"the clock\"}]}", 0 },
        .{ "{\"seams\": [{\"file\": \"src/b.zig\", \"rules\": [\"P007\"], \"reason\": \"the clock\"}]}", 1 },
        .{ "{\"test_inputs\": [{\"module\": \"src\"}]}", 0 },
    };
    for (documents) |document| {
        try tmp.dir.writeFile(io, .{ .sub_path = "pkg/glint.json", .data = document[0] });
        try std.testing.expectEqual(document[1], try cli.execute(a, io, &.{ "glint", "--config", config, "--only", "P007", file }, &quiet.writer, &quiet.writer, .{}));
    }
}

test "a function-length exception for a file that is not there is refused, whichever files are given" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(std.testing.io, "src");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/a.zig", .data = "pub const x = 1;\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/fold.zig", .data = "pub fn fold() void {}\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "build.zig.zon", .data = ".{ .name = .p, .version = \"0.0.0\", .paths = .{\"\"} }\n" });
    const document = "{\"function_exceptions\": [{\"path\": \"src/fold.zig\", \"function\": \"fold\", \"lines\": 180, \"reason\": \"one block\"}]}";
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "glint.json", .data = document });
    const there = try runPackage(a, &tmp, &.{}, &.{"src/a.zig"});
    defer there.deinit(a);
    try std.testing.expectEqual(@as(u8, 0), try there.status);
    try tmp.dir.deleteFile(std.testing.io, "src/fold.zig");
    const gone = try runPackage(a, &tmp, &.{}, &.{"src/a.zig"});
    defer gone.deinit(a);
    try std.testing.expectError(error.InvalidConfiguration, gone.status);
    try std.testing.expect(std.mem.find(u8, gone.problems, "`src/fold.zig` is no file") != null);
}

test "a vendored file fails nothing and is not fixed while it is its upstream's copy, and is held as any other once it is not" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(unfixed, &digest, .{});
    const document = try a.print("{{\"vendored\": [{{\"path\": \"copy.zig\", \"upstream\": \"up 1.2\", \"verification\": \"up's own tests\", \"sha256\": \"{s}\"}}]}}", .{&std.fmt.bytesToHex(&digest, .lower)});
    defer a.free(document);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "glint.json", .data = document });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "build.zig.zon", .data = ".{ .name = .p, .version = \"0.0.0\", .paths = .{\"\"} }\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "copy.zig", .data = unfixed });
    const copy = try runPackage(a, &tmp, &.{"--fix"}, &.{"copy.zig"});
    defer copy.deinit(a);
    try std.testing.expectEqual(@as(u8, 0), try copy.status);
    try std.testing.expect(std.mem.find(u8, copy.output, "Z034: ") != null);
    try std.testing.expectEqualStrings("glint: copy.zig: 1 findings, carried by up 1.2's verification: up's own tests\nglint: fixed 0 sites in 0 files\n", copy.problems);
    const kept = try tmp.dir.readFileAlloc(std.testing.io, "copy.zig", a, .limited(1024));
    defer a.free(kept);
    try std.testing.expectEqualStrings(unfixed, kept);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "copy.zig", .data = "// changed\n" ++ unfixed });
    const changed = try runPackage(a, &tmp, &.{}, &.{"copy.zig"});
    defer changed.deinit(a);
    try std.testing.expectEqual(@as(u8, 1), try changed.status);
    try std.testing.expectEqualStrings("", changed.problems);
}

test "a glint.json that cannot hold ends the run, saying the file and what is wrong" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "a.zig", .data = "" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "build.zig.zon", .data = ".{ .name = .p, .version = \"0.0.0\", .paths = .{\"\"} }\n" });
    for ([_][2][]const u8{
        .{ "{\"profile\": \"aegis\"}", "glint.json: profile `aegis` is not one glint has: none, core, standard, strict or reviewed\n" },
        .{ "{\"rules\": [{\"id\": \"A999\", \"level\": \"gate\"}]}", "glint.json: `A999` is neither a rule this run has nor a package in it that declares a ban\n" },
    }) |case| {
        try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "glint.json", .data = case[0] });
        const run = try runPackage(a, &tmp, &.{}, &.{"a.zig"});
        defer run.deinit(a);
        try std.testing.expectError(error.InvalidConfiguration, run.status);
        try std.testing.expect(std.mem.endsWith(u8, run.problems, case[1]));
    }
}

/// The run's output on `file` under `tmp`, with `options` before it; its status in `status`.
fn runOn(a: std.mem.Allocator, tmp: *std.testing.TmpDir, options: []const []const u8, file: []const u8, status: *u8) ![]u8 {
    return runOnFiles(a, tmp, options, &.{file}, status);
}

/// `runOn` with several files selected, each under `tmp`.
fn runOnFiles(a: std.mem.Allocator, tmp: *std.testing.TmpDir, options: []const []const u8, files: []const []const u8, status: *u8) ![]u8 {
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", a);
    defer a.free(root);
    var args: std.ArrayList([]const u8) = .empty;
    defer args.deinit(a);
    var owned: std.ArrayList([]const u8) = .empty;
    defer {
        for (owned.items) |each| a.free(each);
        owned.deinit(a);
    }
    try args.append(a, "glint");
    for (options) |option| {
        // `NAME=path`: the path under `tmp`.
        if (std.mem.findScalar(u8, option, '=')) |equals| {
            const joined = try std.mem.concat(a, u8, &.{ option[0 .. equals + 1], root, "/", option[equals + 1 ..] });
            try owned.append(a, joined);
            try args.append(a, joined);
        } else try args.append(a, option);
    }
    for (files) |file| {
        const path = try std.Io.Dir.path.join(a, &.{ root, file });
        try owned.append(a, path);
        try args.append(a, path);
    }
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    status.* = try cli.execute(a, std.testing.io, args.items, &output.writer, &quiet.writer, .{});
    return a.dupe(u8, output.written());
}

test "publishing aegis's API turns the pack on and nothing more: a program file republishing it stays the program's, and aegis's own revision under any name is aegis" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const manifest = try a.print(".{{ .name = .aegis, .version = \"0.2.1\", .fingerprint = 0x{x}, .paths = .{{\"\"}} }}\n", .{aegis_sources.package.fingerprint});
    defer a.free(manifest);
    for ([_][]const u8{ "aegis", "old" }) |dir| {
        try tmp.dir.createDirPath(std.testing.io, dir);
        var tree = try tmp.dir.openDir(std.testing.io, dir, .{});
        defer tree.close(std.testing.io);
        try aegis_sources.writeTree(a, std.testing.io, tree);
        try tree.writeFile(std.testing.io, .{ .sub_path = "build.zig.zon", .data = manifest });
    }
    const index =
        \\pub fn f(r: *std.Io.Reader, buf: []const u8) !u8 {
        \\    const i: usize = try r.takeInt(u32, .little);
        \\    return buf[i];
        \\}
        \\pub fn peek(s: *const @import("aegis").Secret(u64)) u64 {
        \\    return s.aegis_material;
        \\}
        \\
    ;
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "main.zig", .data = "const std = @import(\"std\");\nconst common = @import(\"common.zig\");\npub fn g(r: *std.Io.Reader, buf: []const u8) !u8 {\n    const k: common.Secret(u64) = .init(1);\n    _ = k;\n    return common.f(r, buf);\n}\n" });
    // std as 0.17 lays out the read the cases make, and nothing else.
    try tmp.dir.createDirPath(std.testing.io, "lib/std/Io");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "lib/std/std.zig", .data = "pub const Io = @import(\"Io.zig\");\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "lib/std/Io.zig", .data = "pub const Reader = @import(\"Io/Reader.zig\");\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "lib/std/Io/Reader.zig", .data = "pub fn takeInt(r: *@This(), comptime T: type, endian: u1) !T {\n    _ = r;\n    _ = endian;\n    return 0;\n}\n" });
    var status: u8 = undefined;
    // A program file republishing aegis.Secret and SecretBytes, which aegis.secret requires,
    // beside its own code, or forwarding a helper file's: the program's files, read.
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "common.zig", .data = "const std = @import(\"std\");\nconst aegis = @import(\"aegis\");\npub const Secret = aegis.Secret;\npub const SecretBytes = aegis.SecretBytes;\n" ++ index });
    const republished = try runOnFiles(a, &tmp, &.{ "--only", "A001", "--zig-lib-path=lib", "--module", "aegis=aegis/src/root.zig" }, &.{ "main.zig", "common.zig" }, &status);
    defer a.free(republished);
    // A plain run types neither `r` nor `s`: A001's sites there are counted not reached, never
    // missed, and the run is complete.
    try std.testing.expect(std.mem.find(u8, republished, "not reached: sites in code no compiled root holds: A001") != null);
    // aegis's root, imported as aegis, is no namespace module of it: it lacks no member.
    try std.testing.expectEqual(null, std.mem.find(u8, republished, "does not resolve"));
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "helpers.zig", .data = "const std = @import(\"std\");\n" ++ index });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "common.zig", .data = "const aegis = @import(\"aegis\");\npub const Secret = aegis.Secret;\npub const SecretBytes = aegis.SecretBytes;\npub const f = @import(\"helpers.zig\").f;\n" });
    const forwarded = try runOnFiles(a, &tmp, &.{ "--only", "A001", "--zig-lib-path=lib", "--module", "aegis=aegis/src/root.zig" }, &.{ "main.zig", "helpers.zig" }, &status);
    defer a.free(forwarded);
    try std.testing.expect(std.mem.find(u8, forwarded, "not reached: sites in code no compiled root holds: A001") != null);
    // A wrapper package, under its own manifest, republishing aegis's secret types beside its
    // own helper: its files are the program's.
    try tmp.dir.createDirPath(std.testing.io, "wrap");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "wrap/build.zig.zon", .data = ".{ .name = .wrap, .version = \"0.1.0\", .fingerprint = 0x2a2a2a2a2a2a2a2a, .paths = .{\"\"} }\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "wrap/root.zig", .data = "pub const aegis = @import(\"aegis\");\npub const Secret = aegis.Secret;\npub const SecretBytes = aegis.SecretBytes;\npub fn pick(buf: []const u8, i: usize) u8 {\n    return buf[i];\n}\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "app.zig", .data = "const std = @import(\"std\");\nconst w = @import(\"wrap\");\npub fn f(r: *std.Io.Reader, buf: []const u8) !u8 {\n    const k: w.Secret(u64) = .init(1);\n    _ = k.aegis_material;\n    const i: usize = try r.takeInt(u32, .little);\n    return w.pick(buf, i);\n}\n" });
    const wrapped = try runOnFiles(a, &tmp, &.{ "--only", "A001", "--zig-lib-path=lib", "--module", "aegis=aegis/src/root.zig", "--module", "wrap=wrap/root.zig", "--package", "wrap=wrap" }, &.{ "app.zig", "wrap/root.zig" }, &status);
    defer a.free(wrapped);
    try std.testing.expect(std.mem.find(u8, wrapped, "not reached: sites in code no compiled root holds: A001") != null);
    try std.testing.expectEqual(null, std.mem.find(u8, wrapped, "does not resolve"));
    // A second revision of aegis under its own manifest, imported as aegis_old, whose lint_rules
    // names a guard its guarded types do not declare: aegis, its other roles read, the role that
    // does not resolve a gap the run reports where it is imported.
    var old = try tmp.dir.openDir(std.testing.io, "old", .{});
    defer old.close(std.testing.io);
    const root = try old.readFileAlloc(std.testing.io, "src/root.zig", a, .unlimited);
    defer a.free(root);
    const lacking = try std.mem.replaceOwned(u8, a, root, ".member = .Guard }", ".member = .Gaurd }");
    defer a.free(lacking);
    try std.testing.expect(!std.mem.eql(u8, root, lacking));
    try old.writeFile(std.testing.io, .{ .sub_path = "src/root.zig", .data = lacking });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "two.zig", .data = "const old = @import(\"aegis_old\");\nconst Index = old.id.Id(struct {}, u16);\npub fn f(i: Index) u16 {\n    return i.raw() + 1;\n}\n" });
    const second = try runOn(a, &tmp, &.{ "--only", "A004", "--module", "aegis_old=old/src/root.zig" }, "two.zig", &status);
    defer a.free(second);
    // A plain run types no `i`: its exit's bare use is no finding, and is counted not reached.
    try std.testing.expectEqual(null, std.mem.find(u8, second, "A004: "));
    try std.testing.expect(std.mem.find(u8, second, "not reached: sites in code no compiled root holds: A004 1") != null);
}

test "a run reaching aegis reads its exits' names over a file whose local takes a field by a computed name, and ends" {
    // A004's names of aegis's exits grew in the rule's memory, and the aliases aegis's first
    // governed type adds, which has none, in the run's: a local `@field(f, name)` in an `inline
    // for` is such an alias, whose name no exit spells. The next exit's name was then appended
    // through an arena that had made nothing, which read its first node as null: exit 139 on
    // almanac's Span.zig, gantry and trials.
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const manifest = try a.print(".{{ .name = .aegis, .version = \"0.2.1\", .fingerprint = 0x{x}, .paths = .{{\"\"}} }}\n", .{aegis_sources.package.fingerprint});
    defer a.free(manifest);
    try tmp.dir.createDirPath(std.testing.io, "aegis");
    var tree = try tmp.dir.openDir(std.testing.io, "aegis", .{});
    defer tree.close(std.testing.io);
    try aegis_sources.writeTree(a, std.testing.io, tree);
    try tree.writeFile(std.testing.io, .{ .sub_path = "build.zig.zon", .data = manifest });
    try tmp.dir.createDirPath(std.testing.io, "lib/std");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "lib/std/std.zig", .data = "" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "span.zig", .data =
        \\const aegis = @import("aegis");
        \\
        \\pub const Small = aegis.int.Ranged(u32, 0, 9);
        \\
        \\pub const Signed = struct { a: i64 = 0, b: i64 = 0 };
        \\
        \\pub fn positive(f: Signed) bool {
        \\    var any = false;
        \\    inline for (@typeInfo(Signed).@"struct".field_names) |name| {
        \\        const v = @field(f, name);
        \\        any = any or v > 0;
        \\    }
        \\    return any;
        \\}
        \\
    });
    var status: u8 = undefined;
    const output = try runOnFiles(a, &tmp, &.{ "--zig-lib-path=lib", "--module", "aegis=aegis/src/root.zig" }, &.{"span.zig"}, &status);
    defer a.free(output);
    // The run ends with its report. With no std beside it, aegis's bans of std's declarations
    // are unread (exit 2); A004 read every exit's name, and the run counted what it could not
    // reach.
    try std.testing.expectEqual(@as(u8, 2), status);
    try std.testing.expect(std.mem.find(u8, output, "not reached: sites in code no compiled root holds:") != null);
}

/// A file Z034 finds one site in, and the file its fix makes.
const unfixed = "pub fn f(a: u8, b: u8) u8 {\n    return a * b % 3;\n}\n";
const once_fixed = "pub fn f(a: u8, b: u8) u8 {\n    return (a * b) % 3;\n}\n";

test "--fix replaces a file whole, and keeps its permissions" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "input.zig", .data = unfixed });
    {
        // By its handle: std sets no file's permissions by path on Windows yet.
        const file = try tmp.dir.openFile(io, "input.zig", .{ .mode = .read_write });
        defer file.close(io);
        try file.setPermissions(io, .executable_file);
    }
    const before = try tmp.dir.statFile(io, "input.zig", .{});
    const input = try resultPath(a, &tmp, "input.zig");
    defer a.free(input);
    try std.testing.expectEqual(@as(u8, 1), try cli.execute(a, io, &.{ "glint", "--only", "Z034", "--fix", input }, &quiet.writer, &quiet.writer, .{}));
    const bytes = try tmp.dir.readFileAlloc(io, "input.zig", a, .limited(1024));
    defer a.free(bytes);
    try std.testing.expectEqualStrings(once_fixed, bytes);
    try std.testing.expectEqual(before.permissions, (try tmp.dir.statFile(io, "input.zig", .{})).permissions);
}

test "--fix through a symbolic link replaces the file it leads to, and keeps the link" {
    // On Windows making a link takes a privilege the test may not have.
    if (@import("builtin").target.os.tag == .windows) return error.SkipZigTest;
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "input.zig", .data = unfixed });
    try tmp.dir.symLink(io, "input.zig", "link.zig", .{});
    const link = try resultPath(a, &tmp, "link.zig");
    defer a.free(link);
    try std.testing.expectEqual(@as(u8, 1), try cli.execute(a, io, &.{ "glint", "--only", "Z034", "--fix", link }, &quiet.writer, &quiet.writer, .{}));
    try std.testing.expectEqual(std.Io.File.Kind.sym_link, (try tmp.dir.statFile(io, "link.zig", .{ .follow_symlinks = false })).kind);
    const bytes = try tmp.dir.readFileAlloc(io, "input.zig", a, .limited(1024));
    defer a.free(bytes);
    try std.testing.expectEqualStrings(once_fixed, bytes);
}

test "--fix leaves a file as it was where its write fails" {
    const shakedown = @import("shakedown");
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "input.zig", .data = unfixed });
    const input = try resultPath(a, &tmp, "input.zig");
    defer a.free(input);
    const fault = try shakedown.FaultIo.init(a, std.testing.io, .{ .plan = &.{.{ .at = .{ .nth = .{ .call = .fileWritePositional, .n = 1 } }, .fault = .{ .fail = error.NoSpaceLeft } }} });
    defer fault.deinit();
    try std.testing.expectError(error.NoSpaceLeft, cli.execute(a, fault.io(), &.{ "glint", "--only", "Z034", "--fix", input }, &quiet.writer, &quiet.writer, .{}));
    const bytes = try tmp.dir.readFileAlloc(std.testing.io, "input.zig", a, .limited(1024));
    defer a.free(bytes);
    try std.testing.expectEqualStrings(unfixed, bytes);
    // Nothing of the write is left beside it.
    var dir = try tmp.dir.openDir(std.testing.io, ".", .{ .iterate = true });
    defer dir.close(std.testing.io);
    var each = dir.iterate();
    while (try each.next(std.testing.io)) |entry| try std.testing.expectEqualStrings("input.zig", entry.name);
}

test "--fix leaves a file that changed since the run read it, says so and ends as an input failure" {
    const newer = "pub fn f(a: u8) u8 {\n    return a;\n}\n";
    // The report is written after the files are read and before one is fixed: an editor saves then.
    const Saving = struct {
        writer: std.Io.Writer = .{ .vtable = &.{ .drain = drain }, .buffer = &.{} },
        dir: std.Io.Dir,
        fn drain(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
            const self: *@This() = @alignCast(@fieldParentPtr("writer", w));
            self.dir.writeFile(std.testing.io, .{ .sub_path = "input.zig", .data = newer }) catch return error.WriteFailed;
            return std.Io.Writer.countSplat(data, splat);
        }
    };
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "input.zig", .data = unfixed });
    const input = try resultPath(a, &tmp, "input.zig");
    defer a.free(input);
    const result = try resultPath(a, &tmp, "result.json");
    defer a.free(result);
    var saving: Saving = .{ .dir = tmp.dir };
    var problems: std.Io.Writer.Allocating = .init(a);
    defer problems.deinit();
    try std.testing.expectEqual(@as(u8, 2), try cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "changed", "--only", "Z034", "--fix", input }, &saving.writer, &problems.writer, .{}));
    try expectOutcome(&tmp, "input_failure");
    const bytes = try tmp.dir.readFileAlloc(std.testing.io, "input.zig", a, .limited(1024));
    defer a.free(bytes);
    try std.testing.expectEqualStrings(newer, bytes);
    try std.testing.expect(std.mem.find(u8, problems.written(), "changed since this run read it") != null);
    try std.testing.expect(std.mem.find(u8, problems.written(), "fixed 0 sites in 0 files") != null);
}
