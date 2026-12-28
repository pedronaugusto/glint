// Z058 twin: created with `.read = true`.
const std = @import("std");
pub fn first(dir: std.Io.Dir, io: std.Io, buffer: []u8) !usize {
    var file = try dir.createFile(io, "out", .{ .read = true });
    defer file.close(io);
    return file.readPositional(io, &.{buffer}, 0);
}
