// A015: a file opened here and held only by a std writer, closed through the writer's own
// handle: the writer held the file's owner, which nothing checks, a finding.
const aegis = @import("aegis");
const std = @import("std");
pub const Sink = struct {
    writer: std.Io.File.Writer,
    pub fn open(io: std.Io, dir: std.Io.Dir, buffer: []u8) !Sink {
        const file = try dir.createFile(io, "log", .{});
        return .{ .writer = file.writer(io, buffer) };
    }
    pub fn close(s: *Sink, io: std.Io) void {
        s.writer.file.close(io);
    }
};
