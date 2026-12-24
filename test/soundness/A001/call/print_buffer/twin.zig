// A001: a Secret's address printed by `{*}` into a buffer: none of its fields is read.
const aegis = @import("aegis");
const std = @import("std");
pub fn show(buffer: []u8, s: *const aegis.Secret([32]u8)) ![]u8 {
    return std.mem.print(buffer, "{*}", .{s});
}
