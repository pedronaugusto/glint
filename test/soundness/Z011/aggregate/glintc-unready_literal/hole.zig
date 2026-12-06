// matrix: Z011 aggregate: an enum literal naming a std declaration Zig 0.17 deprecates for one that does its job
const std = @import("std");
pub fn optimize() std.lang.Optimize {
    return .Debug;
}
