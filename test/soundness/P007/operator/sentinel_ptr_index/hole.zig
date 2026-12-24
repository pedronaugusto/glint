// P007: an index into the .ptr of a slice with a sentinel: a many-item pointer that carries no length to check
pub fn at(z: [:0]const u8, i: usize) u8 {
    return z.ptr[i];
}
