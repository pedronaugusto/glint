// A015: a file opened here, owned by `own.File` and written through a std writer over it,
// released by its owner: the writer borrows it, none.
const aegis = @import("aegis");
const std = @import("std");
pub const Sink = struct {
    file: aegis.own.File,
    writer: std.Io.File.Writer,
    pub fn open(io: std.Io, dir: std.Io.Dir, buffer: []u8) !Sink {
        const file = try dir.createFile(io, "log", .{});
        return .{ .file = .init(file), .writer = file.writer(io, buffer) };
    }
    pub fn close(s: *Sink, io: std.Io) void {
        s.file.deinit(io);
    }
};
