// Z059: what the walk gives is handed to `expectEqual`: the code expects it to work.
const std = @import("std");
pub fn empty(dir: std.Io.Dir, io: std.Io) !void {
    const opened = try dir.openDir(io, "out", .{});
    defer opened.close(io);
    var entries = opened.iterate();
    try std.testing.expectEqual(null, try entries.next(io));
}
