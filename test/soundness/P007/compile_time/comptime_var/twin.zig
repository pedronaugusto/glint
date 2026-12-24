// P007: the same cast in a `comptime` variable's value, made only as the program compiles.
const table = [_]u32{ 1, 2 };
pub fn width() usize {
    comptime var bytes: [*]const u8 = @ptrCast(&table);
    _ = &bytes;
    return @sizeOf(@TypeOf(bytes));
}
