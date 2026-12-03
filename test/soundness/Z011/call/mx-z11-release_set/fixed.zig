// matrix: Z011 call: what Zig 0.17 deprecates that its source does not say how to follow (a copy, the builtin module)
const std = @import("std");
const builtin = @import("builtin");
pub fn copy(x: []u8, y: []const u8) void {
    @memmove(x[0..y.len], y);
}
pub fn linux() bool {
    return builtin.target.os.tag == .linux;
}
