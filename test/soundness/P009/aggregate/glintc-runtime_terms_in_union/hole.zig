// P009: the union's `or` is a literal of two terms called at run time, which the call's frame holds
// and the return frees (probe's anyText, packages-4: green in Debug, garbage in ReleaseFast).
pub const Node = union(enum) {
    leaf: u32,
    @"or": []const Node,
};
fn term(k: u32, n: u32) Node {
    return .{ .leaf = k + n };
}
pub fn anyText(n: u32) Node {
    return .{ .@"or" = &.{ term(1, n), term(2, n) } };
}
