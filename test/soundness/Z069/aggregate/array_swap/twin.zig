// Z069 twin: each element reads one not yet in place
pub fn shift(a: *[4]u8, byte: u8) void {
    a.* = .{ a[1], a[2], a[3], byte };
}
