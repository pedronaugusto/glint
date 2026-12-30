// Z069 twin: an address reads nothing of what is in place
const Held = struct { buffer: [4]u8, start: *const [4]u8 };
pub fn hold(h: *Held) void {
    h.* = .{ .buffer = @splat(0), .start = &h.buffer };
}
