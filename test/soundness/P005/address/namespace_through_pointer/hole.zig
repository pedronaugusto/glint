// P005: std's debug namespace reached through a pointer to it, its print called: a finding.
const std = @import("std");
const debug = &std.debug;
pub fn run() void {
    debug.*.print("x\n", .{});
}
