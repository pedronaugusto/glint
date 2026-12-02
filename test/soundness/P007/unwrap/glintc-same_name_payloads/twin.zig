// P007: two optionals unwrapped to `item`, each of a type with a `base`: the slice's is
// indexed, the many-item pointer's is not read.
const Raw = struct { base: [*]const u8, count: usize };
const Sized = struct { base: []const u8, count: usize };
pub fn f(raw: ?Raw, sized: ?Sized) u8 {
    var n: u8 = 0;
    if (sized) |item| n +%= item.base[0];
    if (raw) |item| n +%= @intCast(item.count & 0xff);
    return n;
}
