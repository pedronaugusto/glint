// Z058: a file created without `.read = true`, its read handed to `expectEqual`: the code expects
// bytes of it, and the read fails on every system.
const std = @import("std");
pub fn first(dir: std.Io.Dir, io: std.Io, buffer: []u8) !void {
    const file = try dir.createFile(io, "log", .{});
    defer file.close(io);
    try std.testing.expectEqual(0, try file.readPositional(io, &.{buffer}, 0));
}
