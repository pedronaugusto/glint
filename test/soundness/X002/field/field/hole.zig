// replaces .field: a read of the field, by its declaration in its type, is a finding.
// The file imports the package, so its rules bind it (they bind where the package is imported).
const module = @import("module");
const std = @import("std");

pub fn f(r: *const std.Io.Reader) []u8 {
    return r.buffer;
}
