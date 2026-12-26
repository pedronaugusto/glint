// Z057 twin: the function takes the place by a pointer to a constant, and writes nothing there.
fn sum(bytes: []const u8) u8 {
    var all: u8 = 0;
    for (bytes) |byte| all +%= byte;
    return all;
}
fn size(n: *const u32) u32 {
    return n.*;
}
pub fn seal(block: []u8) void {
    block[0] ^= sum(block);
}
pub fn twice(n: u32) u32 {
    var x = n;
    x += size(&x);
    return x;
}
