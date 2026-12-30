// Z069: `x` is in place when `y` is worked out
const Pair = struct { x: u32, y: u32 };
pub fn swap(p: *Pair) void {
    p.* = .{ .x = p.y, .y = p.x };
}
