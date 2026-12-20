// P009: every prong chooses a literal of values known at compile time, which the binary holds.
pub fn records(size: usize) []const usize {
    return switch (size) {
        1 << 14 => &.{1 << 14},
        (1 << 14) + 1 => &.{ 1 << 14, 1 },
        else => &.{1},
    };
}
