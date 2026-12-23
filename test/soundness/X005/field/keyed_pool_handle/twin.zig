// .layouts twin: a map keyed by an unkeyed pool's bare index, which carries no generation
const std = @import("std");
const module = @import("module");
const Tag = struct {};
const Pool = module.Slots(u32, Tag, .{});
pub const Labels = struct {
    by_handle: std.AutoHashMapUnmanaged(Pool.Handle, []const u8) = .empty,
    pub fn label(self: *Labels, gpa: std.mem.Allocator, handle: Pool.Handle, text: []const u8) !void {
        try self.by_handle.put(gpa, handle, text);
    }
};
