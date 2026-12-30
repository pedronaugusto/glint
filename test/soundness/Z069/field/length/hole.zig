// Z069: a slice's length is a word of the slice, which is in place
const Held = struct { bytes: []const u8, len: usize };
pub fn hold(h: *Held, bytes: []const u8) void {
    h.* = .{ .bytes = bytes, .len = h.bytes.len };
}
