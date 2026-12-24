// P009: an element of an array the local holds by value, its address the frame's
const Table = struct { items: [4]u32, used: usize = 0 };
pub fn first(items: [4]u32) *u32 {
    var t: Table = .{ .items = items };
    t.used += 1;
    return &t.items[0];
}
