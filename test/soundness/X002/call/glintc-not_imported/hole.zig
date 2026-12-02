// replaces .decl, by reach: the file imports the declaring package, so its rule binds the file
// and the replaced call is a finding.
const std = @import("std");
const module = @import("module");

pub fn f(file: std.Io.File, io: std.Io) !void {
    try file.sync(io);
}
