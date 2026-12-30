// Z069 twin: a struct has no mark, and its copy is taken before a field is in place
const Pair = struct { x: u32, y: u32 };
fn sum(p: Pair) u32 {
    return p.x + p.y;
}
pub fn set(p: *Pair) void {
    p.* = .{ .x = sum(p.*), .y = 1 };
}
