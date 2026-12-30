// Z069 twin: an array's length is its type's
const Held = struct { bytes: [16]u8, len: usize };
pub fn hold(h: *Held) void {
    h.* = .{ .bytes = @splat(0), .len = h.bytes.len };
}
