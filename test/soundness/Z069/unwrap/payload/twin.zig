// Z069 twin: the payload under the tag the union keeps, and an optional the code says is set
const Value = union(enum) { a: u32, b: u32 };
const Slot = struct { value: Value, held: ?struct { n: u32 } = null };
pub fn next(s: *Slot) void {
    s.value = .{ .b = s.value.b + 1 };
}
pub fn unwrapped(s: *Slot) void {
    s.held = .{ .n = s.held.?.n + 1 };
}
