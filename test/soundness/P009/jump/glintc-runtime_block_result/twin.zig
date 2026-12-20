// P009: the labeled block gives literals of values known at compile time, which the binary holds.
pub fn bounds(n: u32) []const u32 {
    return blk: {
        if (n == 0) break :blk &.{};
        break :blk &.{ 0, 1 };
    };
}
