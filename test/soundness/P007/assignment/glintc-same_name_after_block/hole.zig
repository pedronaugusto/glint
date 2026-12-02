// P007: a block declares `item`, and the function declares it again after the block: the
// block's many-item pointer `base` is indexed, past any length.
const Raw = struct { base: [*]const u8, count: usize };
const Sized = struct { base: []const u8, count: usize };
pub fn f(raws: []const Raw, sized: []const Sized) u8 {
    var n: u8 = 0;
    {
        const item = raws[0];
        n +%= item.base[0];
    }
    const item = sized[0];
    return n +% @as(u8, @intCast(item.count & 0xff));
}
