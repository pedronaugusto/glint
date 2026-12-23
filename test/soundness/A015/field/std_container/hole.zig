// A015: std's EnumArray of files, held by value in a field: its compiled members hold each file by value.
const aegis = @import("aegis");
const std = @import("std");
const Stream = enum { out, err };
pub const Log = struct { files: std.EnumArray(Stream, std.Io.File) };
pub fn f(l: *const Log) void {
    _ = l;
}
