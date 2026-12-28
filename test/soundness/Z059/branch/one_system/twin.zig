// Z059 twin: compiled for macOS alone, which reads a directory opened without `.iterate`.
const std = @import("std");
const builtin = @import("builtin");
pub fn files(io: std.Io) !usize {
    if (builtin.os.tag != .macos) return 0;
    const dir = try std.Io.Dir.cwd().openDir(io, "src", .{});
    defer dir.close(io);
    var entries = dir.iterate();
    var count: usize = 0;
    while (try entries.next(io)) |_| count += 1;
    return count;
}
