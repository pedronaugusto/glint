// .layouts: the reported form: a map that owns a copy of each key, each freed on its own
const std = @import("std");
// The file imports the package that declares the rule, where it binds.
const module = @import("module");
pub const Names = struct {
    ids: std.StringHashMapUnmanaged(u32) = .empty,
    pub fn deinit(self: *Names, gpa: std.mem.Allocator) void {
        var it = self.ids.keyIterator();
        while (it.next()) |key| gpa.free(key.*);
        self.ids.deinit(gpa);
    }
};
