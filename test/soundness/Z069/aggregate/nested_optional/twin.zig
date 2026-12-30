// Z069 twin: the inner literal is not begun when the test before it is made
const State = struct { held: ?struct { n: u32 } = null, count: u32 = 0 };
pub fn set(s: *State) void {
    s.* = .{ .count = if (s.held == null) 5 else 6, .held = if (s.held) |h| .{ .n = h.n + 1 } else null };
}
