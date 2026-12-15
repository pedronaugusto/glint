// Z060: Linux's own dup3 onto a literal number.
const std = @import("std");
pub fn keep(fd: std.os.linux.fd_t) bool {
    return std.os.linux.errno(std.os.linux.dup3(fd, 64, 0)) == .SUCCESS;
}
