// P007: two loops capture `item`, each of a type with a `base`: the slice's is indexed, the
// many-item pointer's is not read; the compilation names both captures alike.
const Raw = struct { base: [*]const u8, count: usize };
const Sized = struct { base: []const u8, count: usize };
pub fn f(raws: []const Raw, sized: []const Sized) u8 {
    var n: u8 = 0;
    for (sized) |item| n +%= item.base[0];
    for (raws) |item| n +%= @intCast(item.count & 0xff);
    return n;
}
