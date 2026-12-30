// Z069: element 0 is in place when element 1 is worked out
pub fn swap(a: *[2]u32) void {
    a.* = .{ a[1], a[0] };
}
