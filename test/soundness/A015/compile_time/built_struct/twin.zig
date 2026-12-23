// A015: a type @Struct builds whose field borrows the file by pointer holds no owner.
const aegis = @import("aegis");
const std = @import("std");
pub const Log = @Struct(.auto, null, &.{"file"}, &.{*std.Io.File}, &@splat(.{}));
pub fn f(l: *const Log) void {
    _ = l;
}
