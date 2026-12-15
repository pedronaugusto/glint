// Z059: the directory is handed to a function that walks it (preflight's api-docs).
const std = @import("std");
pub fn pack(a: std.mem.Allocator, io: std.Io) !usize {
    var into = try std.Io.Dir.cwd().createDirPathOpen(io, "docs", .{});
    defer into.close(io);
    return count(a, io, into);
}
fn count(a: std.mem.Allocator, io: std.Io, dir: std.Io.Dir) !usize {
    var n: usize = 0;
    var walker = try dir.walk(a);
    defer walker.deinit();
    while (try walker.next(io)) |_| n += 1;
    return n;
}
