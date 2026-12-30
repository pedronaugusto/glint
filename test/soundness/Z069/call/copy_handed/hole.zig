// Z069: a copy of the optional, taken after it is marked
const Pending = struct { least: u32, now: u32 };
const Encoder = struct { pending: ?Pending = null };
fn least(p: ?Pending) u32 {
    return if (p) |held| held.least else 0;
}
pub fn set(e: *Encoder, fits: u32) void {
    e.pending = .{ .least = least(e.pending), .now = fits };
}
