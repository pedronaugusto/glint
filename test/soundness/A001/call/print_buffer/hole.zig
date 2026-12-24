// A001: a Secret printed by `{any}` into a buffer: std formats it by its fields.
const aegis = @import("aegis");
const std = @import("std");
pub fn show(buffer: []u8, s: aegis.Secret([32]u8)) ![]u8 {
    return std.mem.print(buffer, "{any}", .{s});
}
