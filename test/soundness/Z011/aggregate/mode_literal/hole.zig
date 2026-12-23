// matrix: Z011 aggregate: an enum literal naming an alias std deprecates, as a release mode's old name
const std = @import("std");
pub fn run(fast: bool) std.lang.Optimize {
    const mode: std.lang.Optimize = .ReleaseSafe;
    return if (fast) .fast else mode;
}
