// matrix: Z011 aggregate: the same, setting the current field
const Path = union(enum) {
    fresh: u16,
    /// Deprecated; call `fresh` instead.
    old: u8,
};
pub fn run() Path {
    return .{ .fresh = 1 };
}
