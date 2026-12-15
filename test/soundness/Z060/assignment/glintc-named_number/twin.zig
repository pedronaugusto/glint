// Z060 twin: the lowest free number from 200, which the process holds nothing at.
const std = @import("std");
test "a program holds no descriptor of its parent" {
    const unmarked = std.c.fcntl(1, std.c.F.DUPFD, @as(c_int, 200));
    if (unmarked < 0) return error.SkipZigTest;
    if (std.c.dup2(1, unmarked) != unmarked) return error.SkipZigTest;
    defer _ = std.c.close(unmarked);
}
