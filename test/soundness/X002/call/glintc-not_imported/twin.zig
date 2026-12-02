// replaces .decl, by reach: the same call in a file whose module graph never reaches the
// declaring package (it is in the run, imported by none of this file's module): the package's
// rule does not bind it.
const std = @import("std");

pub fn f(file: std.Io.File, io: std.Io) !void {
    try file.sync(io);
}
