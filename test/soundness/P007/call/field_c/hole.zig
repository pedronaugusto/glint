// P007: a member of std.c named by @field.
const std = @import("std");
pub fn f() c_int {
    return @field(std.c, "getpid")();
}
