// P007: an index into the .ptr of a pointer to an array: a many-item pointer, whatever length the array has
pub fn at(buffer: *const [8]u8, i: usize) u8 {
    return buffer.ptr[i];
}
