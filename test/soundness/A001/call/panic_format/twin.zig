// A001: a Secret's address in a panic's message by `{*}`: none of its fields is read.
const aegis = @import("aegis");
const std = @import("std");
pub fn fail(s: *const aegis.Secret([32]u8)) noreturn {
    std.debug.panic("bad key at {*}", .{s});
}
