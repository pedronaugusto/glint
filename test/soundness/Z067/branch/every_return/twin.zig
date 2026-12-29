// Z067 twin: one branch, compiled for no system but Windows, returns an error
const builtin = @import("builtin");
fn sign(n: i32) !i32 {
    if (n < 0) return -1;
    if (builtin.target.os.tag == .windows) return error.Unsupported;
    return if (n == 0) 0 else 1;
}
pub fn flip(n: i32) !i32 {
    return -(try sign(n));
}
