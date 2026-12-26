// A009: a reader made over a file a comptime parameter chooses, outside a declared input seam: counted, never a pass.
const aegis = @import("aegis");
const std = @import("std");
pub fn open(comptime first: bool, a: std.Io.File, b: std.Io.File, io: std.Io, buffer: []u8) std.Io.File.Reader {
    const file = if (first) a else b;
    return file.reader(io, buffer);
}
