// .layouts: the reported form: a list of owned pointers, each destroyed on its own
const std = @import("std");
// The file imports the package that declares the rule, where it binds.
const module = @import("module");
const Node = struct { value: u32 };
pub const Nodes = struct {
    items: []*Node,
    pub fn deinit(self: *Nodes, gpa: std.mem.Allocator) void {
        for (self.items) |node| gpa.destroy(node);
        gpa.free(self.items);
    }
};
