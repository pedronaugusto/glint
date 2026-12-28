// Z059: the open and the walk are compiled for Linux alone, which refuses it.
const std = @import("std");
const builtin = @import("builtin");
pub fn files(io: std.Io) !usize {
    if (builtin.os.tag != .linux) return 0;
    const dir = try std.Io.Dir.cwd().openDir(io, "src", .{});
    defer dir.close(io);
    var entries = dir.iterate();
    var count: usize = 0;
    while (try entries.next(io)) |_| count += 1;
    return count;
}
