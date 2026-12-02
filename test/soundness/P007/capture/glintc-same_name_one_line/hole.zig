// P007: two loops on one line capture `item`: the many-item pointer's `base` is indexed;
// their columns tell the captures apart.
const Raw = struct { base: [*]const u8, count: usize };
const Sized = struct { base: []const u8, count: usize };
pub fn f(raws: []const Raw, sized: []const Sized) u8 {
    var n: u8 = 0;
    for (sized) |item| n +%= @intCast(item.count & 0xff); for (raws) |item| n +%= item.base[0];
    return n;
}
