// A015: std's TmpDir held by value in a field: it closes the directories it holds (cleanup), so its holder owns them.
const aegis = @import("aegis");
const std = @import("std");
pub const Scratch = struct { tmp: std.testing.TmpDir };
pub fn f(s: *const Scratch) void {
    _ = s;
}
