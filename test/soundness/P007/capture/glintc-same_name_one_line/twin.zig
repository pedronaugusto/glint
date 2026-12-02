// P007: two loops on one line capture `item`: the slice's `base` is indexed, the many-item
// pointer's is not read; their columns tell the captures apart.
const Raw = struct { base: [*]const u8, count: usize };
const Sized = struct { base: []const u8, count: usize };
pub fn f(raws: []const Raw, sized: []const Sized) u8 {
    var n: u8 = 0;
    for (sized) |item| n +%= item.base[0]; for (raws) |item| n +%= @intCast(item.count & 0xff);
    return n;
}
