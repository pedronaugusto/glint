// Z060: a number another file names, given to dup2
const std = @import("std");
const numbers = @import("numbers.zig");
pub fn take() void {
    _ = std.c.dup2(1, numbers.above);
}
