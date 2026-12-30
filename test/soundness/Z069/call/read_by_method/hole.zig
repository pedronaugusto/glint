// Z069: the method called reads the optional the literal has marked
const Queue = struct {
    saved: ?struct { bytes: u32, at: u64 } = null,
    fn room(q: *const Queue) u32 {
        const s = q.saved orelse return 100;
        return s.bytes;
    }
};
pub fn spend(q: *Queue) void {
    q.saved = .{ .bytes = q.room() - 1, .at = 5 };
}
