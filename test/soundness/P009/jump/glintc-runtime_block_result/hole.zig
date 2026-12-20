// P009: the labeled block gives a literal of the run-time count, which the return frees.
pub fn bounds(n: u32) []const u32 {
    return blk: {
        if (n == 0) break :blk &.{};
        break :blk &.{ 0, n };
    };
}
