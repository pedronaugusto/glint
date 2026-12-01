// A015: a type @Struct builds, a std file held by value in its field: the compilation's members show it.
const aegis = @import("aegis");
const std = @import("std");
pub const Log = @Struct(.auto, null, &.{"file"}, &.{std.Io.File}, &@splat(.{}));
pub fn f(l: *const Log) void {
    _ = l;
}
