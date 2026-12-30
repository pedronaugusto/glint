// Z069 twin: a field reads itself, a later one, or one written with its own value
const Pair = struct { x: u32, y: u32 };
const Three = struct { x: u32, y: u32, z: u32 };
pub fn shift(p: *Pair) void {
    p.* = .{ .x = p.x + p.y, .y = p.y + 1 };
}
pub fn keep(t: *Three) void {
    t.* = .{ .x = t.x, .y = t.x + t.y, .z = 0 };
}
