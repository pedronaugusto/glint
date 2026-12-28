// Z059 twin: the code expects the handle to refuse the walk, by `expectError` of the iterator's
// read or of the function that walks, or by the error it names where it meets the failure.
const std = @import("std");
pub fn refused(dir: std.Io.Dir, io: std.Io) !void {
    const opened = try dir.openDir(io, "out", .{});
    defer opened.close(io);
    var entries = opened.iterate();
    try std.testing.expectError(error.Unexpected, entries.next(io));
}
pub fn walkRefused(a: std.mem.Allocator, dir: std.Io.Dir, io: std.Io) !void {
    const opened = try dir.openDir(io, "out", .{});
    defer opened.close(io);
    try std.testing.expectError(error.AccessDenied, count(a, io, opened));
}
pub fn named(dir: std.Io.Dir, io: std.Io) !bool {
    const opened = try dir.openDir(io, "out", .{});
    defer opened.close(io);
    var entries = opened.iterate();
    _ = entries.next(io) catch |err| return if (err == error.Unexpected or err == error.AccessDenied) false else err;
    return true;
}
fn count(a: std.mem.Allocator, io: std.Io, dir: std.Io.Dir) !usize {
    var n: usize = 0;
    var walker = try dir.walk(a);
    defer walker.deinit();
    while (try walker.next(io)) |_| n += 1;
    return n;
}
