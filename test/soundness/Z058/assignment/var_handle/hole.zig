// Z058: the write-only handle is held in a `var` nothing assigns again.
const std = @import("std");
pub fn first(dir: std.Io.Dir, io: std.Io, buffer: []u8) !usize {
    var file = try dir.createFile(io, "out", .{});
    defer file.close(io);
    return file.readPositional(io, &.{buffer}, 0);
}
