// replaces .held = .field: a field holding the type by value is a finding, an optional one too.
// The file imports the package, so its rules bind it (they bind where the package is imported).
const module = @import("module");
const std = @import("std");

pub const Log = struct {
    file: std.Io.File,
    spare: ?std.Io.File = null,
};
