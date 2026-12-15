// matrix: Z011 aggregate: the same, by the mode's current name
const std = @import("std");
pub fn run(fast: bool) std.lang.Optimize {
    const mode: std.lang.Optimize = .safe;
    return if (fast) .fast else mode;
}
