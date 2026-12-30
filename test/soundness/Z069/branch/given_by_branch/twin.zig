// Z069 twin: the test is made before the literal it chooses is begun
const Pending = struct { least: u32, now: u32 };
const Encoder = struct { pending: ?Pending = null };
pub fn set(e: *Encoder, fits: u32) void {
    e.pending = if (e.pending) |p| .{ .least = @min(p.least, fits), .now = fits } else .{ .least = fits, .now = fits };
}
