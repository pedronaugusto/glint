// replaces .decl: a reference by another name is the declaration's: the alias is the finding,
// and so is the function taken as a value, never called here.
// The file imports the package, so its rules bind it (they bind where the package is imported).
const module = @import("module");
const std = @import("std");
const sync = std.Io.File.sync;

pub fn f() *const @TypeOf(sync) {
    return &sync;
}
