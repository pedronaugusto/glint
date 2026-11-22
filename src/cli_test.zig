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

test "--contract answers the project-file versions on one line, exits 0 and checks nothing" {
    const a = std.testing.allocator;
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    try std.testing.expectEqual(@as(u8, 0), try cli.execute(a, std.testing.io, &.{ "glint", "--contract" }, &output.writer, &quiet.writer, .{}));
    try std.testing.expectEqualStrings("glint-contract 1\n", output.written());
}

/// A run over a project file selecting `src/a.zig`, which imports `src/b.zig` and names it
/// nowhere (Z013's finding), with Z013 at `weight`: its exit status and its JSON report.
fn projectRun(a: std.mem.Allocator, tmp: *std.testing.TmpDir, weight: []const u8, output: *std.Io.Writer.Allocating) !u8 {
    try tmp.dir.createDirPath(std.testing.io, "src");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/a.zig", .data = "const unused = @import(\"b.zig\");\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/b.zig", .data = "" });
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", a);
    defer a.free(root);
    var file: std.Io.Writer.Allocating = .init(a);
    defer file.deinit();
    try file.writer.writeAll("{\"version\": 1, \"root\": ");
    try std.json.Stringify.value(root, .{}, &file.writer);
    try file.writer.print(
        \\, "files": [{{"path": "src/a.zig", "kind": "production", "ships": true, "max_function_lines": 120}}],
        \\ "policy": {{"levels": [{{"rule": "Z013", "weight": "{s}"}}], "shipped_bans": [], "fact_budget": 100000}}}}
    , .{weight});
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "project.json", .data = file.written() });
    const project = try resultPath(a, tmp, "project.json");
    defer a.free(project);
    return cli.execute(a, std.testing.io, &.{ "glint", "--project", project, "--format", "json" }, &output.writer, &quiet.writer, .{});
}

test "--project runs a project file under its policy: a finding's verdict is in the report, and the exit status is the verdicts'" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    // Weighed a finding, Z013's report fails the run.
    try std.testing.expectEqual(@as(u8, 1), try projectRun(a, &tmp, "finding", &output));
    try std.testing.expect(std.mem.find(u8, output.written(), "\"rule\":\"Z013\"") != null);
    try std.testing.expect(std.mem.find(u8, output.written(), "\"level\":\"report\"") != null);
    try std.testing.expect(std.mem.find(u8, output.written(), "\"fails\":true,\"shipped_ban\":false,\"carried\":false") != null);
    // Weighed a report, it is reported and fails nothing.
    output.clearRetainingCapacity();
    try std.testing.expectEqual(@as(u8, 0), try projectRun(a, &tmp, "report", &output));
    try std.testing.expect(std.mem.find(u8, output.written(), "\"fails\":false") != null);
    // An input or rule option beside the project file is a second source of the run's inputs.
    const project = try resultPath(a, &tmp, "project.json");
    defer a.free(project);
    try std.testing.expectError(error.InvalidArguments, cli.execute(a, std.testing.io, &.{ "glint", "--project", project, "--gate", "Z013" }, &output.writer, &quiet.writer, .{}));
}

test "--project's record names a run whose findings are all reported `reported`, exit 0, and the record rule reads it so" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    // Writes the project file, weighing Z013's finding a report.
    _ = try projectRun(a, &tmp, "report", &output);
    output.clearRetainingCapacity();
    const project = try resultPath(a, &tmp, "project.json");
    defer a.free(project);
    const result = try resultPath(a, &tmp, "result.json");
    defer a.free(result);
    const status = try cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "reported-run", "--project", project, "--format", "json" }, &output.writer, &quiet.writer, .{});
    try std.testing.expectEqual(@as(u8, 0), status);
    const bytes = try tmp.dir.readFileAlloc(std.testing.io, "result.json", a, .limited(65536));
    defer a.free(bytes);
    const json = try std.json.parseFromSlice(std.json.Value, a, bytes, .{});
    defer json.deinit();
    try std.testing.expectEqualStrings("reported", json.value.object.get("outcome").?.string);
    try std.testing.expectEqual(glint.Completion.Verdict.reported, try glint.Completion.read(a, bytes, "reported-run", status, output.written()));
}

test "--project with --fix makes each finding's fix in the file under the root, counts it in the report it writes first, and the verdicts are the run before the fix" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(std.testing.io, "src");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/a.zig", .data = "pub fn half(a: u32, b: u32) u32 {\n    return a -% b >> 1;\n}\n" });
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", a);
    defer a.free(root);
    var file: std.Io.Writer.Allocating = .init(a);
    defer file.deinit();
    try file.writer.writeAll("{\"version\": 1, \"root\": ");
    try std.json.Stringify.value(root, .{}, &file.writer);
    try file.writer.writeAll(
        \\, "files": [{"path": "src/a.zig", "kind": "production", "ships": true, "max_function_lines": 120}],
        \\ "policy": {"levels": [{"rule": "Z034", "weight": "gate"}], "shipped_bans": [], "fact_budget": 100000}}
    );
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "project.json", .data = file.written() });
    const project = try resultPath(a, &tmp, "project.json");
    defer a.free(project);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    // The report is the run before the fix: Z034 gates, and its finding fails.
    try std.testing.expectEqual(@as(u8, 1), try cli.execute(a, std.testing.io, &.{ "glint", "--project", project, "--format", "json", "--fix" }, &output.writer, &quiet.writer, .{}));
    try std.testing.expect(std.mem.find(u8, output.written(), "\"rule\":\"Z034\"") != null);
    try std.testing.expect(std.mem.find(u8, output.written(), "\"fixed\":{\"sites\":1,\"files\":1}") != null);
    const after = try tmp.dir.readFileAlloc(std.testing.io, "src/a.zig", a, .limited(65536));
    defer a.free(after);
    try std.testing.expectEqualStrings("pub fn half(a: u32, b: u32) u32 {\n    return (a -% b) >> 1;\n}\n", after);
    // Fixed, the next run is clean, and fixes nothing.
    output.clearRetainingCapacity();
    try std.testing.expectEqual(@as(u8, 0), try cli.execute(a, std.testing.io, &.{ "glint", "--project", project, "--format", "json", "--fix" }, &output.writer, &quiet.writer, .{}));
    try std.testing.expect(std.mem.find(u8, output.written(), "\"fixed\":{\"sites\":0,\"files\":0}") != null);
}

test "surface: glint surface writes a project file's surface alone, and --surface beside a run writes the same lines" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(std.testing.io, "src");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/a.zig", .data = "pub const limit: u32 = 8;\npub fn run(n: u32) void {\n    _ = n;\n}\n" });
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", a);
    defer a.free(root);
    var file: std.Io.Writer.Allocating = .init(a);
    defer file.deinit();
    try file.writer.writeAll("{\"version\": 1, \"root\": ");
    try std.json.Stringify.value(root, .{}, &file.writer);
    try file.writer.writeAll(
        \\, "exported": [{"name": "pkg", "root": "src/a.zig"}],
        \\ "files": [{"path": "src/a.zig", "kind": "production", "ships": true, "max_function_lines": 120}],
        \\ "policy": {"levels": [], "shipped_bans": [], "fact_budget": 100000}}
    );
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "project.json", .data = file.written() });
    const project = try resultPath(a, &tmp, "project.json");
    defer a.free(project);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    try std.testing.expectEqual(@as(u8, 0), try cli.execute(a, std.testing.io, &.{ "glint", "surface", "--project", project }, &output.writer, &quiet.writer, .{}));
    try std.testing.expectEqualStrings("glint-surface 1\npkg.limit const: u32\npkg.limit value = 8\npkg.run fn ( u32 ) void\n", output.written());
    const surface = try resultPath(a, &tmp, "surface.txt");
    defer a.free(surface);
    var report: std.Io.Writer.Allocating = .init(a);
    defer report.deinit();
    try std.testing.expectEqual(@as(u8, 0), try cli.execute(a, std.testing.io, &.{ "glint", "--project", project, "--surface", surface }, &report.writer, &quiet.writer, .{}));
    const written = try tmp.dir.readFileAlloc(std.testing.io, "surface.txt", a, .limited(65536));
    defer a.free(written);
    try std.testing.expectEqualStrings(output.written(), written);
    // A surface is written from a project file.
    try std.testing.expectError(error.InvalidArguments, cli.execute(a, std.testing.io, &.{ "glint", "--surface", surface, "x.zig" }, &report.writer, &quiet.writer, .{}));
}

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
    try std.testing.expectError(error.FileNotFound, cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "missing", missing }, &output.writer, &quiet.writer, .{}));
    try expectOutcome(&tmp, "input_failure");
    try std.testing.expectError(error.InvalidArguments, cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "bad-args", "--invalid" }, &output.writer, &quiet.writer, .{}));
    try expectOutcome(&tmp, "argument_failure");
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
    const said = try a.print("{s}:2:20: `@import(\"gantry.zig\")` names no module this run maps and no file: map the module (`--module gantry.zig=FILE`), or give the file\n", .{input});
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
    try std.testing.expectError(error.SourceTooComplex, cli.execute(a, std.testing.io, &.{ "glint", "--result", result, "--run-id", "budget", input }, &output.writer, &quiet.writer, .{}));
    try expectOutcome(&tmp, "analysis_incomplete");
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

test "a rule 0.8 removed is refused with what to write instead, once the packages' rules are read" {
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
    try std.testing.expectEqualStrings("glint: `A002` was removed in glint 0.8: remove it\n", problems.written());
    problems.clearRetainingCapacity();
    try std.testing.expectError(error.UnknownRule, cli.execute(a, std.testing.io, &.{ "glint", "--only", "Z033", input }, &output.writer, &problems.writer, .{}));
    try std.testing.expectEqualStrings("glint: `Z033` is not a rule glint has\n", problems.written());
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
    try std.testing.expect(std.mem.find(u8, republished, "A001: ") != null);
    // aegis's root, imported as aegis, is no namespace module of it: it lacks no member.
    try std.testing.expectEqual(null, std.mem.find(u8, republished, "does not resolve"));
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "helpers.zig", .data = "const std = @import(\"std\");\n" ++ index });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "common.zig", .data = "const aegis = @import(\"aegis\");\npub const Secret = aegis.Secret;\npub const SecretBytes = aegis.SecretBytes;\npub const f = @import(\"helpers.zig\").f;\n" });
    const forwarded = try runOnFiles(a, &tmp, &.{ "--only", "A001", "--zig-lib-path=lib", "--module", "aegis=aegis/src/root.zig" }, &.{ "main.zig", "helpers.zig" }, &status);
    defer a.free(forwarded);
    try std.testing.expect(std.mem.find(u8, forwarded, "A001: ") != null);
    // A wrapper package, under its own manifest, republishing aegis's secret types beside its
    // own helper: its files are the program's.
    try tmp.dir.createDirPath(std.testing.io, "wrap");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "wrap/build.zig.zon", .data = ".{ .name = .wrap, .version = \"0.1.0\", .fingerprint = 0x2a2a2a2a2a2a2a2a, .paths = .{\"\"} }\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "wrap/root.zig", .data = "pub const aegis = @import(\"aegis\");\npub const Secret = aegis.Secret;\npub const SecretBytes = aegis.SecretBytes;\npub fn pick(buf: []const u8, i: usize) u8 {\n    return buf[i];\n}\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "app.zig", .data = "const std = @import(\"std\");\nconst w = @import(\"wrap\");\npub fn f(r: *std.Io.Reader, buf: []const u8) !u8 {\n    const k: w.Secret(u64) = .init(1);\n    _ = k.aegis_material;\n    const i: usize = try r.takeInt(u32, .little);\n    return w.pick(buf, i);\n}\n" });
    const wrapped = try runOnFiles(a, &tmp, &.{ "--only", "A001", "--zig-lib-path=lib", "--module", "aegis=aegis/src/root.zig", "--module", "wrap=wrap/root.zig", "--package", "wrap=wrap" }, &.{ "app.zig", "wrap/root.zig" }, &status);
    defer a.free(wrapped);
    try std.testing.expect(std.mem.find(u8, wrapped, "A001: ") != null);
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
    try std.testing.expect(std.mem.find(u8, second, "A004: ") != null);
}
