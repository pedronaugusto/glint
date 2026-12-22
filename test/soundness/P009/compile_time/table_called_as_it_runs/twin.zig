// P009 twin: the same table built at compile time alone: a constant the binary holds
fn table(comptime n: usize) *const [n]u8 {
    var t: [n]u8 = undefined;
    for (&t, 0..) |*slot, i| slot.* = @intCast(i);
    const final = t;
    return &final;
}
pub const digits = table(16);
