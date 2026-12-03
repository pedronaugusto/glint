// matrix: Z011 call: what Zig 0.17 deprecates that its source does not say how to follow (a copy, the builtin module)
const std = @import("std");
const builtin = @import("builtin");
pub fn copy(x: []u8, y: []const u8) void {
    std.mem.copyForwards(u8, x, y);
}
pub fn linux() bool {
    return builtin.os.tag == .linux;
}
