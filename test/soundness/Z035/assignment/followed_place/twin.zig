// Z035 twin: the first store moves the place the second writes, so the two are no swap.
const Node = struct { next: *Node };
pub fn detach(parent: []u32, from: u32) u32 {
    var x = from;
    x = parent[x];
    parent[x] = x;
    return x;
}
pub fn close(first: *Node) *Node {
    var node: *Node = first;
    node = node.next;
    node.next = node;
    return node;
}
