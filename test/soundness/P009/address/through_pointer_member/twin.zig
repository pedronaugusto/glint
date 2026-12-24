// P009 twin: a member of the local is a pointer, so the address is of the caller's node
const Node = struct { v: u32 };
const Cursor = struct { node: *Node, n: u32 = 0 };
pub fn value(head: *Node) *u32 {
    var c: Cursor = .{ .node = head };
    c.n += 1;
    return &c.node.v;
}
