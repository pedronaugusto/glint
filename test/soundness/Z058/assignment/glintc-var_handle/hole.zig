// Z058: the write-only handle is held in a `var` nothing assigns again.
const std = @import("std");
pub fn size(dir: std.Io.Dir, io: std.Io) !u64 {
    var file = try dir.createFile(io, "out", .{});
    defer file.close(io);
    return (try file.stat(io)).size;
}
