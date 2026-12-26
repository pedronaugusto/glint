// P007: a raw binding beside a branch the system's own type leaves out, whose member reads no build of it compiles
const builtin = @import("builtin");
const std = @import("std");
const is_windows = builtin.os.tag == .windows;
const Saved = if (is_windows) struct {
    mode: u32,
    fn restore(saved: @This()) void {
        _ = saved.mode;
    }
} else struct { flags: u8 };
pub fn f(saved: Saved, fd: std.posix.fd_t, b: []u8) void {
    if (is_windows) return saved.restore();
    _ = std.posix.system.read(fd, b.ptr, b.len);
}
