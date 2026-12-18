// Z012: the same table written in a test block: a test is no public signature, though the
// file is the package's root (shakedown 5987f8b's Clock.zig).
const std = @import("std");
const Gap = struct {
    pub const Act = enum { advance, wake };
};
test "each case meets its acts" {
    for ([_]struct { acts: []const Gap.Act, canceled: bool = false }{
        .{ .acts = &.{.advance} },
        .{ .acts = &.{ .wake, .advance }, .canceled = true },
    }) |case| try std.testing.expect(case.acts.len != 0);
}
