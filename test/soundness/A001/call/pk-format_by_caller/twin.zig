// A001: a private function's comptime format, each caller's a literal: the governed value printed
// only by `{f}` (its type's own `format`), its raw value by `{d}`: none.
const std = @import("std");
const aegis = @import("aegis");
const Bytes = aegis.units.Bytes(u64);
fn show(w: *std.Io.Writer, comptime format: []const u8, v: anytype) !void {
    try w.print(format, .{v});
}
pub fn report(w: *std.Io.Writer, high: u64) !void {
    const bytes = Bytes.fromRaw(high);
    try show(w, "{f}", bytes);
    try show(w, "{d}", bytes.raw());
}
