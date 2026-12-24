// A001: a Secret printed by `{any}` through an allocator's `print`: std formats it by its fields.
const aegis = @import("aegis");
const std = @import("std");
pub fn show(gpa: std.mem.Allocator, s: aegis.Secret([32]u8)) ![]u8 {
    return gpa.print("{any}", .{s});
}
