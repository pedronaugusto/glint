// Z067: `size` returns what a function written to return a number gives
fn half(n: u32) u32 {
    return n / 2;
}
fn size(n: u32) !u32 {
    return half(n);
}
pub fn total(n: u32) !u32 {
    return n + try size(n);
}
