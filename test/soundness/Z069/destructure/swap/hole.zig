// Z069: `a` is in place when `b` is worked out
pub fn swapped(n: u32) u32 {
    var a: u32 = n;
    var b: u32 = n + 1;
    a, b = .{ b, a };
    return a * 10 + b;
}
