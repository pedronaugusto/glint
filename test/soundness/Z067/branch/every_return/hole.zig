// Z067: each branch returns a value
fn sign(n: i32) !i32 {
    if (n < 0) return -1;
    return if (n == 0) 0 else 1;
}
pub fn flip(n: i32) !i32 {
    return -(try sign(n));
}
