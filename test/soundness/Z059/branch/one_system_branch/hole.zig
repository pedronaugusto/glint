// Z059: every system opens the directory, and Linux, which refuses it, holds the walk.
const std = @import("std");
const builtin = @import("builtin");
pub fn files(io: std.Io) !usize {
    const dir = try std.Io.Dir.cwd().openDir(io, "src", .{});
    defer dir.close(io);
    var count: usize = 0;
    if (builtin.os.tag == .linux) {
        var entries = dir.iterate();
        while (try entries.next(io)) |_| count += 1;
    }
    return count;
}
