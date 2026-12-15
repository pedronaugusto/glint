// matrix: Z011 branch: std's runtime safety, set by the root module's mode, gating this module's own checks
const std = @import("std");
const Probe = struct {
    bounds: if (@import("builtin").optimize.runtimeSafety()) struct { end: usize } else void,
    pub fn at(p: Probe, i: usize) usize {
        if (comptime @import("builtin").optimize.runtimeSafety()) std.debug.assert(i < p.bounds.end);
        return i;
    }
};
pub fn run(end: usize, i: usize) usize {
    if ((comptime @import("builtin").optimize.runtimeSafety()) and end == 0) @panic("an empty probe");
    const p: Probe = .{ .bounds = if (comptime @import("builtin").optimize.runtimeSafety()) .{ .end = end } else {} };
    return p.at(i);
}
