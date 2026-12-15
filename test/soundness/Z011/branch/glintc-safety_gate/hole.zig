// matrix: Z011 branch: std's runtime safety, set by the root module's mode, gating this module's own checks
const std = @import("std");
const Probe = struct {
    bounds: if (std.debug.runtime_safety) struct { end: usize } else void,
    pub fn at(p: Probe, i: usize) usize {
        if (std.debug.runtime_safety) std.debug.assert(i < p.bounds.end);
        return i;
    }
};
pub fn run(end: usize, i: usize) usize {
    if (std.debug.runtime_safety and end == 0) @panic("an empty probe");
    const p: Probe = .{ .bounds = if (std.debug.runtime_safety) .{ .end = end } else {} };
    return p.at(i);
}
