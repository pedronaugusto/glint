// Z069: a literal inside a literal built in place is built in place
const State = struct { held: ?struct { n: u32 } = null, count: u32 = 0 };
pub fn set(s: *State) void {
    s.* = .{ .held = .{ .n = if (s.held == null) 5 else 6 } };
}
