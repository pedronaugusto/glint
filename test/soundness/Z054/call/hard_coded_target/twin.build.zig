// Z054: a script that reads no -Dtarget fixes its module's target: nothing is ignored.
const std = @import("std");
pub fn build(b: *std.Build) void {
    _ = b.createModule(.{ .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding }) });
}
