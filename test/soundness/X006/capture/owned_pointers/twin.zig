// .layouts twin: the values in one allocation, freed once
const std = @import("std");
// The file imports the package that declares the rule, where it binds.
const module = @import("module");
const Node = struct { value: u32 };
pub const Nodes = struct {
    items: []Node,
    pub fn deinit(self: *Nodes, gpa: std.mem.Allocator) u32 {
        var sum: u32 = 0;
        for (self.items) |node| sum +%= node.value;
        gpa.free(self.items);
        return sum;
    }
};
