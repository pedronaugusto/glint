// P007: std's mem reached through a pointer to it, its checked read of an integer called: none.
const std = @import("std");
const mem = &std.mem;
pub fn first(bytes: *const [4]u8) u32 {
    return mem.*.readInt(u32, bytes, .little);
}
