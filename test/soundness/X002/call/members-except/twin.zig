// replaces .members: a member `.except` names, and the container's own name, are no finding.
// The file imports the package, so its rules bind it (they bind where the package is imported).
const module = @import("module");
const std = @import("std");

pub fn f(bytes: []const u8) std.Io.Reader {
    return .fixed(bytes);
}
