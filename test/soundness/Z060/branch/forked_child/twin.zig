// Z060 twin: a child lays its descriptors out by number for the program it becomes.
const std = @import("std");
const linux = std.os.linux;
pub fn start(fd: linux.fd_t, path: [*:0]const u8, argv: [*:null]const ?[*:0]const u8, envp: [*:null]const ?[*:0]const u8) usize {
    const pid = linux.fork();
    if (pid == 0) {
        if (linux.errno(linux.dup2(fd, 3)) != .SUCCESS) linux.exit(126);
        _ = linux.execve(path, argv, envp);
        linux.exit(127);
    }
    return pid;
}
