// replaces .field: another field of the same type is no finding.
// The file imports the package, so its rules bind it (they bind where the package is imported).
const module = @import("module");
const std = @import("std");

pub fn f(r: *const std.Io.Reader) usize {
    return r.seek;
}
