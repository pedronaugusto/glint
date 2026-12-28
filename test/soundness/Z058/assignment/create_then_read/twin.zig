// Z058 twin: created with `.read = true`, so the read is the handle's to make; and `stat` through
// a write-only handle, which Windows alone refuses and an `Io` of the program's own may answer.
const std = @import("std");
pub fn first(dir: std.Io.Dir, io: std.Io, buffer: []u8) !usize {
    const file = try dir.createFile(io, "out", .{ .truncate = false, .read = true });
    defer file.close(io);
    return file.readPositional(io, &.{buffer}, 0);
}
pub fn size(dir: std.Io.Dir, io: std.Io) !u64 {
    const file = try dir.createFile(io, "out", .{ .truncate = false });
    defer file.close(io);
    return (try file.stat(io)).size;
}
