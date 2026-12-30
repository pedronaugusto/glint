// Z069 twin: each element reads a name no element before it is stored in
pub fn next(n: u32) u32 {
    var a: u32 = n;
    var b: u32 = n + 1;
    a, b = .{ a + b, b + 1 };
    return a * 10 + b;
}
