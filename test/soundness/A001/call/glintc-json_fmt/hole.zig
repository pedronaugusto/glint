// A001: a Secret given to json.fmt: Stringify writes it field by field.
const aegis = @import("aegis");
const std = @import("std");
pub fn f(w: *std.Io.Writer, s: aegis.Secret([32]u8)) !void {
    try w.print("{f}", .{std.json.fmt(s, .{})});
}
