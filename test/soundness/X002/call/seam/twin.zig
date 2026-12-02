// a seam the project declares for this file and this rule, with its reason: no finding (the
// report counts the seam and the site inside it).
// The file imports the package, so its rules bind it (they bind where the package is imported).
const module = @import("module");
const std = @import("std");

pub fn f(file: std.Io.File, io: std.Io) !void {
    try file.sync(io);
}
