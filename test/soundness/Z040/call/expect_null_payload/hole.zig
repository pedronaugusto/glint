// Z040: a comparison with null, the payload one `expectEqual` compares: a struct of a number and a tagged union
const std = @import("std");
const Kind = union(enum) { count: u32, none };
const Entry = struct { id: u32, kind: Kind };
fn find(entries: []const Entry, id: u32) ?Entry {
    for (entries) |entry| if (entry.id == id) return entry;
    return null;
}
pub fn run(entries: []const Entry) !void {
    try std.testing.expect(find(entries, 3) == null);
}
