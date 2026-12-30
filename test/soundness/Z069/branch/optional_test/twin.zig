// Z069 twin: a literal with its type written is built apart, then stored; so is a value named before
const Pending = struct { least: u32, now: u32 };
const Encoder = struct { pending: ?Pending = null };
pub fn set(e: *Encoder, fits: u32) void {
    e.pending = Pending{ .least = if (e.pending) |p| @min(p.least, fits) else fits, .now = fits };
}
pub fn named(e: *Encoder, fits: u32) void {
    const least = if (e.pending) |p| @min(p.least, fits) else fits;
    e.pending = .{ .least = least, .now = fits };
}
