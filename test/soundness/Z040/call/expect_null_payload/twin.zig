// Z040 twin: a comparison with null, the payload a union with no tag, or a struct holding one, which `expectEqual` does not compile for
const std = @import("std");
const Bits = union { whole: u32, half: f32 };
const Entry = struct { id: u32, bits: Bits };
fn find(entries: []const Entry, id: u32) ?Entry {
    for (entries) |entry| if (entry.id == id) return entry;
    return null;
}
fn bitsOf(entries: []const Entry, id: u32) ?Bits {
    for (entries) |entry| if (entry.id == id) return entry.bits;
    return null;
}
pub fn run(entries: []const Entry) !void {
    try std.testing.expect(find(entries, 3) == null);
    try std.testing.expect(null == bitsOf(entries, 3));
}
