// P009 twin: a member of the local is a slice, so the address is of the caller's element
const Table = struct { items: []u32, used: usize = 0 };
pub fn first(items: []u32) *u32 {
    var t: Table = .{ .items = items };
    t.used += 1;
    return &t.items[0];
}
