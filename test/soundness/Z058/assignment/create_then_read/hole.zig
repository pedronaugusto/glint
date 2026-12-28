// Z058: a file created without `.read = true` held in a local, then read through it: the handle
// has no read access on any system.
const std = @import("std");
pub fn first(dir: std.Io.Dir, io: std.Io, buffer: []u8) !usize {
    const file = try dir.createFile(io, "out", .{ .truncate = false });
    defer file.close(io);
    return file.readPositional(io, &.{buffer}, 0);
}
