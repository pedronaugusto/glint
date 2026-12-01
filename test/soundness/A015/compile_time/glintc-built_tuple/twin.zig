// A015: a tuple @Tuple builds whose element borrows the file by pointer holds no owner.
const aegis = @import("aegis");
const std = @import("std");
pub const Log = @Tuple(&.{ *std.Io.File, u8 });
pub fn f(l: *const Log) void {
    _ = l;
}
