// P009: both branches choose literals of values known at compile time, which the binary holds.
pub fn bounds(wide: bool) []const u32 {
    return if (wide) &.{ 0, 4096 } else &.{ 0, 1 };
}
