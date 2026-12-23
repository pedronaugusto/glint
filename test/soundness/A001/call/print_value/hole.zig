// A001: a Secret given to Io.Writer.printValue: std's field walker writes its material.
const aegis = @import("aegis");
const std = @import("std");
pub fn f(w: *std.Io.Writer, s: aegis.Secret([32]u8)) !void {
    try w.printValue("any", .{}, s, 2);
}
