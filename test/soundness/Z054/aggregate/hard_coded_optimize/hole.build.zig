// Z054: the script reads -Doptimize, and the module's options fix a mode: the module ignores it.
const std = @import("std");
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    _ = b.createModule(.{ .target = target, .optimize = optimize });
    _ = b.addModule("fast", .{ .target = target, .optimize = .fast });
}
