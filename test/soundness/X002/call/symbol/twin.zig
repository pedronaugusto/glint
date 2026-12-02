// replaces .symbol: an extern of another link name is no finding.
// The file imports the package, so its rules bind it (they bind where the package is imported).
const module = @import("module");
extern "c" fn getpid() c_int;

pub fn f() c_int {
    return getpid();
}
