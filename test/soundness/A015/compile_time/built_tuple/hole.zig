// A015: a tuple @Tuple builds, a std file held by value in its element: the compilation's members show it.
const aegis = @import("aegis");
const std = @import("std");
pub const Log = @Tuple(&.{ std.Io.File, u8 });
pub fn f(l: *const Log) void {
    _ = l;
}
