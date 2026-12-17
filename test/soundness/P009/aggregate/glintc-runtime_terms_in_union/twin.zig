// P009: the literal is built at compile time, so the binary holds it, as probe's fix does.
pub const Node = union(enum) {
    leaf: u32,
    @"or": []const Node,
};
fn term(k: u32, n: u32) Node {
    return .{ .leaf = k + n };
}
pub fn anyText(comptime n: u32) Node {
    return .{ .@"or" = comptime &.{ term(1, n), term(2, n) } };
}
