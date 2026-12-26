// P007: the branch the system's own type leaves out alone: a method that type lacks, in code this system does not compile
const builtin = @import("builtin");
const is_windows = builtin.os.tag == .windows;
const Saved = if (is_windows) struct {
    mode: u32,
    fn restore(saved: @This()) void {
        _ = saved.mode;
    }
} else struct { flags: u8 };
pub fn f(saved: Saved) void {
    if (is_windows) return saved.restore();
    _ = saved.flags;
}
