// Z054: every module takes the mode the script reads, one through a local.
const std = @import("std");
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const mode = optimize;
    _ = b.createModule(.{ .target = target, .optimize = optimize });
    _ = b.addModule("fast", .{ .target = target, .optimize = mode });
}
