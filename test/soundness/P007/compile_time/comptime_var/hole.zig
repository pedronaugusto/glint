// P007: a pointer cast in a variable's value, made as the program runs.
const table = [_]u32{ 1, 2 };
pub fn width() usize {
    var bytes: [*]const u8 = @ptrCast(&table);
    _ = &bytes;
    return @sizeOf(@TypeOf(bytes));
}
