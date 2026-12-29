// Z059 twin: every system opens the directory, and the walk is macOS's alone, which reads it:
// Linux's code holds the function without it.
const std = @import("std");
const builtin = @import("builtin");
pub fn files(io: std.Io) !usize {
    const dir = try std.Io.Dir.cwd().openDir(io, "src", .{});
    defer dir.close(io);
    var count: usize = 0;
    if (builtin.os.tag == .macos) {
        var entries = dir.iterate();
        while (try entries.next(io)) |_| count += 1;
    }
    return count;
}
