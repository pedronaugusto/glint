// Z067 twin: the function `size` calls returns an error, and no `try` says so
fn half(n: u32) !u32 {
    if (n == 0) return error.Empty;
    return n / 2;
}
fn size(n: u32) !u32 {
    return half(n);
}
pub fn total(n: u32) !u32 {
    return n + try size(n);
}
