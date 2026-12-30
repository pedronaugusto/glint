// Z069: the literal an `orelse` in a switch's prong gives is built in place too
const Pending = struct { least: u32, now: u32 };
const Encoder = struct { pending: ?Pending = null };
pub fn set(e: *Encoder, given: ?Pending, n: u32) void {
    e.pending = switch (n) {
        0 => null,
        else => given orelse .{ .least = if (e.pending == null) 0 else 1, .now = n },
    };
}
