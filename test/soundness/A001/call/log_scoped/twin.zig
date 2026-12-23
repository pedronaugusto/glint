// A001: a Secret's address logged by `{*}` through a scoped log: none of its fields is read.
const aegis = @import("aegis");
const std = @import("std");
const log = std.log.scoped(.probe);
pub fn f(s: *const aegis.Secret([32]u8)) void {
    log.warn("{*}", .{s});
}
