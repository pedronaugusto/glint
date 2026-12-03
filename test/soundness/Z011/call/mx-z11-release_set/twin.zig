// matrix: Z011 call: the same, written as the release asks
const std = @import("std");
const builtin = @import("builtin");
pub fn copy(x: []u8, y: []const u8) void {
    @memmove(x[0..y.len], y);
}
pub fn linux() bool {
    return builtin.target.os.tag == .linux;
}
