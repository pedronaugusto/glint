// P007 twin: the pointer to the array indexed, its length checked
pub fn at(buffer: *const [8]u8, i: usize) u8 {
    return buffer[i];
}
