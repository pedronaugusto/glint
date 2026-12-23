// A001: a plain struct given to json.fmt: no governed value is read.
const aegis = @import("aegis");
const std = @import("std");
const Point = struct { x: u32, y: u32 };
pub fn f(w: *std.Io.Writer, p: Point) !void {
    try w.print("{f}", .{std.json.fmt(p, .{})});
}
