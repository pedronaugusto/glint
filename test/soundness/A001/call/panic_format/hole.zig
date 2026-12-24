// A001: a Secret in a panic's message by `{any}`: std formats it by its fields.
const aegis = @import("aegis");
const std = @import("std");
pub fn fail(s: aegis.Secret([32]u8)) noreturn {
    std.debug.panic("bad key {any}", .{s});
}
