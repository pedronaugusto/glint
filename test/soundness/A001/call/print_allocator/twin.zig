// A001: a Secret's address printed by `{*}` through an allocator's `print`: none of its fields is read.
const aegis = @import("aegis");
const std = @import("std");
pub fn show(gpa: std.mem.Allocator, s: *const aegis.Secret([32]u8)) ![]u8 {
    return gpa.print("{*}", .{s});
}
