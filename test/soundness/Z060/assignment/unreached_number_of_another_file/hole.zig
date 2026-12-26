// Z060: a number another file names, given to dup2 in a function nothing calls
const std = @import("std");
const numbers = @import("numbers.zig");
fn take() void {
    _ = std.c.dup2(1, numbers.above);
}
pub fn run() void {}
