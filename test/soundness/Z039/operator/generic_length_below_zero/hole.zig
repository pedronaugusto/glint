// Z039: a slice's length, a usize whatever its caller makes the elements
pub fn empty(comptime T: type, items: []const T) bool {
    return items.len < 0;
}
pub fn run() bool {
    return empty(u32, &.{1});
}
