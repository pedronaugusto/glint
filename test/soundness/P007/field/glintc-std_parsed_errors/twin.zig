// P007: the length of a std container's slice field, the local a `try` of a std function: a
// usize, no pointer (preflight's deprecations table).
const std = @import("std");
pub fn f(a: std.mem.Allocator, source: [:0]const u8) !usize {
    var old = try std.zig.Ast.parse(a, source, .{});
    defer old.deinit(a);
    return old.errors.len + 1;
}
