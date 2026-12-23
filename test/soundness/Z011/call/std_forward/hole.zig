// matrix: Z011 call: std's deprecated functions that only forward to what their docs name, through a value and through std
const std = @import("std");
pub fn run(a: std.mem.Allocator, buf: []u8) ![]u8 {
    const s = try std.fmt.allocPrint(a, "{d}", .{1});
    defer a.free(s);
    return std.fmt.bufPrint(buf, "{s}", .{s});
}
