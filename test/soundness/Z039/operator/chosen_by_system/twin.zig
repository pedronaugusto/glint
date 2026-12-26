// Z039 twin: the same choice, signed in the one Linux takes and unsigned in another's
const builtin = @import("builtin");
const Handle = switch (builtin.os.tag) {
    .windows => struct { value: u64 },
    .linux => struct { value: i32 },
    else => struct { value: i64 },
};
fn negative(h: *const Handle) bool {
    return h.value < 0;
}
pub fn run() void {
    var h: Handle = .{ .value = 1 };
    _ = &h;
    _ = negative(&h);
}
