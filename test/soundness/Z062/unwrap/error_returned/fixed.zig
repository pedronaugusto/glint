// Z062: the handler only returns the error it caught
fn read(bytes: []const u8) !u8 {
    if (bytes.len == 0) return error.Empty;
    return bytes[0];
}
pub fn first(bytes: []const u8) !u8 {
    const byte = try read(bytes);
    return byte + 1;
}
