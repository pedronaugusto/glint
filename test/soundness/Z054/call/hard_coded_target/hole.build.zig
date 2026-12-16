// Z054: the script reads -Dtarget, and a module is built for the target a call fixes.
const std = @import("std");
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    _ = b.createModule(.{ .target = target });
    _ = b.createModule(.{ .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding }) });
}
