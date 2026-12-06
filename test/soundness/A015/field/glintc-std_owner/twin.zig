// A015: std's child working directory held by value in a field: Child.Cwd never closes the directory it names, a borrow its owner closes.
const aegis = @import("aegis");
const std = @import("std");
pub const Command = struct { cwd: std.process.Child.Cwd };
pub fn f(c: *const Command) void {
    _ = c;
}
