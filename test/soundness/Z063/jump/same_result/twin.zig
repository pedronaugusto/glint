// Z063 twin: the value widens to the result, which the error union would not
fn read(bytes: []const u8) !u8 {
    if (bytes.len == 0) return error.Empty;
    return bytes[0];
}
pub fn run(bytes: []const u8) !u16 {
    return try read(bytes);
}
