// P009: the else prong chooses a literal of the run-time size, which the return frees.
pub fn records(size: usize) []const usize {
    return switch (size) {
        1 << 14 => &.{1 << 14},
        (1 << 14) + 1 => &.{ 1 << 14, 1 },
        else => &.{size},
    };
}
