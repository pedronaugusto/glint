// .layouts: the reported form: a field's map keyed by the ids its owner issues
const std = @import("std");
// The file imports the package that declares the rule, where it binds.
const module = @import("module");
const Id = enum(u32) { _ };
pub const Names = struct {
    ids: std.AutoHashMapUnmanaged(Id, []const u8) = .empty,
    next: u32 = 0,
    pub fn add(self: *Names, gpa: std.mem.Allocator, name: []const u8) !Id {
        const id: Id = @enumFromInt(self.next);
        self.next += 1;
        try self.ids.put(gpa, id, name);
        return id;
    }
};
