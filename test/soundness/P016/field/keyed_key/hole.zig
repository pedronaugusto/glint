// P016: the reported form: a map keyed by a keyed pool's keys
const std = @import("std");
const aegis = @import("aegis");
const Tag = struct {};
const Pool = aegis.handle.SlotPool(u32, Tag, .{ .generation = u64 });
pub const Labels = struct {
    by_handle: std.AutoHashMapUnmanaged(Pool.Key, []const u8) = .empty,
    pub fn label(self: *Labels, gpa: std.mem.Allocator, handle: Pool.Key, text: []const u8) !void {
        try self.by_handle.put(gpa, handle, text);
    }
};
