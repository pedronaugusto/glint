// A001: a plain count given to Io.Writer.printValue: no governed value is read.
const aegis = @import("aegis");
const std = @import("std");
pub fn f(w: *std.Io.Writer, n: u32) !void {
    try w.printValue("d", .{}, n, 2);
}
