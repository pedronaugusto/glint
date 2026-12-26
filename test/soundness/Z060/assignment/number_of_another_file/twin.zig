// Z060 twin: a standard stream's number, which the caller means to replace
const std = @import("std");
const numbers = @import("numbers.zig");
pub fn take() void {
    _ = std.c.dup2(1, numbers.stream);
}
