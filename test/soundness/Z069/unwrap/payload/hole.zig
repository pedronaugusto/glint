// Z069: the union has its new tag when the old one's payload is read
const Value = union(enum) { a: u32, b: u32 };
const Slot = struct { value: Value };
pub fn turn(s: *Slot) void {
    s.value = .{ .b = s.value.a + 1 };
}
