// P006 field: the slice's own `ptr`, whose element has a disallowed field of that name
const std = @import("std");

pub fn f(allocators: []const std.mem.Allocator) [*]const std.mem.Allocator {
    return allocators.ptr;
}
