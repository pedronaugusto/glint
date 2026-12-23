// A001: a Secret logged by `{any}` through a scoped log: std.log formats it by its fields.
const aegis = @import("aegis");
const std = @import("std");
const log = std.log.scoped(.probe);
pub fn f(s: aegis.Secret([32]u8)) void {
    log.warn("{any}", .{s});
}
