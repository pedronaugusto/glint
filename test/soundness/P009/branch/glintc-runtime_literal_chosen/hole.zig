// P009: one branch chooses a literal of the run-time count, which the return frees.
pub fn bounds(wide: bool, n: u32) []const u32 {
    return if (wide) &.{ 0, n } else &.{ 0, 1 };
}
