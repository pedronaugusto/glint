// Z037 twin: a product by 0 or 1 is 0 or the other operand, which its own type holds.
pub fn kept(on: u1, n: u32) u64 {
    return @as(u64, on * n);
}
