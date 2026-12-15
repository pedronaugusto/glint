// Z059 twin: the callee walks only where it is asked to, and a caller that opened without
// `.iterate` may not ask; a directory only written into needs none.
const std = @import("std");
pub fn write(a: std.mem.Allocator, io: std.Io) !usize {
    const into = try std.Io.Dir.cwd().openDir(io, "out", .{});
    defer into.close(io);
    try into.writeFile(io, .{ .sub_path = "x", .data = "y" });
    return count(a, io, into, false);
}
fn count(a: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, walked: bool) !usize {
    if (!walked) return 0;
    var walker = try dir.walk(a);
    defer walker.deinit();
    var n: usize = 0;
    while (try walker.next(io)) |_| n += 1;
    return n;
}
