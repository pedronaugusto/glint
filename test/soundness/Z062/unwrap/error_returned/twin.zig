// Z062 twin: the handler returns another error, and `try` returns the one it met
fn read(bytes: []const u8) !u8 {
    if (bytes.len == 0) return error.Empty;
    return bytes[0];
}
pub fn first(bytes: []const u8) !u8 {
    const byte = read(bytes) catch return error.Missing;
    return byte + try read(bytes);
}
