// .layouts twin: the keys borrowed from one block, freed once
const std = @import("std");
// The file imports the package that declares the rule, where it binds.
const module = @import("module");
pub const Names = struct {
    text: []u8,
    ids: std.StringHashMapUnmanaged(u32) = .empty,
    pub fn deinit(self: *Names, gpa: std.mem.Allocator) usize {
        var bytes: usize = 0;
        var it = self.ids.keyIterator();
        while (it.next()) |key| bytes += key.len;
        self.ids.deinit(gpa);
        gpa.free(self.text);
        return bytes;
    }
};
