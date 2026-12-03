// matrix: Z011 call: the same, calling what the docs name
const std = @import("std");
pub fn run(a: std.mem.Allocator, buf: []u8) ![]u8 {
    const s = try a.print("{d}", .{1});
    defer a.free(s);
    return std.mem.print(buf, "{s}", .{s});
}
