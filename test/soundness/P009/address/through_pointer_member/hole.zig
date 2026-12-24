// P009: a part of a member the local holds by value, its address the frame's
const Node = struct { v: u32 };
const Cursor = struct { node: Node, n: u32 = 0 };
pub fn value(head: Node) *u32 {
    var c: Cursor = .{ .node = head };
    c.n += 1;
    return &c.node.v;
}
