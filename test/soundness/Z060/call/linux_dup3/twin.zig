// Z060 twin: onto standard error, whose number is what the caller means to replace.
const std = @import("std");
pub fn keep(fd: std.os.linux.fd_t) bool {
    return std.os.linux.errno(std.os.linux.dup3(fd, 2, 0)) == .SUCCESS;
}
