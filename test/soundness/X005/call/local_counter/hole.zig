// .layouts: the reported form: a local map keyed by a counter stepped after each put
const std = @import("std");
// The file imports the package that declares the rule, where it binds.
const module = @import("module");
pub fn fill(gpa: std.mem.Allocator, values: []const u64) !u64 {
    var map: std.AutoHashMapUnmanaged(u64, u64) = .empty;
    defer map.deinit(gpa);
    var next: u64 = 0;
    for (values) |value| {
        try map.put(gpa, next, value);
        next += 1;
    }
    return map.count();
}
