// P007: two branches each declare `item`, of a type with a `base`: the slice's is indexed,
// the many-item pointer's is not read.
const Raw = struct { base: [*]const u8, count: usize };
const Sized = struct { base: []const u8, count: usize };
pub fn f(raws: []const Raw, sized: []const Sized, pick: bool) u8 {
    if (pick) {
        const item = sized[0];
        return item.base[0];
    } else {
        const item = raws[0];
        return @intCast(item.count & 0xff);
    }
}
