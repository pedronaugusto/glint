// .layouts twin: the map keyed by values it is handed, not ids it issues
const std = @import("std");
// The file imports the package that declares the rule, where it binds.
const module = @import("module");
pub fn fill(gpa: std.mem.Allocator, values: []const u64) !u64 {
    var map: std.AutoHashMapUnmanaged(u64, u64) = .empty;
    defer map.deinit(gpa);
    var next: u64 = 0;
    for (values) |value| {
        try map.put(gpa, value, next);
        next += 1;
    }
    return map.count();
}
