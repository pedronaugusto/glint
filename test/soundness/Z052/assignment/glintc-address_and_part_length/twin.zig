// Z052: a constant whose address alone is used, as a marker, and one whose part's length is its
// type's: no byte of either is read.
const Node = struct { path: [108]u8, next: ?*const Node };
const tombstone: Node = undefined;
const probe: Node = undefined;
pub fn removed(node: *const Node) bool {
    return node == &tombstone;
}
pub fn longest() usize {
    return probe.path.len;
}
