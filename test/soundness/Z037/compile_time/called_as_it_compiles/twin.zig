// Z037 twin: a product computed as the program compiles, where Zig refuses an overflow.
fn area(a: u32, b: u32) u64 {
    return @as(u64, a * b);
}
const whole = area(3, 4);
pub fn read() u64 {
    return whole;
}
