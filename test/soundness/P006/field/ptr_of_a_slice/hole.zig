// P006 field: the disallowed field `ptr` of an allocator, read of a slice's element
const std = @import("std");

pub fn f(allocators: []const std.mem.Allocator) *anyopaque {
    return allocators[0].ptr;
}
