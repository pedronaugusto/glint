// Z065 twin: nothing else gives the value its type
pub fn run(byte: u8) u32 {
    const wide = @as(u32, byte);
    return wide << 8;
}
