// Z051 twin: a loop that runs as the program compiles, where Zig refuses an overflow.
fn total(n: usize) u32 {
    var sum: u32 = 0;
    var i: u8 = 0;
    while (i < n) : (i += 1) sum += i;
    return sum;
}
const ten = total(10);
pub fn read() u32 {
    return ten;
}
