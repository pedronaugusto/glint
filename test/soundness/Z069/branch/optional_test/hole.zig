// Z069: the reported form
const Pending = struct { least: u32, now: u32 };
const Encoder = struct { pending: ?Pending = null };
pub fn set(e: *Encoder, fits: u32) void {
    e.pending = .{ .least = if (e.pending) |p| @min(p.least, fits) else fits, .now = fits };
}
