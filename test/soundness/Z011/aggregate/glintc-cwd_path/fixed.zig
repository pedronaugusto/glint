// matrix: Z011 aggregate: std.Build.LazyPath's cwd_relative set by a literal, where the function takes a builder
const std = @import("std");
pub fn run(b: *std.Build, path: ?[]const u8) std.Build.LazyPath {
    const given = path orelse return b.path("src");
    return b.graph.cwdRelativePath(given);
}
