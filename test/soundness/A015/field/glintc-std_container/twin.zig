// A015: std's EnumArray of aegis's owned files: each file held by the answer, which releases it.
const aegis = @import("aegis");
const std = @import("std");
const Stream = enum { out, err };
pub const Log = struct { files: std.EnumArray(Stream, aegis.own.File) };
pub fn f(l: *const Log) void {
    _ = l;
}
