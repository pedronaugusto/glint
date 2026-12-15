// Z058 twin: created with `.read = true`.
const std = @import("std");
pub fn size(dir: std.Io.Dir, io: std.Io) !u64 {
    var file = try dir.createFile(io, "out", .{ .read = true });
    defer file.close(io);
    return (try file.stat(io)).size;
}
