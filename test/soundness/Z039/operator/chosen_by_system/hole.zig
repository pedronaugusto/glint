// Z039: a field of the struct a `switch` chooses for the system, unsigned in the one Linux takes
const builtin = @import("builtin");
const Handle = switch (builtin.os.tag) {
    .windows => struct { value: i64 },
    .linux => struct { value: u32 },
    else => struct { value: i32 },
};
fn negative(h: *const Handle) bool {
    return h.value < 0;
}
pub fn run() void {
    var h: Handle = .{ .value = 1 };
    _ = &h;
    _ = negative(&h);
}
