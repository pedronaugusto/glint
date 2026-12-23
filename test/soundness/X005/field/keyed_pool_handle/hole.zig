// .layouts: the reported form: a map keyed by a keyed pool's Handle, which is its Key
const std = @import("std");
const module = @import("module");
const Tag = struct {};
const Pool = module.Slots(u32, Tag, .{ .generation = u64 });
pub const Labels = struct {
    by_handle: std.AutoHashMapUnmanaged(Pool.Handle, []const u8) = .empty,
    pub fn label(self: *Labels, gpa: std.mem.Allocator, handle: Pool.Handle, text: []const u8) !void {
        try self.by_handle.put(gpa, handle, text);
    }
};
