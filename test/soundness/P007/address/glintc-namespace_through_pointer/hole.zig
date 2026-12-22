// P007: std's mem reached through a pointer to it, its reinterpretation of bytes called: a finding.
const std = @import("std");
const mem = &std.mem;
pub fn first(bytes: *align(4) const [4]u8) u32 {
    return mem.*.bytesAsValue(u32, bytes).*;
}
