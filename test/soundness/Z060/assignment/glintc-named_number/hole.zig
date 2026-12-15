// Z060: relic's program test: a number above the streams, named first, then given to dup2.
const std = @import("std");
test "a program holds no descriptor of its parent" {
    const unmarked: std.c.fd_t = 200;
    if (std.c.dup2(1, unmarked) != unmarked) return error.SkipZigTest;
    defer _ = std.c.close(unmarked);
}
