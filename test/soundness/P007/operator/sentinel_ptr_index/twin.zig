// P007 twin: the slice with a sentinel indexed, its length checked
pub fn at(z: [:0]const u8, i: usize) u8 {
    return z[i];
}
