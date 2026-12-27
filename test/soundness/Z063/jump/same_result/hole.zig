// Z063: `return` gives the call's error and its value alike
fn check(byte: u8) !void {
    if (byte == 0) return error.Zero;
}
pub fn run(byte: u8) !void {
    return try check(byte);
}
