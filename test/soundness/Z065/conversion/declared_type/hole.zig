// Z065: the declaration gives the value its type already
pub fn run(byte: u8) u32 {
    const wide: u32 = @as(u32, byte);
    return wide + 1;
}
