// Z058 twin: the code expects the handle to refuse the read, by `expectError` of the read or of a
// reader's, or by the name of the error it gives (Windows: `error.AccessDenied`).
const std = @import("std");
pub fn first(dir: std.Io.Dir, io: std.Io, buffer: []u8) !void {
    const file = try dir.createFile(io, "log", .{});
    defer file.close(io);
    try std.testing.expectError(error.NotOpenForReading, file.readPositional(io, &.{buffer}, 0));
}
pub fn throughReader(dir: std.Io.Dir, io: std.Io, buffer: []u8) !void {
    const file = try dir.createFile(io, "log", .{});
    defer file.close(io);
    var reader = file.reader(io, buffer);
    try std.testing.expectError(error.ReadFailed, reader.interface.takeByte());
}
pub fn named(dir: std.Io.Dir, io: std.Io, buffer: []u8) !bool {
    const file = try dir.openFile(io, "log", .{ .mode = .write_only });
    defer file.close(io);
    _ = file.readPositional(io, &.{buffer}, 0) catch |err| switch (err) {
        error.NotOpenForReading => return false,
        else => return err,
    };
    return true;
}
pub fn namedOnWindows(dir: std.Io.Dir, io: std.Io, buffer: []u8) !bool {
    const file = try dir.createFile(io, "log", .{});
    defer file.close(io);
    _ = file.readPositional(io, &.{buffer}, 0) catch |err| return if (err == error.AccessDenied) false else err;
    return true;
}
