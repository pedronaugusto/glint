// replaces .builtin: a use of the builtin outside the package is a finding.
// The file imports the package, so its rules bind it (they bind where the package is imported).
const module = @import("module");
pub fn f(cell: *const u32) u32 {
    return @atomicLoad(u32, cell, .acquire);
}
