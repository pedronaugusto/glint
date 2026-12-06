// A015: std's readers and writers over a handle, each holding its handle by value and never
// closing it, by std's design: a field holding one borrows the handle, as `*std.Io.File` does,
// and the handle's owner (`own.File` here) is the one checked: none.
const aegis = @import("aegis");
const std = @import("std");
pub const Session = struct {
    file: aegis.own.File,
    reader: std.Io.File.Reader,
    writer: std.Io.File.Writer,
    peer_reader: std.Io.net.Stream.Reader,
    peer_writer: ?std.Io.net.Stream.Writer,
};
