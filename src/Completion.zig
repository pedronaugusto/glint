//! Completed-run verification has no filesystem policy or implicit acceptance.
const std = @import("std");

/// Failure or success class from the CLI's version-one result protocol. A completed run is
/// `clean` (no finding, exit 0), `reported` (findings, none of which fails: a project file's
/// policy weighs each a report; exit 0) or `findings` (one fails, exit 1).
pub const Outcome = enum { running, clean, reported, findings, argument_failure, input_failure, traversal_failure, canceled, output_failure, analysis_incomplete, tool_failure, help };
/// Required fields of a completed-run result. Coverage is reported separately.
pub const Record = struct {
    version: u32,
    run_id: []const u8,
    completed: bool,
    outcome: Outcome,
    sources: usize,
    findings: usize,
    suppressed: usize,
    output_bytes: usize,
    output_sha256: []const u8,
};
/// A malformed/truncated result is input failure, never completion.
pub const VerifyError = std.mem.Allocator.Error || error{InvalidResult};

/// What a run's record says of the run, read against what the run left (`read`): the record
/// rule every caller applies, so none keeps its own.
pub const Verdict = union(enum) {
    /// Completed with no finding; its report is whole (exit 0).
    clean,
    /// Completed with findings, none of which fails (exit 0).
    reported,
    /// Completed with a finding that fails (exit 1).
    findings,
    /// Its analysis did not finish; its report says where (exit 2).
    incomplete,
    /// glint ended without a report: the outcome it recorded, which it said on its error output.
    failed: Outcome,
    /// The record and the run disagree, or the record is not this run's: why.
    mismatch: Mismatch,
};

pub const Mismatch = enum {
    /// Not a record glint writes.
    malformed,
    /// A record of another version than 1.
    version,
    /// Another run's record (its id is not the one asked for).
    other_run,
    /// Still `running`: the run ended before it finished.
    running,
    /// The exit status is not the outcome's, or the run did not exit of itself.
    status,
    /// `completed` contradicts the outcome.
    completed,
    /// A completed run of no sources, or a count of findings the outcome contradicts.
    counts,
    /// The output read is not the one the record names (its length or its SHA-256).
    output,
};

/// Reads a run's record (`bytes`) against the run it should be: its id, its exit status (null
/// where it did not exit of itself) and the output read back.
pub fn read(gpa: std.mem.Allocator, bytes: []const u8, run_id: []const u8, status: ?u8, output: []const u8) std.mem.Allocator.Error!Verdict {
    const parsed = std.json.parseFromSlice(Record, gpa, bytes, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .{ .mismatch = .malformed },
    };
    defer parsed.deinit();
    const record = parsed.value;
    if (record.version != 1) return .{ .mismatch = .version };
    if (!std.mem.eql(u8, run_id, record.run_id)) return .{ .mismatch = .other_run };
    const verdict: Verdict, const code: u8 = switch (record.outcome) {
        .running => return .{ .mismatch = .running },
        .clean => .{ .clean, 0 },
        .reported => .{ .reported, 0 },
        .findings => .{ .findings, 1 },
        .analysis_incomplete => .{ .incomplete, 2 },
        else => |outcome| return .{ .failed = outcome },
    };
    if (status != code) return .{ .mismatch = .status };
    if (record.completed != (code != 2)) return .{ .mismatch = .completed };
    const counted = switch (verdict) {
        .clean => record.findings == 0,
        .reported, .findings => record.findings != 0,
        else => true,
    };
    if (!counted or (record.completed and record.sources == 0)) return .{ .mismatch = .counts };
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(output, &digest, .{});
    if (record.output_bytes != output.len or !std.mem.eql(u8, &std.fmt.bytesToHex(&digest, .lower), record.output_sha256)) return .{ .mismatch = .output };
    return verdict;
}

/// Whether a record vouches for a completed run (`clean`, `reported` or `findings`) and its
/// exact output, by `read`'s rule. Which findings a caller accepts is the caller's.
pub fn verify(gpa: std.mem.Allocator, bytes: []const u8, expected_run_id: []const u8, exit_code: u8, output: []const u8) VerifyError!bool {
    return switch (try read(gpa, bytes, expected_run_id, exit_code, output)) {
        .clean, .reported, .findings => true,
        .mismatch => |why| if (why == .malformed) error.InvalidResult else false,
        .incomplete, .failed => false,
    };
}

fn recordFor(a: std.mem.Allocator, outcome: Outcome, completed: bool, findings: usize, output: []const u8) ![]const u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(output, &digest, .{});
    return std.json.Stringify.valueAlloc(a, Record{ .version = 1, .run_id = "run", .completed = completed, .outcome = outcome, .sources = 1, .findings = findings, .suppressed = 0, .output_bytes = output.len, .output_sha256 = &std.fmt.bytesToHex(&digest, .lower) }, .{});
}

test "the record rule: a completed run is clean, reported or findings by its outcome, its status and its count" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const output = "{}";
    try std.testing.expectEqual(Verdict.clean, try read(a, try recordFor(a, .clean, true, 0, output), "run", 0, output));
    // Findings none of which fails: a valid, named outcome, exit 0.
    try std.testing.expectEqual(Verdict.reported, try read(a, try recordFor(a, .reported, true, 2, output), "run", 0, output));
    try std.testing.expectEqual(Verdict.findings, try read(a, try recordFor(a, .findings, true, 1, output), "run", 1, output));
    try std.testing.expectEqual(Verdict.incomplete, try read(a, try recordFor(a, .analysis_incomplete, false, 0, output), "run", 2, output));
    try std.testing.expectEqual(Verdict{ .failed = .argument_failure }, try read(a, try recordFor(a, .argument_failure, false, 0, ""), "run", 2, output));
    // Each disagreement is named.
    try std.testing.expectEqual(Verdict{ .mismatch = .counts }, try read(a, try recordFor(a, .reported, true, 0, output), "run", 0, output));
    try std.testing.expectEqual(Verdict{ .mismatch = .counts }, try read(a, try recordFor(a, .clean, true, 1, output), "run", 0, output));
    try std.testing.expectEqual(Verdict{ .mismatch = .status }, try read(a, try recordFor(a, .reported, true, 1, output), "run", 1, output));
    try std.testing.expectEqual(Verdict{ .mismatch = .status }, try read(a, try recordFor(a, .clean, true, 0, output), "run", null, output));
    try std.testing.expectEqual(Verdict{ .mismatch = .completed }, try read(a, try recordFor(a, .clean, false, 0, output), "run", 0, output));
    try std.testing.expectEqual(Verdict{ .mismatch = .running }, try read(a, try recordFor(a, .running, false, 0, ""), "run", null, output));
    try std.testing.expectEqual(Verdict{ .mismatch = .other_run }, try read(a, try recordFor(a, .clean, true, 0, output), "another", 0, output));
    try std.testing.expectEqual(Verdict{ .mismatch = .output }, try read(a, try recordFor(a, .clean, true, 0, output), "run", 0, "{ }"));
    try std.testing.expectEqual(Verdict{ .mismatch = .malformed }, try read(a, "{", "run", 0, output));
    // verify vouches for the three completed outcomes alone.
    try std.testing.expect(try verify(a, try recordFor(a, .reported, true, 2, output), "run", 0, output));
    try std.testing.expect(!try verify(a, try recordFor(a, .analysis_incomplete, false, 0, output), "run", 2, output));
}

test "completion verifier refuses truncated, stale and signal-like runs" {
    const output = "finding\n";
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(output, &digest, .{});
    const a = std.testing.allocator;
    const bytes = try std.json.Stringify.valueAlloc(a, Record{ .version = 1, .run_id = "invocation", .completed = true, .outcome = .findings, .sources = 1, .findings = 1, .suppressed = 0, .output_bytes = output.len, .output_sha256 = &std.fmt.bytesToHex(&digest, .lower) }, .{});
    defer a.free(bytes);
    try std.testing.expect(try verify(a, bytes, "invocation", 1, output));
    try std.testing.expect(!try verify(a, bytes, "other-run", 1, output));
    try std.testing.expect(!try verify(a, bytes, "invocation", 137, output));
    try std.testing.expect(!try verify(a, bytes, "invocation", 1, output[0..4]));
    try std.testing.expectError(error.InvalidResult, verify(a, bytes[0 .. bytes.len - 1], "invocation", 1, output));
}
