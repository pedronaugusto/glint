// matrix: Z011 aggregate: the same path, asked of the graph
const std = @import("std");
pub fn run(b: *std.Build, path: ?[]const u8) std.Build.LazyPath {
    const given = path orelse return b.path("src");
    return b.graph.cwdRelativePath(given);
}
