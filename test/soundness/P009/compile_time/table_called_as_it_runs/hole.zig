// P009: a table built in the frame of a call made as the program runs, which the return frees
fn table(comptime n: usize) *const [n]u8 {
    var t: [n]u8 = undefined;
    for (&t, 0..) |*slot, i| slot.* = @intCast(i);
    const final = t;
    return &final;
}
pub fn last() u8 {
    return table(16)[15];
}
