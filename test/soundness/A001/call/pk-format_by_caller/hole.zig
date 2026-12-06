// A001: a private function's comptime format, a caller's literal printing the governed value by
// `{any}`, which walks its fields: a finding.
const std = @import("std");
const aegis = @import("aegis");
const Bytes = aegis.units.Bytes(u64);
fn show(w: *std.Io.Writer, comptime format: []const u8, v: anytype) !void {
    try w.print(format, .{v});
}
pub fn report(w: *std.Io.Writer, high: u64) !void {
    const bytes = Bytes.fromRaw(high);
    try show(w, "{f}", bytes);
    try show(w, "{any}", bytes);
}
