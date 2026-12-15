// Z059: a directory opened without `.iterate`, then walked: an O_PATH handle on Linux.
const std = @import("std");
pub fn files(a: std.mem.Allocator, io: std.Io) !usize {
    const dir = try std.Io.Dir.cwd().openDir(io, "src", .{ .follow_symlinks = false });
    defer dir.close(io);
    var walker = try dir.walk(a);
    defer walker.deinit();
    var count: usize = 0;
    while (try walker.next(io)) |entry| count += @intFromBool(entry.kind == .file);
    return count;
}
