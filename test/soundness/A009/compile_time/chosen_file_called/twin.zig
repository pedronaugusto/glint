// A009: a file a comptime parameter chooses, in a function the program calls.
const aegis = @import("aegis");
const std = @import("std");
fn open(comptime first: bool, a: std.Io.File, b: std.Io.File, io: std.Io, buffer: []u8) std.Io.File.Writer {
    const file = if (first) a else b;
    return file.writer(io, buffer);
}
pub fn both(a: std.Io.File, b: std.Io.File, io: std.Io, buffer: []u8) [2]std.Io.File.Writer {
    return .{ open(true, a, b, io, buffer), open(false, a, b, io, buffer) };
}
