// Z039: an unsigned field of the struct written in place in the union an `if` chooses
const builtin = @import("builtin");
const Packed = if (builtin.os.tag == .linux) extern union {
    read: extern struct { handle: u64, len: u32 },
} else extern union {
    read: extern struct { handle: i32, len: usize },
};
fn negative(p: *const Packed) bool {
    return p.read.handle < 0;
}
pub fn run() void {
    var p: Packed = .{ .read = .{ .handle = 1, .len = 1 } };
    _ = &p;
    _ = negative(&p);
}
