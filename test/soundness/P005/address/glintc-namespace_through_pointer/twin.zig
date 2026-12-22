// P005: std's log reached through a pointer to it: none.
const std = @import("std");
const log = &std.log;
pub fn run() void {
    log.*.info("x", .{});
}
