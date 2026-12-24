//! Build-only caller: a linter's exit 0 is taken only with the record of a complete run.
const std = @import("std");
const glint = @import("glint");
const ensign = @import("ensign");
const aegis = @import("aegis");

/// Whether the run passed: exit 0, its record and output whole and its own (`Completion.verify`), and
/// the analysis complete.
pub fn accepted(a: std.mem.Allocator, receipt: []const u8, nonce: []const u8, status: u8, output: []const u8) !bool {
    if (status != 0 or !try glint.Completion.verify(a, receipt, nonce, status, output)) return false;
    const parsed = try std.json.parseFromSlice(std.json.Value, a, output, .{});
    defer parsed.deinit();
    if (parsed.value != .object) return false;
    const complete = parsed.value.object.get("analysis_complete") orelse return false;
    return complete == .bool and complete.bool;
}

/// The build's call: the linter, a directory for its run's record, and the linter's arguments.
const Gate = struct {
    linter: []const u8,
    scratch: []const u8,
    arguments: []const []const u8 = &.{},
    pub const spec: ensign.Spec(@This()) = .{
        .name = "glint-build-gate",
        .about = "Run a glint linter; accept its exit 0 only from a complete run, verified by its record",
        .options = .{
            .linter = .{ .positional = true, .value_name = "LINTER", .hint = .command, .help = "The linter to run" },
            .scratch = .{ .positional = true, .value_name = "DIR", .hint = .directory, .help = "Where the run's record is written, then read" },
            .arguments = .{ .positional = true, .raw = true, .value_name = "ARGUMENT", .help = "The linter's arguments, as given" },
        },
    };
};

pub fn main(init: std.process.Init) !void {
    const gate = ensign.parseOrExit(Gate, init);
    const status = execute(init, gate) catch |err| {
        // A cancel ends the gate as one; any other failure is the tool's, by its name.
        if (err == error.Canceled) return err;
        // The status says so by itself where there is no standard error to name it on: an error
        // returned from here would exit 1, a finding's.
        const text = init.arena.allocator().print("glint-build-gate: {t}: no verdict on {s}\n", .{ err, gate.linter }) catch std.process.exit(2);
        say(init.io, text) catch std.process.exit(2);
        std.process.exit(2);
    };
    if (status != 0) std.process.exit(status);
}
/// Writes `text` to the build's standard error. A write that fails gives the file's own error, a
/// cancel among it, where WriteFailed hides it.
fn say(io: std.Io, text: []const u8) !void {
    var buffer: [4096]u8 = @splat(0);
    var errors = std.Io.File.stderr().writerStreaming(io, &buffer);
    errors.interface.writeAll(text) catch return errors.err orelse error.WriteFailed;
    errors.interface.flush() catch return errors.err orelse error.WriteFailed;
}
fn execute(init: std.process.Init, gate: Gate) !u8 {
    const a = init.arena.allocator();
    var random: [16]u8 = undefined;
    init.io.random(&random);
    const nonce = std.fmt.bytesToHex(&random, .lower);
    const receipt_path = try std.Io.Dir.path.join(a, &.{ gate.scratch, &nonce });
    // The record goes whatever the run gave. Where both fail, the run's failure is the one told.
    const verdict = judge(init, gate, receipt_path, &nonce);
    const removal = std.Io.Dir.cwd().deleteFile(init.io, receipt_path);
    const status = try verdict;
    removal catch |err| switch (err) {
        // A linter that ends before it writes its record leaves none; the verdict says so.
        error.FileNotFound => {},
        else => return err,
    };
    return status;
}
/// The linter's run under `gate`, its record written to `receipt_path` under `nonce`, and the
/// verdict on it: 0 accepted, 1 a finding at gate, 2 the tool's failure.
fn judge(init: std.process.Init, gate: Gate, receipt_path: []const u8, nonce: []const u8) !u8 {
    const a = init.arena.allocator();
    // The record is asked for first, so a line the linter refuses still leaves one; the
    // report is JSON whatever the arguments ask, as the check reads it.
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(a, &.{ gate.linter, "--result", receipt_path, "--run-id", nonce });
    try argv.appendSlice(a, gate.arguments);
    try argv.appendSlice(a, &.{ "--format", "json" });
    const result = try std.process.run(a, init.io, .{ .argv = argv.items, .stdout_limit = .limited(128 * 1024 * 1024), .stderr_limit = .limited(1024 * 1024) });
    // First of all, whatever comes of the run: what the linter said of its own end.
    try say(init.io, result.stderr);
    const status = switch (result.term) {
        .exited => |code| code,
        else => |term| {
            try say(init.io, try a.print("glint-build-gate: {s} did not exit: {t}\n", .{ gate.linter, term }));
            return 2;
        },
    };
    const receipt = try aegis.own.readFile(init.io, std.Io.Dir.cwd(), receipt_path, a, .fromRaw(64 * 1024));
    var buffer: [4096]u8 = @splat(0);
    var output = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    // A write that fails gives the file's own error, a cancel among it, where WriteFailed hides it.
    output.interface.writeAll(result.stdout) catch return output.err orelse error.WriteFailed;
    output.interface.flush() catch return output.err orelse error.WriteFailed;
    return if (try accepted(a, receipt, nonce, status, result.stdout)) 0 else if (status == 1) 1 else 2;
}
