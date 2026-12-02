// P007: two loops capture `item`, each of a type with a `base`: the many-item pointer's is
// indexed, past any length; the compilation names both captures alike.
const Raw = struct { base: [*]const u8, count: usize };
const Sized = struct { base: []const u8, count: usize };
pub fn f(raws: []const Raw, sized: []const Sized) u8 {
    var n: u8 = 0;
    for (sized) |item| n +%= @intCast(item.count & 0xff);
    for (raws) |item| n +%= item.base[0];
    return n;
}
