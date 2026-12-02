// replaces .decl of a type: any reference to it outside the package is a finding, behind a
// pointer too: no excuse is read.
// The file imports the package, so its rules bind it (they bind where the package is imported).
const module = @import("module");
const std = @import("std");

pub const State = struct {
    lock: *std.Io.Mutex,
};
