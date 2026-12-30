// Z069 twin: the method is called before, and one that reads another field reads what was there
const Queue = struct {
    saved: ?struct { bytes: u32, at: u64 } = null,
    turn: u64 = 0,
    fn room(q: *const Queue) u32 {
        const s = q.saved orelse return 100;
        return s.bytes;
    }
    fn next(q: *const Queue) u64 {
        return q.turn + 1;
    }
};
pub fn spend(q: *Queue) void {
    const left = q.room() - 1;
    q.saved = .{ .bytes = left, .at = q.next() };
}
