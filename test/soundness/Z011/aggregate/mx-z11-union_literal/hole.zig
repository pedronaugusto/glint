// matrix: Z011 aggregate: a union literal setting a field its doc comment deprecates, as std.Build.LazyPath's .{ .cwd_relative = path }
const Path = union(enum) {
    fresh: u16,
    /// Deprecated; call `fresh` instead.
    old: u8,
};
pub fn run() Path {
    return .{ .old = 1 };
}
